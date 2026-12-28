import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'library.dart';
import 'social_attachment_picker.dart';

enum LocalReviewMediaAction { keep, replace, remove }

class LocalReviewMediaChange {
  const LocalReviewMediaChange({
    required this.owner,
    required this.episode,
    required this.expectedToken,
    required this.expectedIncarnation,
    required this.expectedReviewHash,
    required this.action,
    required this.current,
    this.draft,
  });
  final String owner;
  final int episode;
  final String? expectedToken;
  final String expectedIncarnation;
  final String expectedReviewHash;
  final LocalReviewMediaAction action;
  final bool Function() current;
  final SocialAttachmentDraft? draft;
}

class LocalReviewMedia {
  const LocalReviewMedia(this.token, this.draft);
  final String token;
  final SocialAttachmentDraft draft;
}

class LocalReviewMediaSnapshot {
  const LocalReviewMediaSnapshot(this.incarnation, this.reviewHash, this.media);
  final String incarnation;
  final String reviewHash;
  final LocalReviewMedia? media;
}

typedef ReadLocalReviewMedia = Future<LocalReviewMediaSnapshot> Function(
  MediaEntry entry,
  int episode,
);

class LocalReviewMediaScope {
  const LocalReviewMediaScope(
    this.owner,
    this.current,
    this.read, {
    this.retired,
    this.recover,
  });
  final String owner;
  final bool Function() current;
  final ReadLocalReviewMedia read;
  final Future<List<({String token, String mime, int bytes})>> Function()?
  retired;
  final Future<SocialAttachmentDraft?> Function(String token)? recover;
}

/// Local DB only. No MediaEntry codec, backup, public projection or URL.
class LocalReviewMediaTable {
  static const maxTotal = 64 * 1024 * 1024;
  static const _chunk = 128 * 1024;

  static Future<void> create(DatabaseExecutor db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS local_review_incarnations (
 entry_id TEXT PRIMARY KEY NOT NULL REFERENCES library(id) ON DELETE CASCADE,
 token TEXT NOT NULL UNIQUE
)''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS local_review_media (
 token TEXT PRIMARY KEY NOT NULL, owner TEXT NOT NULL,
 mime TEXT NOT NULL, byte_count INTEGER NOT NULL
)''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS local_review_media_chunks (
 token TEXT NOT NULL REFERENCES local_review_media(token) ON DELETE CASCADE,
 position INTEGER NOT NULL, bytes BLOB NOT NULL,
 PRIMARY KEY(token,position)
)''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS local_review_bindings (
 entry_id TEXT NOT NULL REFERENCES library(id) ON DELETE CASCADE,
 episode INTEGER NOT NULL, owner TEXT NOT NULL,
 token TEXT NOT NULL REFERENCES local_review_media(token),
 review_hash TEXT NOT NULL,
 PRIMARY KEY(entry_id,episode,owner)
)''');
  }

  static String _hash(MediaEntry entry, int episode) {
    final text = episode == 0
        ? entry.review
        : entry.subReviews['episode:$episode'] ?? '';
    final private = episode == 0
        ? entry.privateReview
        : entry.privateEpisodeReviews.contains(episode);
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              entry.id,
              entry.kind.index,
              entry.title,
              entry.source,
              entry.sourceUrl,
              entry.externalIds,
              entry.bookAuthor,
              entry.bookIsbn,
              entry.bookLanguage,
              episode,
              text,
              private,
            ]),
          ),
        )
        .toString();
  }

  static bool matchesReview(MediaEntry a, MediaEntry b, int episode) =>
      _hash(a, episode) == _hash(b, episode);

  static bool _validDraft(SocialAttachmentDraft draft) =>
      draft.giphyId == null &&
      !draft.isThumbnail &&
      draft.bytes.isNotEmpty &&
      draft.bytes.length <= socialAttachmentMaxBytes &&
      detectSocialAttachmentMime(draft.bytes) == draft.mimeType;

  static Future<void> invalidateAll(DatabaseExecutor db) async {
    // Retire links, not bytes: a same-ID restoration cannot resurrect local media.
    await db.delete('local_review_bindings');
    await db.delete('local_review_incarnations');
  }

  static Future<void> invalidateEntry(DatabaseExecutor db, String id) async {
    await db.delete(
      'local_review_bindings',
      where: 'entry_id = ?',
      whereArgs: [id],
    );
    await retireEditorSnapshot(db, id);
  }

  static Future<void> invalidateChanged(
    DatabaseExecutor db,
    MediaEntry next, {
    int? exceptEpisode,
    String? exceptOwner,
  }) async {
    final bindings = await db.query(
      'local_review_bindings',
      where: 'entry_id = ?',
      whereArgs: [next.id],
    );
    for (final binding in bindings) {
      final episode = binding['episode'] as int;
      final owner = binding['owner'] as String;
      if (episode == exceptEpisode && owner == exceptOwner) continue;
      if (binding['review_hash'] != _hash(next, episode)) {
        await db.delete(
          'local_review_bindings',
          where: 'entry_id = ? AND episode = ? AND owner = ?',
          whereArgs: [next.id, episode, owner],
        );
      }
    }
  }

  // A changed work invalidates open editors; existing attachment bindings remain.
  static Future<void> retireEditorSnapshot(
    DatabaseExecutor db,
    String entryId,
  ) async {
    await db.delete(
      'local_review_incarnations',
      where: 'entry_id=?',
      whereArgs: [entryId],
    );
  }

  static Future<LocalReviewMediaSnapshot> snapshot(
    DatabaseExecutor db,
    MediaEntry entry,
    int episode,
    String owner,
  ) async {
    await db.rawInsert(
      'INSERT OR IGNORE INTO local_review_incarnations(entry_id,token) VALUES (?,lower(hex(randomblob(16))))',
      [entry.id],
    );
    final incarnation = await db.query(
      'local_review_incarnations',
      columns: ['token'],
      where: 'entry_id=?',
      whereArgs: [entry.id],
    );
    return LocalReviewMediaSnapshot(
      incarnation.single['token'] as String,
      _hash(entry, episode),
      await read(db, entry, episode, owner),
    );
  }

  static Future<LocalReviewMedia?> read(
    DatabaseExecutor db,
    MediaEntry entry,
    int episode,
    String owner,
  ) async {
    final rows = await db.rawQuery(
      '''
SELECT m.token,m.mime,m.byte_count FROM local_review_bindings b
JOIN local_review_media m ON m.token=b.token AND m.owner=b.owner
WHERE b.entry_id=? AND b.episode=? AND b.owner=? AND b.review_hash=?
''',
      [entry.id, episode, owner, _hash(entry, episode)],
    );
    if (rows.length != 1) return null;
    return _decode(db, rows.single);
  }

  static Future<List<({String token, String mime, int bytes})>> retired(
    DatabaseExecutor db,
    String owner,
  ) async {
    final rows = await db.rawQuery(
      '''
SELECT m.token,m.mime,m.byte_count FROM local_review_media m
WHERE m.owner=? AND NOT EXISTS (
 SELECT 1 FROM local_review_bindings b WHERE b.token=m.token
) ORDER BY m.rowid DESC LIMIT 50
''',
      [owner],
    );
    return [
      for (final row in rows)
        (
          token: row['token'] as String,
          mime: row['mime'] as String,
          bytes: row['byte_count'] as int,
        ),
    ];
  }

  static Future<SocialAttachmentDraft?> recover(
    DatabaseExecutor db,
    String owner,
    String token,
  ) async {
    final rows = await db.rawQuery(
      '''
SELECT m.token,m.mime,m.byte_count FROM local_review_media m
WHERE m.owner=? AND m.token=? AND NOT EXISTS (
 SELECT 1 FROM local_review_bindings b WHERE b.token=m.token
)
''',
      [owner, token],
    );
    if (rows.length != 1) return null;
    return (await _decode(db, rows.single)).draft;
  }

  static Future<LocalReviewMedia> _decode(
    DatabaseExecutor db,
    Map<String, Object?> row,
  ) async {
    final count = row['byte_count'] as int;
    if (count <= 0 || count > socialAttachmentMaxBytes) {
      throw const FormatException('Anexo local inválido.');
    }
    final token = row['token'] as String;
    final chunks = await db.query(
      'local_review_media_chunks',
      columns: ['bytes'],
      where: 'token=?',
      whereArgs: [token],
      orderBy: 'position',
    );
    final buffer = BytesBuilder(copy: true);
    for (final chunk in chunks) {
      final bytes = chunk['bytes'];
      if (bytes is! Uint8List || bytes.length > count - buffer.length) {
        throw const FormatException('Anexo local inválido.');
      }
      buffer.add(bytes);
    }
    final draft = SocialAttachmentDraft(
      buffer.takeBytes(),
      row['mime'] as String,
    );
    if (draft.bytes.length != count || !_validDraft(draft)) {
      throw const FormatException('Anexo local inválido.');
    }
    return LocalReviewMedia(token, draft);
  }

  static Future<void> apply(
    DatabaseExecutor db,
    MediaEntry previous,
    MediaEntry next,
    LocalReviewMediaChange change,
  ) async {
    if (!change.current() ||
        change.episode < 0 ||
        previous.id != next.id ||
        change.owner.isEmpty ||
        change.owner.length > 200) {
      throw StateError('Conta ou resenha alterada.');
    }
    final incarnation = await db.query(
      'local_review_incarnations',
      columns: ['token'],
      where: 'entry_id=?',
      whereArgs: [next.id],
    );
    if (incarnation.singleOrNull?['token'] != change.expectedIncarnation ||
        _hash(previous, change.episode) != change.expectedReviewHash) {
      throw StateError('A resenha ou biblioteca foi substituída.');
    }
    final args = [next.id, change.episode, change.owner];
    const where = 'entry_id=? AND episode=? AND owner=?';
    final old = await db.query(
      'local_review_bindings',
      where: where,
      whereArgs: args,
    );
    final token = old.singleOrNull?['token'] as String?;
    if (token != change.expectedToken ||
        (old.isNotEmpty &&
            old.single['review_hash'] != _hash(previous, change.episode))) {
      throw StateError('Anexo local alterado.');
    }
    if (change.action == LocalReviewMediaAction.keep) {
      if (token != null) {
        await db.update(
          'local_review_bindings',
          {'review_hash': _hash(next, change.episode)},
          where: where,
          whereArgs: args,
        );
      }
    } else {
      final draft = change.draft;
      if (change.action == LocalReviewMediaAction.replace &&
          (draft == null || !_validDraft(draft))) {
        throw const FormatException('Escolha uma imagem ou GIF local válido.');
      }
      // An explicit removal/replacement may remove the selected old bytes.
      await db.delete('local_review_bindings', where: where, whereArgs: args);
      if (token != null) {
        await db.delete(
          'local_review_media',
          where: 'token=? AND owner=?',
          whereArgs: [token, change.owner],
        );
      }
      if (change.action == LocalReviewMediaAction.replace) {
        final media = draft!;
        final used =
            (await db.rawQuery(
                  'SELECT coalesce(sum(byte_count),0) AS total FROM local_review_media',
                )).single['total']
                as int;
        if (media.bytes.length > maxTotal - used) {
          throw const FormatException('Limite local de anexos atingido.');
        }
        final id =
            (await db.rawQuery("SELECT lower(hex(randomblob(16))) AS id"))
                    .single['id']
                as String;
        await db.insert('local_review_media', {
          'token': id,
          'owner': change.owner,
          'mime': media.mimeType,
          'byte_count': media.bytes.length,
        });
        for (var offset = 0; offset < media.bytes.length; offset += _chunk) {
          final end = (offset + _chunk).clamp(0, media.bytes.length).toInt();
          await db.insert('local_review_media_chunks', {
            'token': id,
            'position': offset ~/ _chunk,
            'bytes': Uint8List.sublistView(media.bytes, offset, end),
          });
        }
        await db.insert('local_review_bindings', {
          'entry_id': next.id,
          'episode': change.episode,
          'owner': change.owner,
          'token': id,
          'review_hash': _hash(next, change.episode),
        });
      }
    }
    if (!change.current()) throw StateError('Conta alterada.');
  }
}

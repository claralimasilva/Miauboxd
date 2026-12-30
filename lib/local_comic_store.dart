import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'discover_comics.dart';
import 'library.dart';
import 'local_comic_attachment.dart';
import 'local_comic_reader.dart';
import 'local_epub_store_native.dart'
    if (dart.library.js_interop) 'local_epub_store_web.dart'
    as platform;

typedef ComicAttachmentScope = ({
  String owner,
  String recordId,
  String incarnationId,
  String editionId,
});

ComicAttachmentScope? localComicScope(MediaEntry entry, String owner) {
  final incarnation = entry.incarnationId;
  if (incarnation == null || entry.isFanfic || !isDiscoverComic(entry)) {
    return null;
  }
  return (
    owner: owner,
    recordId: entry.id,
    incarnationId: incarnation,
    editionId: localComicEdition(entry),
  );
}

String localComicEdition(MediaEntry entry) {
  final edition = jsonEncode([
    entry.title,
    entry.bookAuthor,
    entry.source,
    [...entry.externalIds]..sort(),
    entry.bookIsbn,
    entry.bookPublisher,
    entry.bookLanguage,
    entry.bookEditionYear,
    entry.releaseYear,
    [...entry.platforms]..sort(),
  ]);
  return sha256.convert(utf8.encode(edition)).toString();
}

class StoredComicChapter {
  const StoredComicChapter(this.id, this.title, this.token, this.pages);
  final String id;
  final String title;
  final String token;
  final int pages;
}

class LocalComicStore {
  LocalComicStore({this._factory, this._path});

  static final device = LocalComicStore();
  static const _chunkBytes = 128 * 1024;
  static const _maxPageBytes = 12 * 1024 * 1024;
  static const _scopeWhere =
      'owner = ? AND record_id = ? AND incarnation_id = ? AND edition_id = ?';
  static const _chapterWhere = '$_scopeWhere AND chapter_id = ?';

  final DatabaseFactory? _factory;
  final String? _path;
  Future<Database>? _opening;
  final _replaced = ValueNotifier<String?>(null);
  ValueListenable<String?> get replaced => _replaced;
  final _leases = <String, Object>{};

  Future<Database> _open() =>
      _opening ??= _connect().catchError((Object error, StackTrace stack) {
        _opening = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<Database> _connect() async {
    final factory = _factory ?? databaseFactory;
    final path =
        _path ??
        await platform.localEpubDatabasePath(
          factory,
          filename: 'miauboxd_comic_local.db',
        );
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await db.execute('''
CREATE TABLE comic_chapters (
  token TEXT PRIMARY KEY NOT NULL,
  owner TEXT NOT NULL,
  record_id TEXT NOT NULL,
  incarnation_id TEXT NOT NULL,
  edition_id TEXT NOT NULL,
  chapter_id TEXT NOT NULL,
  label TEXT NOT NULL,
  label_key TEXT NOT NULL,
  page_count INTEGER NOT NULL CHECK (page_count BETWEEN 1 AND 250),
  marker_page INTEGER,
  marker_mode INTEGER,
  marker_fraction REAL,
  marker_at INTEGER,
  UNIQUE (owner, record_id, incarnation_id, edition_id, chapter_id),
  UNIQUE (owner, record_id, incarnation_id, edition_id, label_key)
)
''');
          await db.execute('''
CREATE TABLE comic_pages (
  token TEXT NOT NULL REFERENCES comic_chapters(token) ON DELETE CASCADE,
  page INTEGER NOT NULL,
  label TEXT,
  width INTEGER NOT NULL,
  height INTEGER NOT NULL,
  mime TEXT NOT NULL,
  byte_count INTEGER NOT NULL CHECK (byte_count BETWEEN 1 AND 12582912),
  PRIMARY KEY (token, page)
)
''');
          await db.execute('''
CREATE TABLE comic_page_chunks (
  token TEXT NOT NULL,
  page INTEGER NOT NULL,
  chunk INTEGER NOT NULL,
  bytes BLOB NOT NULL CHECK (length(bytes) BETWEEN 1 AND 131072),
  PRIMARY KEY (token, page, chunk),
  FOREIGN KEY (token, page) REFERENCES comic_pages(token, page) ON DELETE CASCADE
)
''');
        },
      ),
    );
  }

  List<Object> _args(ComicAttachmentScope scope) => [
    scope.owner,
    scope.recordId,
    scope.incarnationId,
    scope.editionId,
  ];

  Future<List<StoredComicChapter>> chapters(ComicAttachmentScope scope) async {
    final db = await _open();
    final rows = await db.query(
      'comic_chapters',
      columns: ['chapter_id', 'label', 'token', 'page_count'],
      where: _scopeWhere,
      whereArgs: _args(scope),
      orderBy: 'rowid',
    );
    return rows
        .map(
          (row) => StoredComicChapter(
            row['chapter_id'] as String,
            row['label'] as String,
            row['token'] as String,
            row['page_count'] as int,
          ),
        )
        .toList(growable: false);
  }

  Future<bool> pickAndSave(
    ComicAttachmentScope scope, {
    required String title,
    required bool Function() current,
    StoredComicChapter? replacing,
    ComicChapterFilePicker? picker,
    ComicArchiveProgress? progress,
  }) async {
    final label = replacing?.title ?? title.trim();
    if (label.isEmpty ||
        label.length > 80 ||
        title.contains(RegExp(r'[\x00-\x1f\x7f-\x9f]'))) {
      throw const FormatException('Informe o nome do capítulo.');
    }
    if (!current()) return false;
    final selected = await (picker ?? pickComicChapterFile)();
    if (selected == null || !current()) return false;
    PreparedComicArchive? archive;
    final chapterId = replacing?.id ?? _newChapterId();
    try {
      archive = await prepareLocalComicArchive(
        selected,
        stillCurrent: current,
        progress: progress,
      );
      if (archive == null || !current()) return false;
      final imported = archive
          .buildSources(
            ownerScope: scope.owner,
            workId: scope.incarnationId,
            editionId: scope.editionId,
            chapters: [(start: 1, title: label)],
            stillCurrent: current,
            singleChapterId: chapterId,
          )
          .single;
      await archive.checkCommitSpace();
      if (!current()) return false;
      final db = await _open();
      progress?.call('Salvando páginas', 0, imported.pageCount);
      await db.transaction((txn) async {
        _requireCurrent(current);
        if (replacing != null) {
          final count = await txn.delete(
            'comic_chapters',
            where: '$_chapterWhere AND token = ?',
            whereArgs: [..._args(scope), chapterId, replacing.token],
          );
          if (count != 1) {
            throw const FormatException('O arquivo do capítulo mudou.');
          }
        } else if (await _labelExists(txn, scope, label)) {
          throw const FormatException(
            'Já existe um capítulo com esse nome. Abra os capítulos para substituir o arquivo.',
          );
        }
        await _insertChapter(
          txn,
          scope,
          imported,
          current,
          progress: (page) =>
              progress?.call('Salvando páginas', page, imported.pageCount),
        );
        _requireCurrent(current);
      });
    } catch (_) {
      if (!current()) return false;
      rethrow;
    } finally {
      await archive?.dispose();
    }
    if (replacing != null) {
      _leases.remove(replacing.token);
      _replaced.value = replacing.token;
    }
    return current();
  }

  Future<bool> saveArchive(
    ComicAttachmentScope scope, {
    required PreparedComicArchive archive,
    required List<ComicArchiveChapter> chapters,
    required bool Function() current,
    ComicArchiveProgress? progress,
  }) async {
    if (!current()) return false;
    try {
      final sources = archive.buildSources(
        ownerScope: scope.owner,
        workId: scope.incarnationId,
        editionId: scope.editionId,
        chapters: chapters,
        stillCurrent: current,
      );
      await archive.checkCommitSpace();
      if (!current()) return false;
      final total = sources.fold<int>(
        0,
        (sum, source) => sum + source.pageCount,
      );
      var completed = 0;
      final db = await _open();
      progress?.call('Salvando páginas', 0, total);
      // Check every label and write every manifest in the SAME transaction.
      // No replacement/deletion path is reachable from a new archive import.
      await db.transaction((txn) async {
        _requireCurrent(current);
        for (final source in sources) {
          if (await _labelExists(txn, scope, source.title)) {
            throw const FormatException(
              'Já existe um capítulo com esse nome. Altere o nome ou substitua o arquivo pela lista de capítulos.',
            );
          }
        }
        for (final source in sources) {
          await _insertChapter(
            txn,
            scope,
            source,
            current,
            progress: (page) =>
                progress?.call('Salvando páginas', completed + page, total),
          );
          completed += source.pageCount;
        }
        _requireCurrent(current);
      });
    } catch (_) {
      if (!current()) return false;
      rethrow;
    }
    return current();
  }

  Future<void> _insertChapter(
    Transaction txn,
    ComicAttachmentScope scope,
    ComicChapterPageSource imported,
    bool Function() current, {
    void Function(int page)? progress,
  }) async {
    _requireCurrent(current);
    final token = imported.identity.attachmentToken;
    final chapterId = imported.identity.chapterId;
    await txn.insert('comic_chapters', {
      'token': token,
      'owner': scope.owner,
      'record_id': scope.recordId,
      'incarnation_id': scope.incarnationId,
      'edition_id': scope.editionId,
      'chapter_id': chapterId,
      'label': imported.title,
      'label_key': imported.title.toLowerCase(),
      'page_count': imported.pageCount,
    });
    for (var index = 0; index < imported.pageCount; index++) {
      _requireCurrent(current);
      final page = imported.descriptorAt(index);
      final bytes = await imported.loadPage(index);
      await txn.insert('comic_pages', {
        'token': token,
        'page': index,
        'label': page.label,
        'width': page.width,
        'height': page.height,
        'mime': page.mimeType,
        'byte_count': bytes.length,
      });
      final batch = txn.batch();
      for (var offset = 0; offset < bytes.length; offset += _chunkBytes) {
        batch.insert('comic_page_chunks', {
          'token': token,
          'page': index,
          'chunk': offset ~/ _chunkBytes,
          'bytes': Uint8List.sublistView(
            bytes,
            offset,
            math.min(offset + _chunkBytes, bytes.length),
          ),
        });
      }
      await batch.commit(noResult: true);
      _requireCurrent(current);
      progress?.call(index + 1);
    }
  }

  Future<bool> _labelExists(
    Transaction txn,
    ComicAttachmentScope scope,
    String label,
  ) async => (await txn.query(
    'comic_chapters',
    columns: ['token'],
    where: '$_scopeWhere AND label_key = ?',
    whereArgs: [..._args(scope), label.toLowerCase()],
    limit: 1,
  )).isNotEmpty;

  Future<StoredComicReading?> openChapter(
    ComicAttachmentScope scope,
    StoredComicChapter chapter, {
    required bool Function() current,
  }) async {
    if (!current()) return null;
    final db = await _open();
    final rows = await db.rawQuery(
      '''
SELECT p.page, p.label, p.width, p.height, p.mime, p.byte_count
FROM comic_pages p JOIN comic_chapters c ON p.token = c.token
WHERE c.owner = ? AND c.record_id = ? AND c.incarnation_id = ?
  AND c.edition_id = ? AND c.chapter_id = ? AND c.token = ?
ORDER BY p.page LIMIT 251
''',
      [..._args(scope), chapter.id, chapter.token],
    );
    if (!current() || rows.isEmpty) return null;
    if (rows.length != chapter.pages ||
        rows.length > 250 ||
        Iterable<int>.generate(rows.length).any((i) => rows[i]['page'] != i)) {
      throw const FormatException(
        'O arquivo salvo do capítulo está incompleto.',
      );
    }
    return StoredComicReading._(this, db, scope, chapter, rows, current);
  }

  @visibleForTesting
  Future<void> close() async {
    await (await _opening)?.close();
    _opening = null;
  }
}

void _requireCurrent(bool Function() current) {
  if (!current()) throw StateError('O capítulo não está mais disponível.');
}

String _newChapterId() {
  final random = math.Random.secure();
  return List.generate(
    24,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class StoredComicReading
    implements ComicChapterPageSource, ComicReadingMarkerStore {
  StoredComicReading._(
    this._store,
    this._db,
    this._scope,
    this._chapter,
    this._pages,
    this._current,
  );

  final LocalComicStore _store;
  final Database _db;
  final ComicAttachmentScope _scope;
  final StoredComicChapter _chapter;
  final List<Map<String, Object?>> _pages;
  final bool Function() _current;
  Object? _lease;
  bool _revoked = false;

  String get _token => _chapter.token;
  bool get _available => !_revoked && _current();

  void revoke() {
    _revoked = true;
    release();
  }

  void release() {
    if (identical(_store._leases[_token], _lease)) {
      _store._leases.remove(_token);
    }
    _lease = null;
  }

  @override
  ComicChapterIdentity get identity => (
    ownerScope: _scope.owner,
    workId: _scope.incarnationId,
    editionId: _scope.editionId,
    chapterId: _chapter.id,
    attachmentToken: _token,
  );
  @override
  String get title => _chapter.title;
  @override
  int get pageCount => _pages.length;

  @override
  ComicPageDescriptor descriptorAt(int index) {
    final row = _pages[index];
    return ComicPageDescriptor(
      index: index,
      label: row['label'] as String?,
      width: row['width'] as int,
      height: row['height'] as int,
      mimeType: row['mime'] as String,
    );
  }

  @override
  Future<Uint8List> loadPage(int index) async {
    _requireCurrent(() => _available);
    final length = _pages[index]['byte_count'] as int;
    if (length <= 0 || length > LocalComicStore._maxPageBytes) {
      throw const FormatException('Tamanho da página inválido.');
    }
    final bytes = Uint8List(length);
    for (
      var offset = 0;
      offset < length;
      offset += LocalComicStore._chunkBytes
    ) {
      final rows = await _db.query(
        'comic_page_chunks',
        columns: ['bytes'],
        where: 'token = ? AND page = ? AND chunk = ?',
        whereArgs: [_token, index, offset ~/ LocalComicStore._chunkBytes],
      );
      _requireCurrent(() => _available);
      final chunk = rows.singleOrNull?['bytes'];
      final end = math.min(offset + LocalComicStore._chunkBytes, length);
      if (chunk is! Uint8List || chunk.length != end - offset) {
        throw const FormatException('Página salva incompleta.');
      }
      bytes.setRange(offset, end, chunk);
    }
    return bytes;
  }

  @override
  Object begin(ComicChapterIdentity identity) {
    if (identity != this.identity) throw ArgumentError('Capítulo inválido.');
    final lease = Object();
    if (_available) {
      _lease = lease;
      _store._leases[_token] = lease;
    }
    return lease;
  }

  @override
  bool isCurrent(ComicChapterIdentity identity, Object lease) =>
      _available &&
      this.identity == identity &&
      identical(_store._leases[_token], lease);

  @override
  Future<ComicReadingMarker?> load(
    ComicChapterIdentity identity,
    Object lease,
  ) async {
    if (!isCurrent(identity, lease)) return null;
    final rows = await _db.query(
      'comic_chapters',
      columns: ['marker_page', 'marker_mode', 'marker_fraction', 'marker_at'],
      where: 'token = ?',
      whereArgs: [_token],
    );
    final row = rows.singleOrNull;
    final page = row?['marker_page'] as int?;
    final mode = row?['marker_mode'] as int?;
    final at = row?['marker_at'] as int?;
    if (!isCurrent(identity, lease) ||
        page == null ||
        page < 0 ||
        page >= pageCount ||
        mode == null ||
        mode < 0 ||
        mode >= ComicReadingMode.values.length ||
        at == null) {
      return null;
    }
    return ComicReadingMarker(
      identity: identity,
      pageIndex: page,
      mode: ComicReadingMode.values[mode],
      pageFraction: (row?['marker_fraction'] as num?)?.toDouble() ?? 0,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
    );
  }

  @override
  Future<void> save(ComicReadingMarker marker, Object lease) async {
    bool current() => isCurrent(marker.identity, lease);
    if (!current() || marker.pageIndex < 0 || marker.pageIndex >= pageCount) {
      return;
    }
    try {
      await _db.transaction((txn) async {
        _requireCurrent(current);
        await txn.update(
          'comic_chapters',
          {
            'marker_page': marker.pageIndex,
            'marker_mode': marker.mode.index,
            'marker_fraction': marker.pageFraction,
            'marker_at': marker.updatedAt.millisecondsSinceEpoch,
          },
          where: 'token = ?',
          whereArgs: [_token],
        );
        _requireCurrent(current);
      });
    } catch (_) {
      if (current()) rethrow;
    }
  }
}

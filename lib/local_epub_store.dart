import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'local_epub.dart';
import 'local_pdf_format.dart';
import 'local_epub_store_native.dart'
    if (dart.library.js_interop) 'local_epub_store_web.dart'
    as platform;

class LocalEpubHeader {
  const LocalEpubHeader({
    required this.filename,
    required this.byteCount,
    required this.attachmentToken,
  });

  final String filename;
  final int byteCount;
  final String attachmentToken;
}

class _LocalRemovalCancelled implements Exception {
  const _LocalRemovalCancelled();
}

class LocalEpubDocument {
  const LocalEpubDocument({
    required this.bytes,
    required this.filename,
    this.location,
    this.attachmentToken = '',
  });

  final Uint8List bytes;
  final String filename;
  final String? location;
  final String attachmentToken;
}

/// A device-local attachment database, deliberately separate from LibraryStore.
/// It is never serialized into a media entry, cloud sync, or app backup.
class LocalEpubStore {
  LocalEpubStore({this._factory, this._databasePath});

  static const maxFileBytes = 32 * 1024 * 1024;
  static const maxLocalBytes = 256 * 1024 * 1024;
  static const maxLocationBytes = 4096;
  static const maxCoverBytes = 512 * 1024;
  // Rows must fit Android's SQLite CursorWindow even with cursor overhead.
  static const _chunkBytes = 128 * 1024;

  final DatabaseFactory? _factory;
  final String? _databasePath;
  Future<Database>? _opening;

  // In-memory guard closes the event-loop gap between an awaited SQLite
  // check and the corresponding navigation. Keyed by opaque scoped book ID:
  // replacement of an attachment invalidates its predecessor as well.
  static final _koSyncLeaseGenerations = <String, Object>{};

  Object _invalidateKoSyncLease(String id) =>
      _koSyncLeaseGenerations[id] = Object();

  bool koSyncLeaseGenerationCurrent(String bookId, Object generation) =>
      identical(_koSyncLeaseGenerations[_key(bookId)], generation);

  Future<Database> _open() {
    return _opening ??= _connect().catchError((Object e, StackTrace st) {
      _opening = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<Database> _connect() async {
    final factory = _factory ?? databaseFactory;
    final path = _databasePath ?? await platform.localEpubDatabasePath(factory);
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 7,
        onUpgrade: (database, oldVersion, _) async {
          if (oldVersion < 2) {
            await database.execute(
              'ALTER TABLE epub_documents ADD COLUMN numbered_pages INTEGER',
            );
          }
          if (oldVersion < 4) {
            await database.execute(_fanficCoverTable);
          }
          if (oldVersion < 5) {
            await database.execute(_bookCoverTable);
          }
          if (oldVersion < 6) {
            await database.execute(
              "ALTER TABLE epub_documents ADD COLUMN attachment_token TEXT NOT NULL DEFAULT ''",
            );
            await database.execute(
              "UPDATE epub_documents SET attachment_token = lower(hex(randomblob(24))) WHERE attachment_token = ''",
            );
            await database.execute(_attachmentIdentityTrigger);
          }
          if (oldVersion < 7) {
            await database.execute(
              'ALTER TABLE epub_documents ADD COLUMN kosync_baseline TEXT',
            );
            await database.execute(
              'ALTER TABLE epub_documents ADD COLUMN kosync_reader_lease TEXT',
            );
          }
          if (oldVersion < 3) {
            await database.execute(
              'ALTER TABLE epub_documents ADD COLUMN chosen_cover BLOB',
            );
          }
        },
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (database, _) async {
          await database.execute(_fanficCoverTable);
          await database.execute(_bookCoverTable);
          await database.execute('''
CREATE TABLE epub_documents (
  id TEXT PRIMARY KEY NOT NULL,
  filename TEXT NOT NULL,
  byte_count INTEGER NOT NULL CHECK (byte_count > 0 AND byte_count <= $maxFileBytes),
  location TEXT,
  numbered_pages INTEGER,
  chosen_cover BLOB,
  attachment_token TEXT NOT NULL DEFAULT '',
  kosync_baseline TEXT,
  kosync_reader_lease TEXT
)
''');
          await database.execute(_attachmentIdentityTrigger);
          await database.execute('''
CREATE TABLE epub_chunks (
  document_id TEXT NOT NULL REFERENCES epub_documents(id) ON DELETE CASCADE,
  sequence INTEGER NOT NULL,
  data BLOB NOT NULL CHECK (length(data) > 0 AND length(data) <= $_chunkBytes),
  PRIMARY KEY(document_id, sequence)
)
''');
        },
      ),
    );
  }

  // An older already-open reader can still insert without the new column.
  // Give that replacement a fresh identity too, rather than reusing a legacy
  // token or silently letting an old confirmation remove it.
  static const _attachmentIdentityTrigger = '''
CREATE TRIGGER epub_attachment_identity_insert
AFTER INSERT ON epub_documents
WHEN NEW.attachment_token = ''
BEGIN
  UPDATE epub_documents SET attachment_token = lower(hex(randomblob(24)))
  WHERE id = NEW.id;
END
''';

  static const _fanficCoverTable =
      '''
CREATE TABLE local_fanfic_covers (
  id TEXT PRIMARY KEY NOT NULL,
  data BLOB NOT NULL CHECK (length(data) BETWEEN 1 AND $maxCoverBytes)
)
''';

  // Ordinary book covers have their own table; do not overload fanfic or
  // ebook records. This database is excluded from device/cloud backups.
  static const _bookCoverTable =
      '''
CREATE TABLE local_book_covers (
  id TEXT PRIMARY KEY NOT NULL,
  data BLOB NOT NULL CHECK (length(data) BETWEEN 1 AND $maxCoverBytes)
)
''';

  Future<Uint8List?> readBookCover(String scopedBookId) async {
    final rows = await (await _open()).query(
      'local_book_covers',
      columns: ['data'],
      where: 'id = ?',
      whereArgs: [_key(scopedBookId)],
    );
    final data = rows.singleOrNull?['data'];
    return data is Uint8List ? data : null;
  }

  /// Only opaque key presence is read for library/queue reconciliation.
  Future<Set<String>> existingBookCovers(Iterable<String> scopedIds) async {
    final byHash = {for (final id in scopedIds) _key(id): id};
    final rows = await (await _open()).query(
      'local_book_covers',
      columns: ['id'],
    );
    return {for (final row in rows) ?byHash[row['id']]};
  }

  Future<void> writeBookCover(String scopedBookId, Uint8List? data) async {
    final db = await _open();
    final id = _key(scopedBookId);
    if (data == null) {
      await db.delete('local_book_covers', where: 'id = ?', whereArgs: [id]);
      return;
    }
    if (data.isEmpty || data.length > maxCoverBytes) {
      throw const FormatException('Capa local inválida.');
    }
    await db.transaction((txn) async {
      final used = await txn.rawQuery(
        'SELECT COALESCE(SUM(length(data)), 0) AS total '
        'FROM local_book_covers WHERE id != ?',
        [id],
      );
      if ((used.single['total'] as int) + data.length > 32 * 1024 * 1024) {
        throw const FormatException('Limite de capas locais atingido.');
      }
      await txn.insert('local_book_covers', {
        'id': id,
        'data': data,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<Uint8List?> readFanficCover(String scopedBookId) async {
    final rows = await (await _open()).query(
      'local_fanfic_covers',
      columns: ['data'],
      where: 'id = ?',
      whereArgs: [_key(scopedBookId)],
    );
    final data = rows.singleOrNull?['data'];
    return data is Uint8List ? data : null;
  }

  Future<void> writeFanficCover(String scopedBookId, Uint8List? data) async {
    final id = _key(scopedBookId);
    final db = await _open();
    if (data == null) {
      await db.delete('local_fanfic_covers', where: 'id = ?', whereArgs: [id]);
      return;
    }
    if (data.isEmpty || data.length > maxCoverBytes) {
      throw const FormatException('Capa local inválida.');
    }
    await db.transaction((txn) async {
      final used = await txn.rawQuery(
        'SELECT COALESCE(SUM(length(data)), 0) AS total '
        'FROM local_fanfic_covers WHERE id != ?',
        [id],
      );
      if ((used.single['total'] as int) + data.length > 32 * 1024 * 1024) {
        throw const FormatException('Limite de capas locais atingido.');
      }
      await txn.insert('local_fanfic_covers', {
        'id': id,
        'data': data,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  static String _key(String id) {
    if (id.trim().isEmpty || id.length > 2048) {
      throw ArgumentError('Identificador de livro inválido.');
    }
    return sha256.convert(utf8.encode(id)).toString();
  }

  static bool _zipHeader(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4b &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;

  static String _safeFilename(String filename) {
    final base = filename.split(RegExp(r'[/\\]')).last;
    final safe = String.fromCharCodes(
      base.runes
          .where(
            (character) =>
                character >= 32 &&
                character != 127 &&
                character != 0x061c &&
                character != 0x200e &&
                character != 0x200f &&
                !(character >= 0x202a && character <= 0x202e) &&
                !(character >= 0x2066 && character <= 0x2069),
          )
          .take(180),
    ).trim();
    final lower = base.toLowerCase().trim();
    final extension = lower.endsWith('.epub')
        ? '.epub'
        : lower.endsWith('.html')
        ? '.html'
        : lower.endsWith('.htm')
        ? '.htm'
        : lower.endsWith('.pdf')
        ? '.pdf'
        : throw const FormatException('Escolha um EPUB, HTML ou PDF.');
    return safe.length > extension.length &&
            safe.toLowerCase().endsWith(extension)
        ? safe
        : 'Livro$extension';
  }

  /// An attachment badge can check the header row without loading any bytes.
  Future<bool> contains(String bookId) async {
    final id = _key(bookId);
    final rows = await (await _open()).query(
      'epub_documents',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// A cheap snapshot of the file, without reading its chunks or cover.
  Future<LocalEpubHeader?> header(String bookId) async {
    final rows = await (await _open()).query(
      'epub_documents',
      columns: ['filename', 'byte_count', 'attachment_token'],
      where: 'id = ?',
      whereArgs: [_key(bookId)],
      limit: 1,
    );
    final row = rows.singleOrNull;
    if (row == null) return null;
    return LocalEpubHeader(
      filename: row['filename'] as String,
      byteCount: row['byte_count'] as int,
      attachmentToken: row['attachment_token'] as String,
    );
  }

  /// Null means no attachment; a null value in the record is legacy metadata.
  Future<({int? numberedPages, bool exists, String filename})?> pagination(
    String bookId,
  ) async {
    final rows = await (await _open()).query(
      'epub_documents',
      columns: ['numbered_pages', 'filename'],
      where: 'id = ?',
      whereArgs: [_key(bookId)],
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : (
            numberedPages: rows.single['numbered_pages'] as int?,
            exists: true,
            filename: rows.single['filename'] as String,
          );
  }

  /// Only the opted-in thumbnail, never the EPUB payload.
  Future<Uint8List?> readCover(String bookId) async {
    final rows = await (await _open()).query(
      'epub_documents',
      columns: ['chosen_cover'],
      where: 'id = ?',
      whereArgs: [_key(bookId)],
      limit: 1,
    );
    final bytes = rows.singleOrNull?['chosen_cover'];
    return bytes is Uint8List &&
            bytes.isNotEmpty &&
            bytes.length <= maxCoverBytes
        ? bytes
        : null;
  }

  Future<LocalEpubDocument?> read(String bookId) async {
    final id = _key(bookId);
    return (await _open()).transaction((txn) async {
      final rows = await txn.query(
        'epub_documents',
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final row = rows.single;
      final size = row['byte_count'] as int;
      final filename = row['filename'] as String;
      _validateSize(size, filename);
      final bytes = Uint8List(size);
      for (
        var position = 0, sequence = 0;
        position < size;
        position += _chunkBytes, sequence++
      ) {
        final chunk = await txn.query(
          'epub_chunks',
          columns: ['data'],
          where: 'document_id = ? AND sequence = ?',
          whereArgs: [id, sequence],
          limit: 1,
        );
        final data = chunk.singleOrNull?['data'];
        final end = (position + _chunkBytes).clamp(0, size).toInt();
        if (data is! Uint8List || data.length != end - position) {
          throw const FormatException('Arquivo de leitura local incompleto.');
        }
        bytes.setRange(position, end, data);
      }
      _validateHeader(bytes, filename);
      return LocalEpubDocument(
        bytes: bytes,
        filename: filename,
        location: row['location'] as String?,
        attachmentToken: row['attachment_token'] as String,
      );
    });
  }

  static void _validateSize(int size, String filename) {
    final isHtml = LocalEpub.isHtmlFilename(filename);
    final limit = isHtml ? LocalEpub.maxHtmlBytes : maxFileBytes;
    if (size <= 0 || size > limit) {
      throw FormatException(
        isHtml
            ? 'Escolha um HTML de até 2 MiB.'
            : 'Escolha um EPUB ou PDF de até 32 MiB.',
      );
    }
  }

  static void _validateHeader(Uint8List bytes, String filename) {
    if (LocalEpub.isHtmlFilename(filename)) return;
    if (isLocalPdfName(filename)) {
      if (!hasLocalPdfHeader(bytes)) {
        throw const FormatException('PDF local inválido.');
      }
    } else if (!_zipHeader(bytes)) {
      throw const FormatException('EPUB local inválido.');
    }
  }

  Future<void> save(
    String bookId,
    Uint8List bytes, {
    required String filename,
    int? numberedPages,
    Uint8List? cover,
  }) async {
    final id = _key(bookId);
    final safeFilename = _safeFilename(filename);
    _validateSize(bytes.length, safeFilename);
    _validateHeader(bytes, safeFilename);
    // Capture caller-owned data before any asynchronous write.
    final data = Uint8List.fromList(bytes);
    if (cover != null &&
        (cover.isEmpty ||
            cover.length > maxCoverBytes ||
            LocalEpub.isHtmlFilename(safeFilename))) {
      throw const FormatException('Capa local inválida.');
    }
    final chosenCover = cover == null ? null : Uint8List.fromList(cover);
    final random = Random.secure();
    final attachmentToken = base64UrlEncode(
      List<int>.generate(24, (_) => random.nextInt(256)),
    );
    _invalidateKoSyncLease(id);
    await (await _open()).transaction((txn) async {
      final total = await txn.rawQuery(
        'SELECT COALESCE(SUM(byte_count + COALESCE(length(chosen_cover), 0)), 0) AS total '
        'FROM epub_documents WHERE id != ?',
        [id],
      );
      if ((total.single['total'] as int) +
              data.length +
              (chosenCover?.length ?? 0) >
          maxLocalBytes) {
        throw const FormatException('Limite de armazenamento local atingido.');
      }
      // Rollback leaves both the existing bytes and its position untouched.
      await txn.delete('epub_documents', where: 'id = ?', whereArgs: [id]);
      await txn.insert('epub_documents', {
        'id': id,
        'filename': safeFilename,
        'byte_count': data.length,
        'attachment_token': attachmentToken,
        'chosen_cover': ?chosenCover,
        if (numberedPages != null)
          'numbered_pages': numberedPages.clamp(0, 20000),
      });
      for (
        var position = 0, sequence = 0;
        position < data.length;
        position += _chunkBytes, sequence++
      ) {
        final end = (position + _chunkBytes).clamp(0, data.length).toInt();
        await txn.insert('epub_chunks', {
          'document_id': id,
          'sequence': sequence,
          'data': Uint8List.sublistView(data, position, end),
        });
      }
    });
  }

  Future<bool> updateLocation(
    String bookId,
    String location, {
    String? expectedAttachmentToken,
    String? koSyncReaderLease,
  }) async {
    final id = _key(bookId);
    if (utf8.encode(location).length > maxLocationBytes) {
      throw ArgumentError('Posição de leitura grande demais.');
    }
    // Any non-leased write can supersede a reader's checkpoint.
    if (koSyncReaderLease == null) _invalidateKoSyncLease(id);
    final updated = await (await _open()).rawUpdate(
      'UPDATE epub_documents SET location = ?, kosync_baseline = NULL, '
      'kosync_reader_lease = CASE WHEN kosync_reader_lease = ? '
      'THEN kosync_reader_lease ELSE NULL END WHERE id = ?'
      '${expectedAttachmentToken == null ? '' : ' AND attachment_token = ?'}'
      '${koSyncReaderLease == null ? '' : ' AND kosync_reader_lease = ?'}',
      [
        location,
        koSyncReaderLease,
        id,
        ?expectedAttachmentToken,
        ?koSyncReaderLease,
      ],
    );
    return updated == 1;
  }

  /// Consume the clean checkpoint and claim a reader atomically.
  Future<({String lease, String? baseline, Object generation})?>
  beginKoSyncReader(
    String bookId,
    String attachmentToken,
    String? expectedLocation,
  ) async {
    final id = _key(bookId);
    final generation = _invalidateKoSyncLease(id);
    final random = Random.secure();
    final lease = base64UrlEncode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    return (await _open()).transaction((txn) async {
      final rows = await txn.query(
        'epub_documents',
        columns: ['kosync_baseline'],
        where: 'id = ? AND attachment_token = ? AND location IS ?',
        whereArgs: [id, attachmentToken, expectedLocation],
      );
      final row = rows.singleOrNull;
      if (row == null) return null;
      final count = await txn.update(
        'epub_documents',
        {'kosync_baseline': null, 'kosync_reader_lease': lease},
        where: 'id = ? AND attachment_token = ? AND location IS ?',
        whereArgs: [id, attachmentToken, expectedLocation],
      );
      return count == 1
          ? (
              lease: lease,
              baseline: row['kosync_baseline'] as String?,
              generation: generation,
            )
          : null;
    });
  }

  Future<bool> koSyncReaderCurrent(
    String bookId,
    String attachmentToken,
    String lease,
  ) async => (await (await _open()).query(
    'epub_documents',
    columns: ['id'],
    where: 'id = ? AND attachment_token = ? AND kosync_reader_lease = ?',
    whereArgs: [_key(bookId), attachmentToken, lease],
  )).isNotEmpty;

  Future<bool> finishKoSyncReader(
    String bookId,
    String attachmentToken,
    String lease, {
    String? cleanLocation,
    String? cleanBaseline,
  }) async {
    if (cleanBaseline != null &&
        (cleanLocation == null || utf8.encode(cleanBaseline).length > 4096)) {
      return false;
    }
    final count = await (await _open()).update(
      'epub_documents',
      {'kosync_baseline': cleanBaseline, 'kosync_reader_lease': null},
      where:
          'id = ? AND attachment_token = ? AND kosync_reader_lease = ?'
          '${cleanBaseline == null ? '' : ' AND location = ?'}',
      whereArgs: [
        _key(bookId),
        attachmentToken,
        lease,
        if (cleanBaseline != null) cleanLocation,
      ],
    );
    return count == 1;
  }

  /// Compare-and-delete inside a transaction. A file replaced after the
  /// confirmation is never deleted, even if its name and size are unchanged.
  Future<bool> deleteIfUnchanged(
    String bookId,
    String attachmentToken, {
    required Future<bool> Function() current,
  }) async {
    final id = _key(bookId);
    _invalidateKoSyncLease(id);
    try {
      return await (await _open()).transaction((txn) async {
        if (!await current()) return false;
        final deleted = await txn.delete(
          'epub_documents',
          where: 'id = ? AND attachment_token = ?',
          whereArgs: [id, attachmentToken],
        );
        if (!await current()) throw const _LocalRemovalCancelled();
        return deleted == 1;
      });
    } on _LocalRemovalCancelled {
      return false;
    }
  }

  Future<void> delete(String bookId) async {
    final id = _key(bookId);
    _invalidateKoSyncLease(id);
    await (await _open()).delete(
      'epub_documents',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }
}

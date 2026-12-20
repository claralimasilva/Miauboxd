import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import 'local_epub.dart';
import 'local_pdf_format.dart';
import 'local_epub_store_native.dart'
    if (dart.library.js_interop) 'local_epub_store_web.dart'
    as platform;

class LocalEpubDocument {
  const LocalEpubDocument({
    required this.bytes,
    required this.filename,
    this.location,
  });

  final Uint8List bytes;
  final String filename;
  final String? location;
}

/// A device-local attachment database, deliberately separate from LibraryStore.
/// It is never serialized into a media entry, cloud sync, or app backup.
class LocalEpubStore {
  LocalEpubStore({this._factory, this._databasePath});

  static const maxFileBytes = 32 * 1024 * 1024;
  static const maxLocalBytes = 256 * 1024 * 1024;
  static const maxLocationBytes = 4096;
  // Rows must fit Android's SQLite CursorWindow even with cursor overhead.
  static const _chunkBytes = 128 * 1024;

  final DatabaseFactory? _factory;
  final String? _databasePath;
  Future<Database>? _opening;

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
        version: 2,
        onUpgrade: (database, oldVersion, _) async {
          if (oldVersion < 2) {
            await database.execute(
              'ALTER TABLE epub_documents ADD COLUMN numbered_pages INTEGER',
            );
          }
        },
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (database, _) async {
          await database.execute('''
CREATE TABLE epub_documents (
  id TEXT PRIMARY KEY NOT NULL,
  filename TEXT NOT NULL,
  byte_count INTEGER NOT NULL CHECK (byte_count > 0 AND byte_count <= $maxFileBytes),
  location TEXT,
  numbered_pages INTEGER
)
''');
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

  /// Null means no attachment; a null value in the record is legacy metadata.
  Future<({int? numberedPages, bool exists})?> pagination(String bookId) async {
    final rows = await (await _open()).query(
      'epub_documents',
      columns: ['numbered_pages'],
      where: 'id = ?',
      whereArgs: [_key(bookId)],
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : (numberedPages: rows.single['numbered_pages'] as int?, exists: true);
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
  }) async {
    final id = _key(bookId);
    final safeFilename = _safeFilename(filename);
    _validateSize(bytes.length, safeFilename);
    _validateHeader(bytes, safeFilename);
    // Capture caller-owned data before any asynchronous write.
    final data = Uint8List.fromList(bytes);
    await (await _open()).transaction((txn) async {
      final total = await txn.rawQuery(
        'SELECT COALESCE(SUM(byte_count), 0) AS total '
        'FROM epub_documents WHERE id != ?',
        [id],
      );
      if ((total.single['total'] as int) + data.length > maxLocalBytes) {
        throw const FormatException('Limite de armazenamento local atingido.');
      }
      // Rollback leaves both the existing bytes and its position untouched.
      await txn.delete('epub_documents', where: 'id = ?', whereArgs: [id]);
      await txn.insert('epub_documents', {
        'id': id,
        'filename': safeFilename,
        'byte_count': data.length,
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

  Future<void> updateLocation(String bookId, String location) async {
    final id = _key(bookId);
    if (utf8.encode(location).length > maxLocationBytes) {
      throw ArgumentError('Posição de leitura grande demais.');
    }
    await (await _open()).update(
      'epub_documents',
      {'location': location},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(String bookId) async {
    final id = _key(bookId);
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

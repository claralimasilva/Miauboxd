import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import 'local_epub_store_native.dart'
    if (dart.library.js_interop) 'local_epub_store_web.dart'
    as platform;

/// Public catalog only, never part of the library database or Conta Miau.
class GutenbergCatalogStore {
  GutenbergCatalogStore({DatabaseFactory? factory, String? path})
    : _factory = factory,
      _path = path;

  static const maxBytes = 32 * 1024 * 1024;
  static const _chunkSize = 128 * 1024;
  final DatabaseFactory? _factory;
  final String? _path;
  Future<Database>? _opening;

  Future<Database> _open() =>
      _opening ??= _connect().catchError((Object e, StackTrace st) {
        _opening = null;
        Error.throwWithStackTrace(e, st);
      });

  Future<Database> _connect() async {
    final factory = _factory ?? databaseFactory;
    final path =
        _path ??
        (await platform.localEpubDatabasePath(factory)).replaceFirst(
          'miauboxd_epub_local.db',
          'miauboxd_gutenberg_catalog.db',
        );
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE chunks (sequence INTEGER PRIMARY KEY, bytes BLOB NOT NULL)',
        ),
      ),
    );
  }

  Future<Uint8List?> read() async {
    final db = await _open();
    return db.transaction((txn) async {
      final chunks = await txn.query(
        'chunks',
        orderBy: 'sequence',
        limit: maxBytes ~/ _chunkSize + 1,
      );
      if (chunks.isEmpty) return null;
      final output = BytesBuilder(copy: false);
      for (var i = 0; i < chunks.length; i++) {
        final row = chunks[i];
        final part = row['bytes'];
        if (row['sequence'] != i ||
            part is! Uint8List ||
            part.isEmpty ||
            part.length > _chunkSize ||
            output.length + part.length > maxBytes) {
          throw const FormatException('Catálogo local inválido.');
        }
        output.add(part);
      }
      return output.takeBytes();
    });
  }

  Future<void> save(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException(
        'O catálogo ultrapassa o limite de 32 MB ou está vazio.',
      );
    }
    final db = await _open();
    await db.transaction((txn) async {
      await txn.delete('chunks');
      final batch = txn.batch();
      for (var i = 0; i < bytes.length; i += _chunkSize) {
        batch.insert('chunks', {
          'sequence': i ~/ _chunkSize,
          'bytes': Uint8List.sublistView(
            bytes,
            i,
            (i + _chunkSize).clamp(0, bytes.length),
          ),
        });
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> clear() async {
    await (await _open()).delete('chunks');
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }
}

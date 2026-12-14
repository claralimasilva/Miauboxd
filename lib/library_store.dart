import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'library.dart';

/// The legacy preference is retained as a migration safety copy, not a live mirror.
class LibraryStore {
  LibraryStore._(this.db);

  final Database db;
  static const legacyKey = 'library_v1';
  static const migrationKey = 'library_migrated_v1';
  Map<String, ({int position, String payload})> _saved = {};
  bool _loaded = false;
  Future<void> _tail = Future.value();

  static Future<LibraryStore> open(
    SharedPreferences prefs, {
    DatabaseFactory? factory,
    String? path,
    bool preload = true,
  }) async {
    final backend = factory ?? databaseFactory;
    final database = await backend.openDatabase(
      path ?? '${await backend.getDatabasesPath()}/miauboxd.db',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE library (id TEXT PRIMARY KEY, position INTEGER NOT NULL, kind TEXT NOT NULL, status TEXT NOT NULL, favorite INTEGER NOT NULL, payload TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE INDEX library_position ON library(position)',
          );
          await db.execute(
            'CREATE INDEX library_kind_status ON library(kind, status)',
          );
          await db.execute(
            'CREATE INDEX library_favorite ON library(favorite)',
          );
          await db.execute(
            'CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        },
      ),
    );
    final store = LibraryStore._(database);
    try {
      await database.transaction((txn) async {
        final marker = await txn.query(
          'metadata',
          where: 'key = ?',
          whereArgs: [migrationKey],
        );
        if (marker.isNotEmpty) return;
        final raw = prefs.getString(legacyKey) ?? '[]';
        final entries = decodeLibrary(raw);
        final rows = await txn.query('library');
        if (rows.isNotEmpty) {
          throw StateError('Database contains unverified migration data');
        }
        final batch = txn.batch();
        final ids = <String>{};
        for (var i = 0; i < entries.length; i++) {
          if (!ids.add(entries[i].id)) {
            throw StateError('Duplicate library ID; original data preserved');
          }
          batch.insert('library', store._row(entries[i], i));
        }
        await batch.commit(noResult: true);
        final restored = await txn.query('library', orderBy: 'position');
        final verified = restored
            .map(
              (row) => MediaEntry.fromJson(
                jsonDecode(row['payload'] as String) as Map<String, dynamic>,
              ),
            )
            .toList();
        if (encodeLibrary(verified) != encodeLibrary(entries)) {
          throw StateError('Library migration verification failed');
        }
        await txn.insert('metadata', {'key': migrationKey, 'value': '1'});
      });
      if (preload) await store.read();
      return store;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  Map<String, Object?> _row(MediaEntry entry, int position) => {
    'id': entry.id,
    'position': position,
    'kind': entry.kind.name,
    'status': entry.status.name,
    'favorite': entry.favorite ? 1 : 0,
    'payload': jsonEncode(entry.toJson()),
  };

  Future<List<MediaEntry>> read() {
    final task = _tail.then((_) => _readRows());
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  Future<List<MediaEntry>> _readRows() async {
    final rows = await db.query('library', orderBy: 'position');
    final entries = rows
        .map(
          (row) => MediaEntry.fromJson(
            jsonDecode(row['payload'] as String) as Map<String, dynamic>,
          ),
        )
        .toList();
    _saved = {
      for (final row in rows)
        row['id'] as String: (
          position: row['position'] as int,
          payload: row['payload'] as String,
        ),
    };
    _loaded = true;
    return entries;
  }

  /// Capture mutable entries before queuing. Only changed rows are written.
  Future<bool> save(List<MediaEntry> entries) async {
    final rows = [for (var i = 0; i < entries.length; i++) _row(entries[i], i)];
    final next = {
      for (final row in rows)
        row['id'] as String: (
          position: row['position'] as int,
          payload: row['payload'] as String,
        ),
    };
    if (next.length != rows.length) return false;
    final task = _tail.then((_) async {
      if (!_loaded) await _readRows();
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final id in _saved.keys) {
          if (!next.containsKey(id)) {
            batch.delete('library', where: 'id = ?', whereArgs: [id]);
          }
        }
        for (final row in rows) {
          final id = row['id'] as String;
          if (_saved[id] != next[id]) {
            batch.insert(
              'library',
              row,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
        await batch.commit(noResult: true);
      });
      _saved = next;
    });
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    try {
      await task;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Update a known existing entry without encoding unrelated works.
  Future<bool> saveEntry(MediaEntry entry) async {
    final id = entry.id;
    final payload = jsonEncode(entry.toJson());
    final kind = entry.kind.name;
    final status = entry.status.name;
    final favorite = entry.favorite ? 1 : 0;
    final task = _tail.then((_) async {
      if (!_loaded) await _readRows();
      final old = _saved[id];
      if (old == null) throw StateError('Unknown library entry');
      if (old.payload == payload) return;
      final count = await db.update(
        'library',
        {
          'payload': payload,
          'kind': kind,
          'status': status,
          'favorite': favorite,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (count != 1) throw StateError('Missing library entry');
      _saved[id] = (position: old.position, payload: payload);
    });
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    try {
      await task;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> close() async {
    await _tail;
    await db.close();
  }
}

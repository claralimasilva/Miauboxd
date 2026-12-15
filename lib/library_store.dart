import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'library.dart';
import 'library_activity_index.dart';

/// The legacy preference is retained as a migration safety copy, not a live mirror.
class LibraryStore {
  LibraryStore._(this.db);

  final Database db;
  static const legacyKey = 'library_v1';
  static const migrationKey = 'library_migrated_v1';
  Map<String, ({int position, String payload})> _saved = {};
  bool _loaded = false;
  int _revision = 0;
  int get revision => _revision;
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
        version: 2,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await LibraryActivityIndex.create(db);
        },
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
          await LibraryActivityIndex.create(db);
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
          LibraryActivityIndex.update(batch, entries[i]);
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

  /// Positions refer to the canonical history, preserving exact timestamps.
  Future<Map<String, List<int>>> activityPositions(
    DateTime start,
    DateTime end, {
    required int expectedRevision,
  }) {
    final task = _tail.then((_) async {
      if (revision != expectedRevision) {
        throw StateError('Library changed after statistics snapshot');
      }
      final rows = await db.query(
        'library_activity',
        columns: ['entry_id', 'position'],
        where: 'at_ms >= ? AND at_ms < ?',
        whereArgs: [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
        orderBy: 'entry_id, position',
      );
      final positions = <String, List<int>>{};
      for (final row in rows) {
        positions
            .putIfAbsent(row['entry_id'] as String, () => [])
            .add(row['position'] as int);
      }
      return positions;
    });
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  Future<int> activityCount(DateTime start, DateTime end) {
    final task = _tail.then((_) async {
      final rows = await db.rawQuery(
        'SELECT COUNT(*) AS count FROM library_activity WHERE at_ms >= ? AND at_ms < ?',
        [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
      );
      return rows.single['count'] as int;
    });
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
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
            final old = _saved[id];
            if (old == null) {
              batch.insert('library', row);
            } else {
              batch.update('library', row, where: 'id = ?', whereArgs: [id]);
            }
            if (old?.payload != row['payload']) {
              LibraryActivityIndex.update(
                batch,
                MediaEntry.fromJson(
                  jsonDecode(row['payload'] as String) as Map<String, dynamic>,
                ),
                oldPayload: old?.payload,
              );
            }
          }
        }
        await batch.commit(noResult: true);
      });
      _saved = next;
      _revision++;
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
      await db.transaction((txn) async {
        final count = await txn.update(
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
        final batch = txn.batch();
        LibraryActivityIndex.update(
          batch,
          MediaEntry.fromJson(jsonDecode(payload) as Map<String, dynamic>),
          oldPayload: old.payload,
        );
        await batch.commit(noResult: true);
      });
      _saved[id] = (position: old.position, payload: payload);
      _revision++;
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

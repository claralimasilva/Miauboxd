import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// Separate from personal library. Only these disposable namespaces migrate.
class CacheStore {
  CacheStore._(this.db);
  final Database db;
  static CacheStore? active;
  static Future<CacheStore?>? _opening;

  static Future<CacheStore?> initialize(SharedPreferences prefs) =>
      _opening ??= () async {
        try {
          final store = await open(prefs);
          active = store;
          try {
            await store.prune();
          } catch (_) {
            /* Cache maintenance is optional. */
          }
          return store;
        } catch (_) {
          return null;
        }
      }();

  static Future<CacheStore?> ready() async => active ?? await _opening;
  static const prefixes = [
    'api_cache_v1:',
    'api_episode_v1:',
    'episode_cache_v1:',
  ];

  // Episode rendering needs synchronous reads; retain only decoded episode
  // payloads in memory. HTTP responses are read directly from SQLite.
  static const memoryLimit = 128;
  final _episodes = <String, String>{};
  int _episodeRevision = 0;
  String? episode(String key) {
    final value = _episodes.remove(key);
    if (value != null) _episodes[key] = value;
    return value;
  }

  void _remember(String key, String value) {
    _episodes.remove(key);
    _episodes[key] = value;
    while (_episodes.length > memoryLimit) {
      _episodes.remove(_episodes.keys.first);
    }
  }

  int get memorySize => _episodes.length;

  Future<String?> episodeOnDisk(String key) async {
    final cached = episode(key);
    if (cached != null) return cached;
    final revision = _episodeRevision;
    final raw = await read(key);
    if (revision != _episodeRevision) return null;
    if (raw != null) _remember(key, raw);
    return raw;
  }

  static String? namespace(String key) {
    for (final prefix in prefixes) {
      if (key.startsWith(prefix)) return prefix;
    }
    return null;
  }

  static int stamp(String payload) {
    final row = jsonDecode(payload) as Map;
    return (row['at'] ?? row['time']) as int;
  }

  static Future<CacheStore> open(
    SharedPreferences prefs, {
    DatabaseFactory? factory,
    String? path,
  }) async {
    final backend = factory ?? databaseFactory;
    final db = await backend.openDatabase(
      path ?? '${await backend.getDatabasesPath()}/miauboxd-cache.db',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE cache (key TEXT PRIMARY KEY, namespace TEXT NOT NULL, stamp INTEGER NOT NULL, payload TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE INDEX cache_namespace_stamp ON cache(namespace, stamp)',
          );
        },
      ),
    );
    final store = CacheStore._(db);
    try {
      final migrated = <String>[];
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final key in prefs.getKeys()) {
          final ns = namespace(key);
          if (ns == null) continue;
          final raw = prefs.getString(key);
          if (raw == null) continue;
          try {
            batch.insert('cache', {
              'key': key,
              'namespace': ns,
              'stamp': stamp(raw),
              'payload': raw,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
            migrated.add(key);
          } catch (_) {
            // Invalid disposable cache is ignored; personal data is untouched.
          }
        }
        await batch.commit(noResult: true);
      });
      final rows = await db.query(
        'cache',
        where: 'namespace = ?',
        whereArgs: ['episode_cache_v1:'],
        orderBy: 'stamp DESC, key DESC',
        limit: memoryLimit,
      );
      for (final row in rows.reversed) {
        store._remember(row['key'] as String, row['payload'] as String);
      }
      for (final key in migrated) {
        await prefs.remove(key);
      }
      return store;
    } catch (_) {
      await db.close();
      rethrow;
    }
  }

  Future<String?> read(String key) async {
    final rows = await db.query(
      'cache',
      columns: ['payload'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['payload'] as String;
  }

  Future<void> write(String key, String payload, {required int limit}) async {
    final ns = namespace(key);
    if (ns == null) return;
    if (limit < 0) throw ArgumentError.value(limit, 'limit');
    final revision = _episodeRevision;
    await db.transaction((txn) async {
      if (ns != 'api_cache_v1:' && revision != _episodeRevision) return;
      await txn.insert('cache', {
        'key': key,
        'namespace': ns,
        'stamp': stamp(payload),
        'payload': payload,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      const overflow =
          'SELECT key FROM cache WHERE namespace = ? ORDER BY stamp DESC, key DESC LIMIT -1 OFFSET ?';
      final evicted = ns == 'episode_cache_v1:'
          ? await txn.rawQuery(overflow, [ns, limit])
          : const <Map<String, Object?>>[];
      await txn.rawDelete('DELETE FROM cache WHERE key IN ($overflow)', [
        ns,
        limit,
      ]);
      if (ns == 'episode_cache_v1:') {
        final removed = evicted.map((r) => r['key'] as String).toSet();
        for (final id in removed) {
          _episodes.remove(id);
        }
        if (revision == _episodeRevision && !removed.contains(key)) {
          _remember(key, payload);
        }
      }
    });
  }

  /// Preserve stale offline fallback for a generous retention window.
  Future<void> prune({DateTime? now}) async {
    final cutoff = (now ?? DateTime.now())
        .subtract(const Duration(days: 90))
        .millisecondsSinceEpoch;
    await db.transaction((txn) async {
      final expired = await txn.query(
        'cache',
        columns: ['key'],
        where: 'namespace = ? AND stamp < ?',
        whereArgs: ['episode_cache_v1:', cutoff],
      );
      await txn.delete('cache', where: 'stamp < ?', whereArgs: [cutoff]);
      for (final row in expired) {
        _episodes.remove(row['key'] as String);
      }
    });
  }

  Future<void> clearEpisodes() async {
    _episodeRevision++;
    _episodes.clear();
    await db.delete(
      'cache',
      where: 'namespace IN (?, ?)',
      whereArgs: ['episode_cache_v1:', 'api_episode_v1:'],
    );
    _episodes.clear();
  }

  Future<void> close() => db.close();
}

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// Separate from personal library. Only these disposable namespaces migrate.
class CacheStore {
  CacheStore._(this.db);
  final Database db;
  static CacheStore? active;
  static const prefixes = [
    'api_cache_v1:',
    'api_episode_v1:',
    'episode_cache_v1:',
  ];

  // Episode rendering needs synchronous reads; retain only decoded episode
  // payloads in memory. HTTP responses are read directly from SQLite.
  final _episodes = <String, String>{};
  String? episode(String key) => _episodes[key];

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
      );
      for (final row in rows) {
        store._episodes[row['key'] as String] = row['payload'] as String;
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
    await db.transaction((txn) async {
      await txn.insert('cache', {
        'key': key,
        'namespace': ns,
        'stamp': stamp(payload),
        'payload': payload,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.rawDelete(
        'DELETE FROM cache WHERE namespace = ? AND key IN (SELECT key FROM cache WHERE namespace = ? ORDER BY stamp DESC, key DESC LIMIT -1 OFFSET ?)',
        [ns, ns, limit],
      );
      if (ns == 'episode_cache_v1:') {
        final rows = await txn.query(
          'cache',
          columns: ['key'],
          where: 'namespace = ?',
          whereArgs: [ns],
        );
        final retained = rows.map((r) => r['key'] as String).toSet();
        _episodes.removeWhere((k, _) => !retained.contains(k));
        if (retained.contains(key)) _episodes[key] = payload;
      }
    });
  }

  Future<void> clearEpisodes() async {
    await db.delete(
      'cache',
      where: 'namespace IN (?, ?)',
      whereArgs: ['episode_cache_v1:', 'api_episode_v1:'],
    );
    _episodes.clear();
  }

  Future<void> close() => db.close();
}

import 'dart:async';
import 'dart:convert';

import 'package:miau_core/miau_core.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// Separate from personal library. Only these disposable namespaces migrate.
class CacheStore {
  CacheStore._(this.db, this.maxHttpBytes);
  final Database db;

  /// Teto das respostas HTTP guardadas (fichas, buscas e episódios).
  ///
  /// 12 MB comportam cerca de 600 fichas de 20 KB. No Web o SQLite mantém o
  /// arquivo inteiro na memória da aba; no Android o arquivo conta para os
  /// 25 MB do backup automático do sistema, que também leva a biblioteca.
  static const defaultMaxHttpBytes = 12 * 1024 * 1024;
  final int maxHttpBytes;

  /// A leitura só regrava o último uso depois deste intervalo.
  static const touchInterval = Duration(hours: 1);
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
    int maxHttpBytes = defaultMaxHttpBytes,
  }) async {
    final backend = factory ?? databaseFactory;
    final db = await backend.openDatabase(
      path ?? '${await backend.getDatabasesPath()}/miauboxd-cache.db',
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (db, _) => _createSchema(db),
        onUpgrade: (db, _, _) async {
          try {
            await _addUsage(db);
          } catch (_) {
            // Dados descartáveis: recomeçar é melhor que ficar sem cache.
            await db.execute('DROP TABLE IF EXISTS cache_use');
            await db.execute('DROP TABLE IF EXISTS cache');
            await _createSchema(db);
          }
        },
        onDowngrade: onDatabaseDowngradeDelete,
      ),
    );
    final store = CacheStore._(db, maxHttpBytes);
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

  static Future<void> _createSchema(Database db) async {
    await db.execute(
      'CREATE TABLE cache (key TEXT PRIMARY KEY, namespace TEXT NOT NULL, stamp INTEGER NOT NULL, payload TEXT NOT NULL)',
    );
    await db.execute(
      'CREATE INDEX cache_namespace_stamp ON cache(namespace, stamp)',
    );
    await _addUsage(db);
  }

  // Tamanho e último uso ficam fora de `cache` para que registrar uma leitura
  // não regrave a resposta inteira. Os gatilhos mantêm as duas em dia, mesmo
  // se uma versão antiga do app (que devolve a versão do banco para 1) gravar.
  // Por isso cada passo precisa poder ser repetido.
  static Future<void> _addUsage(Database db) async {
    const size = 'length(CAST(payload AS BLOB)) + length(CAST(key AS BLOB))';
    await db.execute(
      'CREATE TABLE IF NOT EXISTS cache_use (key TEXT PRIMARY KEY, namespace TEXT NOT NULL, size INTEGER NOT NULL, used INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS cache_use_size ON cache_use(namespace, size)',
    );
    await db.execute(
      'CREATE TRIGGER IF NOT EXISTS cache_use_insert AFTER INSERT ON cache BEGIN '
      'INSERT OR REPLACE INTO cache_use (key, namespace, size, used) '
      'SELECT key, namespace, $size, stamp FROM cache WHERE key = NEW.key; END',
    );
    await db.execute(
      'CREATE TRIGGER IF NOT EXISTS cache_use_delete AFTER DELETE ON cache BEGIN '
      'DELETE FROM cache_use WHERE key = OLD.key; END',
    );
    await db.execute(
      'INSERT OR IGNORE INTO cache_use (key, namespace, size, used) '
      'SELECT key, namespace, $size, stamp FROM cache',
    );
  }

  Future<String?> read(String key, {DateTime? now}) async {
    final rows = await db.rawQuery(
      'SELECT payload, (SELECT used FROM cache_use WHERE key = cache.key) AS used '
      'FROM cache WHERE key = ? LIMIT 1',
      [key],
    );
    if (rows.isEmpty) return null;
    final used = rows.first['used'] as int?;
    final time = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (used != null &&
        !key.startsWith('episode_cache_v1:') &&
        time - used >= touchInterval.inMilliseconds) {
      // Só ordena o descarte: não atrasa nem invalida a leitura.
      unawaited(
        db
            .update(
              'cache_use',
              {'used': time},
              where: 'key = ?',
              whereArgs: [key],
            )
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
    return rows.first['payload'] as String;
  }

  Future<void> _fit(Transaction txn, {Set<String> protect = const {}}) async {
    const scope = 'namespace IN (?, ?)';
    const http = ['api_cache_v1:', 'api_episode_v1:'];
    final total = await txn.rawQuery(
      'SELECT SUM(size) AS total FROM cache_use WHERE $scope',
      http,
    );
    if ((total.first['total'] as int? ?? 0) <= maxHttpBytes) return;
    final rows = await txn.query('cache_use', where: scope, whereArgs: http);
    final batch = txn.batch();
    for (final key in selectEvictions(
      rows.map(
        (row) => CacheItem(
          key: row['key'] as String,
          bytes: row['size'] as int,
          lastUsed: row['used'] as int,
        ),
      ),
      maxBytes: maxHttpBytes,
      targetBytes: maxHttpBytes * 9 ~/ 10,
      protect: protect,
    )) {
      batch.delete('cache', where: 'key = ?', whereArgs: [key]);
    }
    await batch.commit(noResult: true);
  }

  /// [limit] conta registros do mesmo tipo. Respostas HTTP também respeitam
  /// [maxHttpBytes], com descarte das usadas há mais tempo.
  Future<void> write(String key, String payload, {int? limit}) async {
    final ns = namespace(key);
    if (ns == null) return;
    if (limit != null && limit < 0) throw ArgumentError.value(limit, 'limit');
    final revision = _episodeRevision;
    await db.transaction((txn) async {
      if (ns != 'api_cache_v1:' && revision != _episodeRevision) return;
      await txn.insert('cache', {
        'key': key,
        'namespace': ns,
        'stamp': stamp(payload),
        'payload': payload,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      if (ns != 'episode_cache_v1:') await _fit(txn, protect: {key});
      if (limit == null) {
        if (ns == 'episode_cache_v1:' && revision == _episodeRevision) {
          _remember(key, payload);
        }
        return;
      }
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
      await _fit(txn);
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

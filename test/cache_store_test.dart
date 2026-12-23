import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/cache_rules.dart';
import 'package:miauboxd/cache_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('migrates only disposable cache and preserves library', () async {
    SharedPreferences.setMockInitialValues({
      'library_v1': 'personal',
      'api_cache_v1:a': '{"time":1,"body":"{}"}',
      'api_episode_v1:b': '{"time":2,"body":"{}"}',
      'episode_cache_v1:c': '{"at":3,"synopsis":"Plot"}',
    });
    final prefs = await SharedPreferences.getInstance();
    final store = await CacheStore.open(
      prefs,
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    expect(prefs.getString('library_v1'), 'personal');
    expect(prefs.containsKey('api_cache_v1:a'), isFalse);
    expect(await store.read('api_cache_v1:a'), '{"time":1,"body":"{}"}');
    expect(store.episode('episode_cache_v1:c'), '{"at":3,"synopsis":"Plot"}');
    await store.clearEpisodes();
    expect(await store.read('api_episode_v1:b'), isNull);
    expect(store.episode('episode_cache_v1:c'), isNull);
    expect(await store.read('api_cache_v1:a'), isNotNull);
    expect(prefs.getString('library_v1'), 'personal');
  });

  test('bulk eviction keeps newest records and respects namespace', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = await CacheStore.open(
      prefs,
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    for (var i = 0; i < 8; i++) {
      await store.write(
        'api_cache_v1:$i',
        '{"time":$i,"body":"{}"}',
        limit: 10,
      );
    }
    await store.write(
      'api_episode_v1:other',
      '{"time":1,"body":"{}"}',
      limit: 10,
    );
    await store.write('api_cache_v1:new', '{"time":9,"body":"{}"}', limit: 2);
    for (var i = 0; i < 7; i++) {
      expect(await store.read('api_cache_v1:$i'), isNull);
    }
    expect(await store.read('api_cache_v1:7'), isNotNull);
    expect(await store.read('api_cache_v1:new'), isNotNull);
    expect(await store.read('api_episode_v1:other'), isNotNull);
  });

  test('evicts oldest entries independently per namespace', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = await CacheStore.open(
      prefs,
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    await store.write('api_cache_v1:a', '{"time":1,"body":"{}"}', limit: 1);
    await store.write('api_cache_v1:b', '{"time":2,"body":"{}"}', limit: 1);
    expect(await store.read('api_cache_v1:a'), isNull);
    expect(await store.read('api_cache_v1:b'), isNotNull);
  });
  test(
    'episode LRU stays bounded and reloads evicted memory entries from disk',
    () async {
      SharedPreferences.setMockInitialValues({
        for (var i = 0; i <= CacheStore.memoryLimit; i++)
          'episode_cache_v1:$i': '{"at":$i,"synopsis":"Plot"}',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = await CacheStore.open(
        prefs,
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      expect(store.memorySize, CacheStore.memoryLimit);
      expect(store.episode('episode_cache_v1:0'), isNull);
      expect(await store.episodeOnDisk('episode_cache_v1:0'), isNotNull);
      expect(store.memorySize, CacheStore.memoryLimit);
      expect(store.episode('episode_cache_v1:0'), isNotNull);
    },
  );
  test(
    'prune removes old disposable records and preserves recent offline cache',
    () async {
      SharedPreferences.setMockInitialValues({'library_v1': 'personal'});
      final prefs = await SharedPreferences.getInstance();
      final store = await CacheStore.open(
        prefs,
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      final now = DateTime.utc(2026, 12, 13);
      final old = now.subtract(const Duration(days: 91)).millisecondsSinceEpoch;
      final recent = now
          .subtract(const Duration(days: 31))
          .millisecondsSinceEpoch;
      await store.write(
        'episode_cache_v1:old',
        '{"at":$old,"synopsis":"old"}',
        limit: 5000,
      );
      await store.write(
        'episode_cache_v1:recent',
        '{"at":$recent,"synopsis":"recent"}',
        limit: 5000,
      );
      await store.prune(now: now);
      expect(await store.read('episode_cache_v1:old'), isNull);
      expect(store.episode('episode_cache_v1:old'), isNull);
      expect(await store.read('episode_cache_v1:recent'), isNotNull);
      expect(prefs.getString('library_v1'), 'personal');
    },
  );

  Future<CacheStore> memoryStore({
    int maxHttpBytes = CacheStore.defaultMaxHttpBytes,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await CacheStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      maxHttpBytes: maxHttpBytes,
    );
    addTearDown(store.close);
    return store;
  }

  String payload(int time, [int bytes = 1000]) =>
      '{"time":$time,"body":"${'x' * bytes}"}';

  Future<int> lastUse(CacheStore store, String key) async =>
      (await store.db.query(
            'cache_use',
            where: 'key = ?',
            whereArgs: [key],
          )).single['used']
          as int;

  test('two hundred works are fetched once and then come from disk', () async {
    final store = await memoryStore();
    CacheStore.active = store;
    addTearDown(() => CacheStore.active = null);
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        return http.Response('{"n":$calls,"p":"${'x' * 20000}"}', 200);
      }),
      await SharedPreferences.getInstance(),
      allowSharedFallback: false,
    );
    Future<int> pass() async {
      final before = calls;
      for (var i = 0; i < 200; i++) {
        // Um host por obra evita a espera proposital da fila.
        await client.get(Uri.parse('https://obra-$i.example/3/movie/$i'));
      }
      return calls - before;
    }

    expect(await pass(), 200);
    expect(await pass(), 0);
  });

  test('size limit evicts the least recently used response', () async {
    final store = await memoryStore(maxHttpBytes: 3600);
    final start = DateTime.utc(2042).millisecondsSinceEpoch;
    for (var i = 0; i < 3; i++) {
      await store.write('api_cache_v1:$i', payload(start + i));
    }
    // O mais antigo volta a ser usado e passa a ser o último da fila.
    await store.read(
      'api_cache_v1:0',
      now: DateTime.fromMillisecondsSinceEpoch(start)
          .add(const Duration(hours: 2)),
    );
    await store.write('api_episode_v1:new', payload(start + 9));
    expect(await store.read('api_cache_v1:1'), isNull);
    expect(await store.read('api_cache_v1:0'), isNotNull);
    expect(await store.read('api_episode_v1:new'), isNotNull);
    final rows = await store.db.rawQuery(
      'SELECT (SELECT COUNT(*) FROM cache) AS a, (SELECT COUNT(*) FROM cache_use) AS b',
    );
    expect(rows.single['a'], rows.single['b']);
  });

  test('reading does not write the last use every time', () async {
    final store = await memoryStore();
    final start = DateTime.utc(2042);
    const key = 'api_cache_v1:a';
    await store.write(key, payload(start.millisecondsSinceEpoch));
    for (final minutes in [1, 30, 59]) {
      await store.read(key, now: start.add(Duration(minutes: minutes)));
      expect(await lastUse(store, key), start.millisecondsSinceEpoch);
    }
    final later = start.add(const Duration(minutes: 61));
    await store.read(key, now: later);
    expect(await lastUse(store, key), later.millisecondsSinceEpoch);
  });

  group('database from an earlier version', () {
    late Directory folder;
    late String path;
    setUp(() async {
      folder = await Directory.systemTemp.createTemp('miau-cache-test');
      path = '${folder.path}/cache.db';
      SharedPreferences.setMockInitialValues({'library_v1': 'personal'});
    });
    tearDown(() => folder.delete(recursive: true));

    Future<Database> openV1({bool broken = false}) =>
        databaseFactoryFfi.openDatabase(
          path,
          options: OpenDatabaseOptions(
            version: 1,
            singleInstance: false,
            onCreate: (db, _) async {
              await db.execute(
                broken ? 'CREATE TABLE cache (key TEXT PRIMARY KEY)' : 'CREATE TABLE cache (key TEXT PRIMARY KEY, namespace TEXT NOT NULL, stamp INTEGER NOT NULL, payload TEXT NOT NULL)',
              );
            },
          ),
        );
    Future<void> insertV1(Database db, String key, int time) =>
        db.insert('cache', {
          'key': key,
          'namespace': CacheStore.namespace(key),
          'stamp': time,
          'payload': payload(time),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
    Future<CacheStore> openCurrent({
      int maxHttpBytes = CacheStore.defaultMaxHttpBytes,
    }) async => CacheStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: path,
      maxHttpBytes: maxHttpBytes,
    );

    test('keeps its data and starts respecting the size limit', () async {
      final old = await openV1();
      for (var i = 0; i < 6; i++) {
        await insertV1(old, 'api_cache_v1:$i', i);
      }
      await old.close();
      final store = await openCurrent(maxHttpBytes: 3600);
      addTearDown(store.close);
      expect(
        await store.read('api_cache_v1:0', now: DateTime.utc(1970)),
        isNotNull,
      );
      await store.write('api_cache_v1:new', payload(9));
      expect(await store.read('api_cache_v1:0'), isNull);
      expect(await store.read('api_cache_v1:5'), isNotNull);
      expect(await store.read('api_cache_v1:new'), isNotNull);
    });

    test('can go back to the old app and forward again', () async {
      await (await openCurrent()).close();
      final old = await openV1();
      await insertV1(old, 'api_cache_v1:old-app', 7);
      await old.close();
      final store = await openCurrent();
      addTearDown(store.close);
      expect(await store.read('api_cache_v1:old-app'), isNotNull);
      expect(await store.db.query('cache_use'), hasLength(1));
    });

    test(
      'is recreated instead of failing when it cannot be upgraded',
      () async {
        await (await openV1(broken: true)).close();
        final store = await openCurrent();
        addTearDown(store.close);
        await store.write('api_cache_v1:a', payload(1));
        expect(await store.read('api_cache_v1:a'), isNotNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('library_v1'), 'personal');
      },
    );
  });

  test('eviction rule frees space down to the target, never protected', () {
    CacheUse item(String key, int bytes, int used) =>
        (key: key, bytes: bytes, lastUsed: used);
    final items = [item('c', 40, 3), item('a', 40, 1), item('b', 40, 2)];
    expect(
      selectCacheEvictions(items, maxBytes: 120, targetBytes: 60),
      isEmpty,
    );
    expect(selectCacheEvictions(items, maxBytes: 100, targetBytes: 60), [
      'a',
      'b',
    ]);
    expect(
      selectCacheEvictions(
        items,
        maxBytes: 100,
        targetBytes: 90,
        protect: {'a'},
      ),
      ['b'],
    );
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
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
    await store.write(
      'api_cache_v1:new',
      '{"time":9,"body":"{}"}',
      limit: 2,
    );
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
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:miauboxd/game_details_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'cache isolates accounts and expires, without storing credentials',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime.utc(2026, 12, 13);
      final cache = GameDetailsCache(prefs, clock: () => now);
      var calls = 0;
      Future<List<Map<String, dynamic>>> fetch() async {
        calls++;
        return [
          {'name': 'Achievement', 'unlocked': true},
        ];
      }

      await cache.load('steam', 'account-a', '42', fetch);
      await cache.load('steam', 'account-a', '42', fetch);
      expect(calls, 1);
      await cache.load('steam', 'account-b', '42', fetch);
      expect(calls, 2);
      now = now.add(const Duration(hours: 7));
      await cache.load('steam', 'account-a', '42', fetch);
      expect(calls, 3);
      await cache.load('steam', 'account-a', '42', fetch, force: true);
      expect(calls, 4);
      expect(prefs.getKeys().any((key) => key.contains('account-a')), isFalse);
      await GameDetailsCache.clear(prefs, 'steam');
      expect(prefs.getKeys(), isEmpty);
    },
  );

  test('failed refresh retains account-specific cached achievements', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final cache = GameDetailsCache(prefs);
    final rows = <Map<String, dynamic>>[
      {'name': 'Achievement', 'unlocked': true},
    ];
    await cache.load('steam', 'account', '42', () async => rows);
    expect(
      await cache.load('steam', 'account', '42', () async => null, force: true),
      isNull,
    );
    final expired = GameDetailsCache(
      prefs,
      clock: () => DateTime.now().add(const Duration(hours: 7)),
    );
    expect(
      await expired.load('steam', 'account', '42', () async => null),
      rows,
    );
    expect(
      await cache.load('steam', 'other', '42', () async => null, force: true),
      isNull,
    );
  });

  test(
    'concurrent requests share one fetch and disconnect invalidates it',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final cache = GameDetailsCache(prefs);
      final gate = Completer<List<Map<String, dynamic>>>();
      var calls = 0;
      Future<List<Map<String, dynamic>>> fetch() {
        calls++;
        return gate.future;
      }

      final a = cache.load('psn', 'token', 'game', fetch);
      final b = cache.load('psn', 'token', 'game', fetch);
      expect(calls, 1);
      await GameDetailsCache.clear(prefs, 'psn');
      gate.complete([
        {'name': 'Trophy'},
      ]);
      expect(await a, isNull);
      expect(await b, isNull);
      expect(prefs.getKeys(), isEmpty);
    },
  );
}

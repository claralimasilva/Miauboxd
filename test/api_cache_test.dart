import 'dart:async' show TimeoutException;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/shared_catalog.dart';

void main() {
  group('BAU search still being computed', () {
    http.Response pending({
      String retry = '2',
      String error = 'SearchPending',
    }) => http.Response(
      '{"error":"$error"}',
      503,
      headers: {'retry-after': retry},
    );
    Future<(ApiCacheClient, List<http.BaseRequest>, List<Duration>)> client(
      http.Response Function(int call) answer, {
      bool Function()? cancelled,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final sent = <http.BaseRequest>[];
      final waits = <Duration>[];
      final result = ApiCacheClient(
        MockClient((request) async {
          sent.add(request);
          return answer(sent.length);
        }),
        await SharedPreferences.getInstance(),
        allowSharedFallback: false,
        isCancelled: cancelled,
        wait: (duration) async => waits.add(duration),
      );
      addTearDown(result.close);
      return (result, sent, waits);
    }

    Uri search(int n) =>
        Uri.https('meta.kafka.com.br', '/v1/works/editions', {'q': 'livro $n'});

    test('waits as told, repeats the same request and answers', () async {
      final (cache, sent, waits) = await client(
        (call) => switch (call) {
          1 => pending(),
          2 => pending(retry: '5', error: 'SearchBusy'),
          _ => http.Response('{"results":[]}', 200),
        },
      );
      final response = await cache.get(
        search(1),
        headers: {'Accept': 'application/json'},
      );
      expect(response.body, '{"results":[]}');
      expect(waits, const [Duration(seconds: 2), Duration(seconds: 5)]);
      expect({for (final request in sent) request.url}, {search(1)});
      expect(sent.last.headers['Accept'], 'application/json');
    });

    test('gives up after three attempts without pausing the source', () async {
      var ready = false;
      final (cache, sent, _) = await client(
        (_) => ready ? http.Response('{"results":[]}', 200) : pending(),
      );
      for (var n = 10; n < 14; n++) {
        expect((await cache.get(search(n))).statusCode, 503);
      }
      expect(sent, hasLength(12));
      ready = true;
      expect((await cache.get(search(14))).statusCode, 200);
    });

    test('does not hold the screen for a long wait', () async {
      final (cache, sent, waits) = await client((_) => pending(retry: '60'));
      expect((await cache.get(search(20))).statusCode, 503);
      expect(sent, hasLength(1));
      expect(waits, isEmpty);
    });

    test('stops when the search is cancelled during the wait', () async {
      var cancelled = false;
      final (cache, sent, _) = await client((_) {
        cancelled = true;
        return pending();
      }, cancelled: () => cancelled);
      await expectLater(
        cache.get(search(30)),
        throwsA(isA<http.ClientException>()),
      );
      expect(sent, hasLength(1));
    });

    // Last: it pauses the source for this whole test process.
    test('a real outage still pauses the source', () async {
      final (cache, sent, waits) = await client(
        (_) => http.Response('{"error":"DatabaseUnavailable"}', 503),
      );
      for (var n = 40; n < 44; n++) {
        await cache.get(search(n));
      }
      expect(sent, hasLength(3));
      expect(waits, isEmpty);
    });
  });

  test('manual reload revalidates cache but preserves the budget', () async {
    SharedPreferences.setMockInitialValues({
      'api_budget_limit:api.themoviedb.org': 2,
    });
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final uri = Uri.https('api.themoviedb.org', '/3/movie/987654321', {
      'api_key': 'personal',
    });
    final transport = MockClient((_) async {
      calls++;
      return http.Response('{"count":$calls}', 200);
    });
    final initial = ApiCacheClient(transport, prefs, closeInner: false);
    final reload = ApiCacheClient(
      transport,
      prefs,
      closeInner: false,
      revalidateFreshCache: true,
      allowSharedFallback: false,
    );
    addTearDown(initial.close);
    addTearDown(reload.close);
    addTearDown(transport.close);
    expect((await initial.get(uri)).body, '{"count":1}');
    expect((await initial.get(uri)).body, '{"count":1}');
    expect((await reload.get(uri)).body, '{"count":2}');
    expect((await reload.get(uri)).body, '{"count":2}');
    expect(calls, 2);
    expect(prefs.getInt('api_budget_v1:api.themoviedb.org'), 2);
  });

  test(
    'personal quota exhaustion falls back once and caches public metadata',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var personal = 0;
      var shared = 0;
      final client = ApiCacheClient(
        MockClient((request) async {
          personal++;
          expect(request.url.queryParameters['api_key'], 'my-personal-key');
          return http.Response('', 429, headers: {'retry-after': '600'});
        }),
        prefs,
        allowSharedFallback: true,
        sharedTransport: (request) async {
          shared++;
          expect(request['params'], {'language': 'pt-BR'});
          expect(request.toString(), isNot(contains('my-personal-key')));
          return http.Response(
            '{"title":"Duna"}',
            200,
            headers: {
              'cache-control': 'no-store',
              'x-miau-public-catalog': '1',
            },
          );
        },
      );
      addTearDown(client.close);
      final uri = Uri.https('api.themoviedb.org', '/3/movie/1170608', {
        'api_key': 'my-personal-key',
        'language': 'pt-BR',
      });
      expect((await client.get(uri)).body, '{"title":"Duna"}');
      expect((await client.get(uri)).body, '{"title":"Duna"}');
      expect(personal, 1);
      expect(shared, 1);
    },
  );

  test(
    'valid personal response and invalid credentials never spend shared quota',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var calls = 0;
      final client = ApiCacheClient(
        MockClient((_) async {
          calls++;
          return calls == 1
              ? http.Response('{"title":"Film"}', 200)
              : http.Response('', 401);
        }),
        prefs,
        allowSharedFallback: true,
        sharedTransport: (_) async =>
            throw StateError('Unexpected shared fallback'),
      );
      addTearDown(client.close);
      expect(
        (await client.get(
          Uri.https('api.themoviedb.org', '/3/movie/1', {
            'api_key': 'personal',
          }),
        )).statusCode,
        200,
      );
      expect(
        (await client.get(
          Uri.https('api.themoviedb.org', '/3/movie/2', {
            'api_key': 'personal',
          }),
        )).statusCode,
        401,
      );
      expect(calls, 2);
    },
  );

  test(
    'shared public metadata uses local cache without contacting provider',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var calls = 0;
      final client = ApiCacheClient(
        MockClient(
          (_) async =>
              throw StateError('Provider must not receive the sentinel'),
        ),
        prefs,
        sharedTransport: (request) async {
          calls++;
          expect(request['provider'], 'tmdb');
          expect(request['params'], {'language': 'pt-BR'});
          return http.Response(
            '{"title":"Duna"}',
            200,
            headers: {
              'cache-control': 'no-store',
              'x-miau-public-catalog': '1',
            },
          );
        },
      );
      addTearDown(client.close);
      final uri = Uri.https('api.themoviedb.org', '/3/movie/1170608', {
        'api_key': catalogAccessKey('', enabled: true),
        'language': 'pt-BR',
      });
      expect((await client.get(uri)).body, '{"title":"Duna"}');
      expect((await client.get(uri)).body, '{"title":"Duna"}');
      expect(calls, 1);
    },
  );

  test('duplicate query parameters do not collide in cache keys', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((request) async {
        calls++;
        return http.Response('{"call":$calls}', 200);
      }),
      prefs,
    );
    addTearDown(client.close);
    final first = Uri.parse('https://query-cache.example/?id=1&id=2');
    final second = Uri.parse('https://query-cache.example/?id=2');
    expect((await client.get(first)).body, '{"call":1}');
    expect((await client.get(second)).body, '{"call":2}');
    expect((await client.get(first)).body, '{"call":1}');
    expect(calls, 2);
  });

  test('HTTP private and no-store responses are never persisted', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        return http.Response(
          '{}',
          200,
          headers: {
            'cache-control': calls == 1 ? 'private, max-age=60' : 'no-store',
          },
        );
      }),
      prefs,
    );
    addTearDown(client.close);
    final uri = Uri.https('private-cache.example', '/data');
    await client.get(uri);
    await client.get(uri);
    expect(calls, 2);
    expect(
      prefs.getKeys().where((key) => key.startsWith('api_cache_v1:')),
      isEmpty,
    );
  });

  test(
    'semantic quota error preserves cached data and records cooldown',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime.utc(2044, 1, 1);
      final original = now;
      var calls = 0;
      final client = ApiCacheClient(
        MockClient((_) async {
          calls++;
          return http.Response(
            calls == 1
                ? '{"Title":"Film"}'
                : '{"Response":"False","Error":"Request limit reached!"}',
            200,
          );
        }),
        prefs,
        clock: () => now,
      );
      addTearDown(client.close);
      final uri = Uri.https('semantic-quota.example', '/data');
      await client.get(uri);
      now = now.add(const Duration(days: 8));
      final stale = await client.get(uri);
      expect(stale.body, '{"Title":"Film"}');
      expect(stale.headers['x-miau-stale'], 'true');
      expect(client.oldestStaleData, original.toLocal());
      expect((await client.get(uri)).body, stale.body);
      expect(calls, 2);
    },
  );

  test('Retry-After honors seconds, HTTP dates and malformed headers', () {
    final now = DateTime.utc(2042, 1, 1);
    final expected = now.add(const Duration(hours: 48));
    expect(
      ApiCacheClient.retryAt(now, {'retry-after': '172800'}),
      expected.millisecondsSinceEpoch,
    );
    expect(
      ApiCacheClient.retryAt(now, {
        'retry-after': 'Fri, 03 Jan 2042 00:00:00 GMT',
      }),
      expected.millisecondsSinceEpoch,
    );
    for (final value in ['', 'invalid', '-1', '0']) {
      expect(
        ApiCacheClient.retryAt(now, {'retry-after': value}),
        now.add(const Duration(minutes: 1)).millisecondsSinceEpoch,
      );
    }
  });

  test('rate limit cooldown persists across cache clients', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.utc(2042, 1, 1);
    var calls = 0;
    final inner = MockClient((_) async {
      calls++;
      return http.Response('', 429, headers: {'retry-after': '172800'});
    });
    final first = ApiCacheClient(inner, prefs, clock: () => now);
    final second = ApiCacheClient(
      inner,
      prefs,
      clock: () => now.add(const Duration(hours: 25)),
    );
    final uri = Uri.https('retry-cache.example', '/data');
    expect((await first.get(uri)).statusCode, 429);
    expect((await second.get(uri)).statusCode, 429);
    expect(calls, 1);
    expect(
      prefs.getInt('api_cooldown_v1:retry-cache.example'),
      now.add(const Duration(hours: 48)).millisecondsSinceEpoch,
    );
  });

  test('cache persists across clients and excludes API keys', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final uri = Uri.parse('https://www.omdbapi.com/?APIKEY=secret&i=tt123');
    final inner = MockClient((_) async {
      calls++;
      return http.Response('{"Title":"Example"}', 200);
    });
    final first = ApiCacheClient(inner, prefs);
    await first.get(uri);
    final second = ApiCacheClient(inner, prefs);
    final result = await second.get(uri);
    expect(result.statusCode, 200);
    expect(calls, 1);
    expect(prefs.getKeys().any((key) => key.contains('secret')), isFalse);
  });

  test('expired cache refreshes and provides offline fallback', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2030, 1, 1);
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        if (calls > 1) return http.Response('', 503);
        return http.Response('{"results":[]}', 200);
      }),
      prefs,
      clock: () => now,
    );
    final uri = Uri.parse('https://api.themoviedb.org/3/movie/popular');
    await client.get(uri);
    now = now.add(const Duration(hours: 25));
    final stale = await client.get(uri);
    expect(stale.statusCode, 200);
    expect(stale.headers['x-miau-stale'], 'true');
    expect(client.usedStaleData, isTrue);
    expect(calls, 2);
  });

  test('daily budget blocks network after limit', () async {
    SharedPreferences.setMockInitialValues({
      'api_budget_day_v1:www.omdbapi.com': '2031-01-01',
      'api_budget_v1:www.omdbapi.com': 800,
    });
    final prefs = await SharedPreferences.getInstance();
    final client = ApiCacheClient(
      MockClient((_) async {
        throw StateError('Network should not be used');
      }),
      prefs,
      clock: () => DateTime.utc(2031, 1, 1),
    );
    expect(
      (await client.get(Uri.parse('https://www.omdbapi.com/?i=tt456')))
          .statusCode,
      429,
    );
  });

  test('concurrent identical requests share one response', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        return http.Response('{"data":[]}', 200);
      }),
      prefs,
      clock: () => DateTime.utc(2032, 1, 1),
    );
    final uri = Uri.parse('https://api.jikan.moe/v4/top/anime');
    await Future.wait([client.get(uri), client.get(uri)]);
    expect(calls, 1);
  });
  test('zero configured budget avoids network', () async {
    SharedPreferences.setMockInitialValues({'api_budget_limit:api.rawg.io': 0});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
      prefs,
    );
    expect(
      (await client.get(Uri.https('api.rawg.io', '/api/games'))).statusCode,
      429,
    );
    expect(calls, 0);
  });
  test('exhausted budget bypasses a busy provider queue', () async {
    SharedPreferences.setMockInitialValues({
      'api_budget_limit:queue.example': 1,
    });
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }),
      prefs,
    );
    addTearDown(client.close);
    await client.get(Uri.https('queue.example', '/first'));
    final blocked = await client
        .get(Uri.https('queue.example', '/second'))
        .timeout(const Duration(milliseconds: 500));
    expect(blocked.statusCode, 429);
    expect(blocked.headers['x-miau-local-quota'], '1');
    expect(calls, 1);
  });

  test(
    'local budget and cooldown label stale data without a network request',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime.utc(2044, 1, 1);
      var calls = 0;
      final client = ApiCacheClient(
        MockClient((_) async {
          calls++;
          return http.Response('{"items":[]}', 200);
        }),
        prefs,
        allowSharedFallback: false,
        clock: () => now,
      );
      addTearDown(client.close);
      final budget = Uri.https('cover-budget.example', '/books');
      final cooldown = Uri.https('cover-cooldown.example', '/books');
      expect((await client.get(budget)).statusCode, 200);
      expect((await client.get(cooldown)).statusCode, 200);
      expect(calls, 2);

      now = now.add(const Duration(days: 8));
      await prefs.setInt('api_budget_limit:cover-budget.example', 0);
      await prefs.setInt(
        'api_cooldown_v1:cover-cooldown.example',
        now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      );
      for (final uri in [budget, cooldown]) {
        final stale = await client.get(uri);
        expect(stale.body, '{"items":[]}');
        expect(stale.headers['x-miau-stale'], 'true');
        expect(stale.headers['x-miau-stale-reason'], 'local_quota');
        final uncached = await client.get(uri.replace(path: '/another'));
        expect(uncached.statusCode, 429);
        expect(uncached.headers['x-miau-local-quota'], '1');
      }
      expect(calls, 2);
    },
  );

  test('provider circuit opens after three consecutive failures', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2041, 1, 1);
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        return http.Response('{}', calls <= 3 ? 503 : 200);
      }),
      prefs,
      clock: () => now,
    );
    addTearDown(client.close);
    final uri = Uri.https('breaker.example', '/data');
    for (var i = 0; i < 3; i++) {
      final response = await client.get(uri);
      expect(response.statusCode, 503);
      expect(response.headers['x-miau-circuit-paused'], isNull);
    }
    final paused = await client.get(uri);
    expect(paused.statusCode, 503);
    expect(paused.headers['x-miau-circuit-paused'], '1');
    expect(calls, 3);
    now = now.add(const Duration(minutes: 3));
    expect((await client.get(uri)).statusCode, 200);
    expect(calls, 4);
  });
  test('stale cache reports proven cause for 429, 5xx and timeout without guessing paused circuit', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2043, 1, 1);
    var mode = 'seed';
    final client = ApiCacheClient(
      MockClient((_) async {
        return switch (mode) {
          'seed' => http.Response('{"items":[]}', 200),
          '429' => http.Response('', 429),
          '503' => http.Response('', 503),
          'timeout' => throw TimeoutException('slow'),
          _ => throw http.ClientException('offline'),
        };
      }),
      prefs,
      allowSharedFallback: false,
      clock: () => now,
    );
    addTearDown(client.close);
    final uriA = Uri.https('stale-reason-a.example', '/books');
    final uriB = Uri.https('stale-reason-b.example', '/books');
    final uriC = Uri.https('stale-reason-c.example', '/books');
    final uriD = Uri.https('stale-reason-d.example', '/books');
    for (final uri in [uriA, uriB, uriC, uriD]) {
      expect((await client.get(uri)).statusCode, 200);
    }
    now = now.add(const Duration(days: 8));
    mode = '429';
    final stale429 = await client.get(uriA);
    expect(stale429.headers['x-miau-stale'], 'true');
    expect(stale429.headers['x-miau-stale-reason'], 'rate_limited');
    // The subsequent locally enforced cooldown is not another provider 429.
    expect(
      (await client.get(uriA)).headers['x-miau-stale-reason'],
      'local_quota',
    );

    mode = '503';
    final stale503 = await client.get(uriB);
    expect(stale503.headers['x-miau-stale'], 'true');
    expect(stale503.headers['x-miau-stale-reason'], 'server_error');

    mode = 'timeout';
    final staleTimeout = await client.get(uriC);
    expect(staleTimeout.headers['x-miau-stale'], 'true');
    expect(staleTimeout.headers['x-miau-stale-reason'], 'timeout');

    mode = 'offline';
    final staleOffline = await client.get(uriD);
    expect(staleOffline.headers['x-miau-stale'], 'true');
    expect(staleOffline.headers['x-miau-stale-reason'], isNull);
  });
  test('malformed cache entry is replaced by a valid response', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2040, 1, 1);
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((_) async {
        calls++;
        return http.Response('{"Title":"Example"}', 200);
      }),
      prefs,
      clock: () => now,
    );
    final uri = Uri.parse('https://www.omdbapi.com/?i=tt987654');
    await client.get(uri);
    final key = prefs.getKeys().singleWhere(
      (key) => key.startsWith('api_cache_v1:'),
    );
    await prefs.setString(key, '{"time":"invalid","body":null}');
    now = now.add(const Duration(seconds: 2));
    expect((await client.get(uri)).statusCode, 200);
    expect(calls, 2);
    expect((await client.get(uri)).statusCode, 200);
    expect(calls, 2);
  });
  test('authenticated requests never share public cache data', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = ApiCacheClient(
      MockClient((request) async {
        calls++;
        return http.Response(request.headers['authorization'] ?? 'public', 200);
      }),
      prefs,
    );
    addTearDown(client.close);
    final uri = Uri.https('private.example', '/profile');
    expect(
      (await client.get(uri, headers: {'Authorization': 'Bearer a'})).body,
      'Bearer a',
    );
    expect(
      (await client.get(uri, headers: {'Authorization': 'Bearer b'})).body,
      'Bearer b',
    );
    expect(calls, 2);
    expect(
      prefs.getKeys().where((key) => key.startsWith('api_cache_v1:')),
      isEmpty,
    );
  });
}

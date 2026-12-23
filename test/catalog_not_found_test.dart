import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miau_core/miau_core.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/cache_rules.dart';
import 'package:miauboxd/catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });
  var now = DateTime.utc(2043);
  // Cada teste começa depois de qualquer pausa deixada pelo anterior.
  setUp(() => now = now.add(const Duration(days: 30)));

  ApiCacheClient direct(
    Future<http.Response> Function(http.Request) network, {
    bool revalidate = false,
  }) => ApiCacheClient(
    MockClient(network),
    prefs,
    clock: () => now,
    allowSharedFallback: false,
    revalidateFreshCache: revalidate,
  );

  ApiCacheClient shared(Future<http.Response> Function() server) =>
      ApiCacheClient(
        MockClient((_) async => fail('a chave Miau não vai ao provedor')),
        prefs,
        clock: () => now,
        sharedTransport: (_) => server(),
      );
  Uri miau(String path) => Uri.https('api.themoviedb.org', path, {
    'api_key': 'miau-shared-catalog-v1',
  });

  test(
    'missing works do not pause the provider nor spend quota again',
    () async {
      var calls = 0;
      Future<http.Response> network(http.Request request) async {
        calls++;
        return request.url.path == '/valid'
            ? http.Response('{"ok":1}', 200)
            : http.Response('{"detail":"Not found."}', 404);
      }

      for (var i = 0; i < 4; i++) {
        final reply = await direct(network)
            .get(Uri.https('nf.example', '/x/$i'));
        expect(reply.statusCode, 404);
      }
      final again = await direct(network).get(Uri.https('nf.example', '/x/0'));
      expect(again.statusCode, 404);
      expect(calls, 4);
      expect(prefs.getInt('api_budget_v1:nf.example'), 4);
      final valid = await direct(network)
          .get(Uri.https('nf.example', '/valid'));
      expect(valid.statusCode, 200);
      now = now.add(const Duration(hours: 6));
      await direct(network).get(Uri.https('nf.example', '/x/0'));
      expect(calls, 6);
    },
  );

  test('a manual reload ignores the missing record', () async {
    var exists = false;
    Future<http.Response> network(http.Request _) async => exists
        ? http.Response('{"id":1}', 200)
        : http.Response('{"detail":"Not found."}', 404);
    final uri = Uri.https('reload-nf.example', '/x');
    expect((await direct(network).get(uri)).statusCode, 404);
    exists = true;
    expect((await direct(network).get(uri)).statusCode, 404);
    expect((await direct(network, revalidate: true).get(uri)).statusCode, 200);
    expect((await direct(network).get(uri)).statusCode, 200);
  });

  test('a missing answer never erases the last valid copy', () async {
    var status = 200;
    Future<http.Response> network(http.Request _) async =>
        http.Response(status == 200 ? '{"id":1}' : '{"d":0}', status);
    final uri = Uri.https('keep-nf.example', '/x');
    await direct(network).get(uri);
    now = now.add(const Duration(days: 8));
    status = 404;
    expect((await direct(network).get(uri)).statusCode, 404);
    now = now.add(const Duration(hours: 7));
    status = 503;
    final offline = await direct(network).get(uri);
    expect(offline.body, '{"id":1}');
    expect(offline.headers['x-miau-stale'], 'true');
  });

  test('an HTML 404 page is not recorded as a missing work', () async {
    var calls = 0;
    Future<http.Response> network(http.Request _) async {
      calls++;
      return http.Response('<html>404</html>', 404);
    }

    final uri = Uri.https('html-nf.example', '/x');
    await direct(network).get(uri);
    await direct(network).get(uri);
    expect(calls, 2);
  });

  test('OMDb says missing with status 200 and it is remembered', () async {
    for (final (error, expected) in [
      ('Movie not found!', 1),
      ('Series not found!', 1),
      ('Incorrect IMDb ID.', 2),
      ('Invalid API key!', 2),
    ]) {
      var calls = 0;
      Future<http.Response> network(http.Request _) async {
        calls++;
        return http.Response('{"Response":"False","Error":"$error"}', 200);
      }

      final uri = Uri.https('www.omdbapi.com', '/', {
        'apikey': 'ficticia',
        't': error,
      });
      for (var i = 0; i < 2; i++) {
        final reply = await direct(network).get(uri);
        expect(reply.statusCode, 200);
        expect(reply.body, contains(error));
      }
      expect(calls, expected, reason: error);
    }
  });

  test('new server: missing works keep the Miau catalog available', () async {
    var calls = 0;
    final client = shared(() async {
      calls++;
      return calls <= 3
          ? http.Response('{"error":"not_found"}', 404)
          : http.Response('{"id":1}', 200);
    });
    for (var i = 0; i < 3; i++) {
      await expectLater(
        Catalog(client).get(miau('/3/movie/$i')),
        throwsA(
          isA<CatalogException>().having(
            (error) => error.message,
            'message',
            contains('não encontrado'),
          ),
        ),
      );
    }
    expect((await client.get(miau('/3/movie/0'))).statusCode, 404);
    expect(calls, 3);
    expect((await client.get(miau('/3/movie/9'))).statusCode, 200);
  });

  test('old server: a 502 still counts as an outage and is not kept', () async {
    var calls = 0;
    final client = shared(() async {
      calls++;
      return http.Response('{"error":"provider_unavailable"}', 502);
    });
    for (var i = 0; i < 4; i++) {
      final reply = await client.get(miau('/3/tv/$i'));
      expect(reply.statusCode, i < 3 ? 502 : 503);
    }
    expect(calls, 3);
    now = now.add(const Duration(minutes: 3));
    await client.get(miau('/3/tv/0'));
    expect(calls, 4);
  });

  test('an unpublished function is not a missing work', () async {
    var calls = 0;
    final client = shared(() async {
      calls++;
      return http.Response('{"code":"NOT_FOUND"}', 404);
    });
    await client.get(miau('/3/movie/77'));
    await client.get(miau('/3/movie/77'));
    expect(calls, 2);
  });

  test('a refused request neither pauses the provider nor is kept', () async {
    var calls = 0;
    var status = 401;
    Future<http.Response> network(http.Request _) async {
      calls++;
      return http.Response('{"error":"key"}', status);
    }

    final uri = Uri.https('refused.example', '/x');
    for (var i = 0; i < 4; i++) {
      expect((await direct(network).get(uri)).statusCode, 401);
    }
    status = 200;
    expect((await direct(network).get(uri)).statusCode, 200);
    expect(calls, 5);
  });

  test('limits are never classified as missing', () {
    ResponseOutcome omdb(String error) =>
        catalogOutcome(200, {'Response': 'False', 'Error': error});
    expect(omdb('Request limit reached!'), ResponseOutcome.rateLimited);
    expect(omdb('API key not found!'), ResponseOutcome.rejected);
    expect(omdb('Series or season not found!'), ResponseOutcome.notFound);
    expect(catalogOutcome(429, null), ResponseOutcome.rateLimited);
    expect(catalogOutcome(502, null), ResponseOutcome.providerFailure);
    expect(catalogOutcome(401, null), ResponseOutcome.rejected);
    expect(catalogOutcome(200, []), ResponseOutcome.success);
  });
}

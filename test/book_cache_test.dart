import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/book_credits_panel.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _google(String title, {String id = 'volume1'}) => http.Response(
  jsonEncode({
    'items': [
      {
        'id': id,
        'volumeInfo': {
          'title': title,
          'authors': ['Autora Fictícia'],
          'imageLinks': {'thumbnail': 'https://books.google.com/capa'},
        },
      },
    ],
  }),
  200,
  // Cabeçalho que o Google envia até para consultas anônimas.
  headers: {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'private',
  },
);

http.Response _openLibrary(String title) => http.Response(
  jsonEncode({
    'docs': [
      {
        'key': '/works/OL1W',
        'title': title,
        'author_name': ['Autora Fictícia'],
        'cover_i': 1,
      },
    ],
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  var day = 0;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    day++;
  });

  ApiCacheClient scoped(
    http.Client network, {
    bool cacheOnly = false,
    bool revalidate = false,
    bool background = false,
    bool Function()? isCancelled,
    DateTime? now,
  }) => ApiCacheClient(
    network,
    prefs,
    closeInner: false,
    allowSharedFallback: false,
    cacheOnly: cacheOnly,
    revalidateFreshCache: revalidate,
    background: background,
    isCancelled: isCancelled,
    clock: () => now ?? DateTime.utc(2042, 1, day),
  );

  test('a book search is answered from disk in later sessions', () async {
    final hosts = <String>[];
    final network = MockClient((request) async {
      hosts.add(request.url.host);
      return request.url.host == 'openlibrary.org'
          ? _openLibrary('Duna')
          : http.Response(
              '{"items":[]}',
              200,
              headers: {'cache-control': 'private'},
            );
    });
    final perSession = <int>[];
    for (var session = 0; session < 3; session++) {
      final before = hosts.length;
      final client = scoped(network);
      final found = await Catalog(client).search(MediaKind.book, 'Duna');
      expect(found.single.title, 'Duna');
      client.close();
      perSession.add(hosts.length - before);
    }
    expect(perSession, [2, 0, 0]);
  });

  test('time spent in the provider queue is not a timeout', () async {
    final network = MockClient((_) async => _google('Duna'));
    final client = scoped(network);
    // Ocupa a vez do provedor; a próxima consulta espera cerca de 1 s.
    await client.get(Uri.https('www.googleapis.com', '/books/v1/outro'));
    final books = await BookCatalog(
      client,
      timeout: const Duration(milliseconds: 200),
    ).search('Duna');
    expect(books.single.title, 'Duna');
  });

  test('manual reload reaches the book providers again', () async {
    var calls = 0;
    final network = MockClient((_) async => _google('Duna ${++calls}'));
    expect(
      (await BookCatalog(scoped(network)).search('Duna')).single.title,
      'Duna 1',
    );
    expect(
      (await BookCatalog(scoped(network, revalidate: true)).search('Duna'))
          .single
          .title,
      'Duna 2',
    );
    expect(
      (await BookCatalog(scoped(network)).search('Duna')).single.title,
      'Duna 2',
    );
    expect(calls, 2);
  });

  test('failed providers fall back to stale books and say so', () async {
    var online = true;
    final network = MockClient(
      (_) async => online ? _google('Duna') : http.Response('', 503),
    );
    await BookCatalog(scoped(network)).search('Duna');
    online = false;
    final later = scoped(network, now: DateTime.utc(2042, 2, day));
    expect((await BookCatalog(later).search('Duna')).single.title, 'Duna');
    expect(later.usedStaleData, isTrue);
  });

  test(
    'cache-only lookups stay local and never claim an empty catalog',
    () async {
      var calls = 0;
      final network = MockClient((_) async {
        calls++;
        return _google('Duna');
      });
      await expectLater(
        BookCatalog(scoped(network, cacheOnly: true)).search('Duna'),
        throwsA(isA<http.ClientException>()),
      );
      expect(calls, 0);
      await BookCatalog(scoped(network)).search('Duna');
      final local = await BookCatalog(scoped(network, cacheOnly: true))
          .search('Duna');
      expect(local.single.title, 'Duna');
      expect(calls, 1);
    },
  );

  test('a cancelled screen stops the chain of book providers', () async {
    var cancelled = false;
    final hosts = <String>[];
    final network = MockClient((request) async {
      hosts.add(request.url.host);
      cancelled = true;
      return http.Response('{"items":[]}', 200);
    });
    await expectLater(
      Catalog(scoped(network, isCancelled: () => cancelled))
          .search(MediaKind.book, 'Duna'),
      throwsA(isA<CatalogException>()),
    );
    expect(hosts, ['www.googleapis.com']);
  });

  test('cache-only book miss never starts manga providers', () async {
    final hosts = <String>[];
    final network = MockClient((request) async {
      hosts.add(request.url.host);
      return _google('Duna');
    });
    await expectLater(
      Catalog(scoped(network, cacheOnly: true)).search(MediaKind.book, 'Duna'),
      throwsA(isA<CatalogException>()),
    );
    expect(hosts, isEmpty);
  });

  test('cancellation during manga fallback stops the next providers', () async {
    var cancelled = false;
    final hosts = <String>[];
    final network = MockClient((request) async {
      hosts.add(request.url.host);
      if (request.url.host == 'graphql.anilist.co') cancelled = true;
      return http.Response('{}', 200);
    });
    final client = scoped(network, isCancelled: () => cancelled);
    await expectLater(
      Catalog(client, books: BookCatalog(client)).search(
        MediaKind.book,
        'Chainsaw Man',
      ),
      throwsA(isA<CatalogException>()),
    );
    expect(hosts.first, 'www.googleapis.com');
    expect(hosts.last, 'graphql.anilist.co');
    expect(hosts, isNot(contains('api.tenrai.org')));
    expect(hosts, isNot(contains('kitsu.io')));
  });

  test(
    'closing one screen does not break another using the same book',
    () async {
      final gate = Completer<void>();
      var calls = 0;
      final network = MockClient((_) async {
        calls++;
        await gate.future;
        return _google('Duna');
      });
      final first = scoped(network);
      final abandoned = expectLater(
        BookCatalog(first).search('Duna'),
        throwsA(isA<http.ClientException>()),
      );
      final second = BookCatalog(scoped(network)).search('Duna');
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      first.close();
      gate.complete();
      await abandoned;
      expect((await second).single.title, 'Duna');
      expect(calls, 1);
    },
  );

  test(
    'book discovery is spaced between screens, but not from cache',
    () async {
      final sent = <Duration>[];
      final watch = Stopwatch()..start();
      final network = MockClient((_) async {
        sent.add(watch.elapsed);
        return _openLibrary('Duna');
      });
      for (final chart in [BookDiscovery.popular, BookDiscovery.trending]) {
        await BookCatalog(scoped(network)).discover(chart);
      }
      expect(sent, hasLength(2));
      expect((sent[1] - sent[0]).inMilliseconds, greaterThanOrEqualTo(1080));
      final cached = Stopwatch()..start();
      for (final chart in [BookDiscovery.popular, BookDiscovery.trending]) {
        expect(
          await BookCatalog(scoped(network)).discover(chart),
          hasLength(1),
        );
      }
      expect(cached.elapsedMilliseconds, lessThan(500));
      expect(sent, hasLength(2));
    },
  );

  test('a non-JSON provider is skipped and never stored', () async {
    final network = MockClient(
      (request) async => request.url.host == 'openlibrary.org'
          ? _openLibrary('Duna')
          : http.Response('<html>manutenção</html>', 200),
    );
    expect(
      (await BookCatalog(scoped(network)).search('Duna')).single.title,
      'Duna',
    );
    final stored = prefs.getKeys().where((k) => k.startsWith('api_cache_v1:'));
    expect(stored.where((key) => key.contains('googleapis')), isEmpty);
    expect(stored.where((key) => key.contains('openlibrary')), hasLength(1));
  });

  test('book cache keys never contain a credential', () async {
    final client = scoped(MockClient((_) async => _google('Duna')));
    await client.get(
      Uri.https('www.googleapis.com', '/books/v1/volumes', {
        'q': 'Duna',
        'key': 'chave-ficticia',
      }),
    );
    final key = prefs.getKeys().singleWhere(
      (key) => key.startsWith('api_cache_v1:'),
    );
    expect(key, isNot(contains('chave-ficticia')));
    expect(prefs.getString(key), isNot(contains('chave-ficticia')));
  });

  test('no-store still wins for anonymous book volumes', () async {
    final client = scoped(
      MockClient(
        (_) async => http.Response(
          '{"items":[]}',
          200,
          headers: {'cache-control': 'private, no-store'},
        ),
      ),
    );
    await client.get(
      Uri.https('www.googleapis.com', '/books/v1/volumes', {'q': 'Duna'}),
    );
    expect(
      prefs.getKeys().where((key) => key.startsWith('api_cache_v1:')),
      isEmpty,
    );
  });

  test('author credits are reused in later sessions', () async {
    var calls = 0;
    final network = MockClient((request) async {
      calls++;
      return http.Response(
        request.url.path.startsWith('/works/')
            ? '{"key":"/works/OL123W","authors":[{"author":{"key":"/authors/OL456A"}}]}'
            : '{"key":"/authors/OL456A","name":"Autora Teste","bio":"Bio"}',
        200,
      );
    });
    final entry = MediaEntry(
      id: 'openlibrary:/works/OL123W',
      title: 'Livro fictício',
      kind: MediaKind.book,
    );
    for (var session = 0; session < 2; session++) {
      final credit = await BookAuthorCatalog(scoped(network)).load(entry);
      expect(credit?.name, 'Autora Teste');
    }
    expect(calls, 2);
  });

  testWidgets('author panel reads the stored credit', (tester) async {
    final entry = MediaEntry(
      id: 'openlibrary:/works/OL123W',
      title: 'Livro fictício',
      kind: MediaKind.book,
    );
    final network = MockClient(
      (request) async => http.Response(
        request.url.path.startsWith('/works/')
            ? '{"key":"/works/OL123W","authors":[{"author":{"key":"/authors/OL456A"}}]}'
            : '{"key":"/authors/OL456A","name":"Autora Teste","bio":"Bio"}',
        200,
      ),
    );
    await tester.runAsync(
      () => BookAuthorCatalog(scoped(network, now: DateTime.now())).load(entry),
    );
    final characters = TextEditingController();
    addTearDown(characters.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: BookCreditsPanel(entry: entry, characters: characters),
          ),
        ),
      ),
    );
    // Nos testes de widget toda rede real responde 400: só o cache atende.
    await tester.tap(find.text('Autoria'));
    // As preferências foram abertas fora da zona simulada do teste.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Autora Teste'), findsOneWidget);
  });
}

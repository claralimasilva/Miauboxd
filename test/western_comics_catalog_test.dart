import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/discover_comics.dart';
import 'package:miauboxd/library.dart';

// Match real JSON providers: HTTP Response(String) defaults to Latin-1
// without a JSON content type; BookCatalog reads strict UTF-8 bytes.
http.Response _jsonResponse(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  200,
  headers: const {'content-type': 'application/json; charset=utf-8'},
);

Map<String, Object> volume(
  String id,
  String title,
  String isbn,
  List<String> subjects,
) => {
  'id': id,
  'volumeInfo': {
    'title': title,
    'authors': ['Mark Eacersall', 'Serge Latapy', 'Amélie Causse'],
    'publisher': 'Grand Angle',
    'publishedDate': '2023',
    'pageCount': 136,
    'language': 'fr',
    'industryIdentifiers': [
      {'type': 'ISBN_13', 'identifier': isbn},
    ],
    'categories': subjects,
  },
};

const complete = '9782818998786';
const firstVolume = '9782818979198';

void main() {
  test(
    'HQ by title includes separate verified ISBN editions, not novels',
    () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'www.googleapis.com') {
          return _jsonResponse({
            'items': [
              volume('integrale', 'Kleos', complete, [
                'Comics & Graphic Novels',
              ]),
              volume('first', 'Kleos', firstVolume, ['Bandes dessinées']),
              volume('novel', 'Kleos', '9780140328721', ['Historical Fiction']),
              volume('criticism', 'Kleos', '9780140328714', [
                'Graphic novels -- History and criticism',
              ]),
            ],
          });
        }
        if (request.url.host == 'openlibrary.org') {
          return _jsonResponse({
            'docs': [
              {
                'key': '/works/OL123W',
                'title': 'Kleos',
                'subject': ['Bandes dessinées -- Histoire et critique'],
              },
              {
                'key': '/works/OL124W',
                'title': 'Kleos',
                'subject': ['Manga', 'Literary criticism'],
              },
            ],
          });
        }
        if (request.url.host == 'graphql.anilist.co') {
          return http.Response('{"data":{"Page":{"media":[]}}}', 200);
        }
        return http.Response('{"data":[]}', 200);
      });
      addTearDown(client.close);
      final comics = await Catalog(client).discoverComics('Kleos');
      expect(
        comics.map((entry) => entry.bookIsbn),
        unorderedEquals([complete, firstVolume]),
      );
      expect(
        comics.every(
          (entry) =>
              discoverComicSubtypes(entry).contains(DiscoverComicSubtype.hq),
        ),
        isTrue,
      );
      expect(comics.every((entry) => entry.source == 'Google Books'), isTrue);
      expect(sameCatalogWork(comics[0], comics[1]), isFalse);
      expect(hosts.where((h) => h == 'www.googleapis.com'), hasLength(1));
      expect(hosts.where((h) => h == 'openlibrary.org'), hasLength(1));
    },
  );

  test(
    'exact ISBN lookup accepts OL comic subjects and never searches manga',
    () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'www.googleapis.com') {
          expect(request.url.queryParameters['q'], 'isbn:$complete');
          return _jsonResponse({
            'items': [
              volume('wrong-edition', 'Kleos', firstVolume, ['Graphic novels']),
            ],
          });
        }
        expect(request.url.host, 'openlibrary.org');
        expect(request.url.queryParameters['bibkeys'], 'ISBN:$complete');
        return _jsonResponse({
          'ISBN:$complete': {
            'title': 'Kleos : histoire complète',
            'authors': [
              {'name': 'Mark Eacersall'},
              {'name': 'Serge Latapy'},
            ],
            'publishers': [
              {'name': 'Grand Angle'},
            ],
            'publish_date': '2023',
            'number_of_pages': 136,
            'subjects': [
              {'name': 'Bande dessinée'},
            ],
          },
        });
      });
      addTearDown(client.close);
      final catalog = Catalog(client);
      final result = (await catalog.discoverComics('978-2-8189-9878-6')).single;
      expect(result.id, 'isbn:$complete');
      expect(result.bookIsbn, complete);
      expect(result.total, 136);
      expect(result.bookPublisher, 'Grand Angle');
      expect(result.source, 'Open Library');
      expect(discoverComicSubtypes(result), {DiscoverComicSubtype.hq});
      expect(await catalog.discoverComics(complete, page: 2), isEmpty);
      expect(hosts, unorderedEquals(['www.googleapis.com', 'openlibrary.org']));
    },
  );

  test(
    'manga remains visible when both bibliographic providers fail',
    () async {
      final client = MockClient((request) async {
        if (request.url.host == 'graphql.anilist.co') {
          return _jsonResponse({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 123,
                    'title': {'romaji': 'Kleos'},
                    'format': 'MANGA',
                    'countryOfOrigin': 'JP',
                  },
                ],
              },
            },
          });
        }
        return http.Response('unavailable', 503);
      });
      addTearDown(client.close);
      final result = await Catalog(client).discoverComics('Kleos');
      expect(result.single.id, 'anilist:manga:123');
    },
  );

  test('HQ remains visible when manga and one book provider fail', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'www.googleapis.com') {
        return _jsonResponse({
          'items': [
            volume('integrale', 'Kleos', complete, ['Comics & Graphic Novels']),
          ],
        });
      }
      return http.Response('unavailable', 503);
    });
    addTearDown(client.close);
    expect(
      (await Catalog(client).discoverComics('Kleos')).single.bookIsbn,
      complete,
    );
  });

  test('total provider outage differs from a valid empty result', () async {
    final unavailable = MockClient((_) async => http.Response('offline', 503));
    final empty = MockClient(
      (request) async => http.Response(
        request.url.host == 'www.googleapis.com'
            ? '{"totalItems":0}'
            : request.url.host == 'openlibrary.org'
            ? '{"docs":[]}'
            : request.url.host == 'graphql.anilist.co'
            ? '{"data":{"Page":{"media":[]}}}'
            : '{"data":[]}',
        200,
      ),
    );
    addTearDown(unavailable.close);
    addTearDown(empty.close);
    await expectLater(
      Catalog(unavailable).discoverComics('Kleos'),
      throwsA(isA<CatalogException>()),
    );
    await expectLater(
      Catalog(unavailable).discoverComics(complete),
      throwsA(isA<CatalogException>()),
    );
    expect(await Catalog(empty).discoverComics('Kleos'), isEmpty);
  });

  test('later manga pages never query bibliographic providers', () async {
    final hosts = <String>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      return http.Response(
        request.url.host == 'graphql.anilist.co'
            ? '{"data":{"Page":{"media":[]}}}'
            : '{"data":[]}',
        200,
      );
    });
    addTearDown(client.close);
    expect(await Catalog(client).discoverComics('Kleos', page: 2), isEmpty);
    expect(hosts, isNot(contains('www.googleapis.com')));
    expect(hosts, isNot(contains('openlibrary.org')));
  });

  test('cancelled managed search never starts new provider requests', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var requests = 0;
    final inner = MockClient((_) async {
      requests++;
      return http.Response('{}', 200);
    });
    final client = ApiCacheClient(inner, prefs, isCancelled: () => true);
    addTearDown(client.close);
    await expectLater(
      Catalog(client).discoverComics('Kleos'),
      throwsA(isA<CatalogException>()),
    );
    expect(requests, 0);
  });

  test(
    'cancellation during managed request does not return partial results',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var cancelled = false;
      final inner = MockClient((request) async {
        cancelled = true;
        return _jsonResponse({
          'items': [
            volume('integrale', 'Kleos', complete, ['Comics & Graphic Novels']),
          ],
        });
      });
      final client = ApiCacheClient(
        inner,
        prefs,
        isCancelled: () => cancelled,
        allowSharedFallback: false,
      );
      addTearDown(client.close);
      await expectLater(
        Catalog(client).discoverComics(complete),
        throwsA(isA<CatalogException>()),
      );
    },
  );

  test(
    'Western fallback uses Apple storefronts and keeps editions distinct',
    () async {
      final countries = <String>[];
      Map<String, Object> apple(
        String id,
        List<String> genres, {
        String title = 'Kleos',
      }) => {
        'kind': 'ebook',
        'trackId': id,
        'trackName': title,
        'artistName': 'Serge Latapy & Mark Eacersall',
        'trackViewUrl': 'https://books.apple.com/us/book/kleos/id$id',
        'releaseDate': '2023-05-03T00:00:00Z',
        'genres': genres,
      };
      final client = MockClient((request) async {
        switch (request.url.host) {
          case 'www.googleapis.com':
            return _jsonResponse({'totalItems': 0});
          case 'openlibrary.org':
            return _jsonResponse({'docs': []});
          case 'itunes.apple.com':
            final country = request.url.queryParameters['country']!;
            countries.add(country);
            expect(request.url.path, '/search');
            expect(request.url.queryParameters['term'], 'kleos');
            expect(request.url.queryParameters['entity'], 'ebook');
            return _jsonResponse({
              'results': [
                if (country == 'us' || country == 'fr')
                  apple('6449699735', ['Comics & Graphic Novels', 'Books']),
                if (country == 'fr')
                  apple('6449699736', [
                    'Bandes dessinées et romans graphiques',
                  ]),
                if (country == 'br') ...[
                  apple('6449699737', ['Quadrinhos e Graphic Novels']),
                  apple('6449699738', ['Romance']),
                  apple('6449699739', [
                    'Comics & Graphic Novels',
                    'Literary criticism',
                  ]),
                  apple('6449699740', ['Comics & Graphic Novels', 'Manga']),
                ],
              ],
            });
          case 'graphql.anilist.co':
            return _jsonResponse({
              'data': {
                'Page': {
                  'media': [
                    {
                      'id': 789,
                      'title': {'romaji': 'Unrelated Manga'},
                      'format': 'MANGA',
                      'countryOfOrigin': 'JP',
                    },
                  ],
                },
              },
            });
          default:
            return _jsonResponse({'data': []});
        }
      });
      addTearDown(client.close);
      final results = await Catalog(client).discoverComics('kleos');
      final visible = rankComicSearchResults(
        'kleos',
        results,
        requireRelevance: true,
      );
      expect(countries, unorderedEquals(['br', 'us', 'fr']));
      expect(
        visible.map((entry) => entry.id),
        unorderedEquals([
          'applebooks:6449699735',
          'applebooks:6449699736',
          'applebooks:6449699737',
        ]),
      );
      expect(visible.every((entry) => entry.bookIsbn.isEmpty), isTrue);
      expect(
        visible.every(
          (entry) =>
              discoverComicSubtypes(entry).contains(DiscoverComicSubtype.hq),
        ),
        isTrue,
      );
      expect(sameCatalogWork(visible[0], visible[1]), isFalse);
    },
  );

  test(
    'Apple ISBN fallback requires explicit matching ISBN metadata',
    () async {
      final client = MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          return _jsonResponse({'totalItems': 0});
        }
        if (request.url.host == 'openlibrary.org') return _jsonResponse({});
        expect(request.url.host, 'itunes.apple.com');
        expect(request.url.path, '/lookup');
        expect(request.url.queryParameters['isbn'], complete);
        Map<String, Object> apple(String id, String? isbn) => {
          'kind': 'ebook',
          'trackId': id,
          'trackName': 'Kleos',
          'artistName': 'Serge Latapy',
          'trackViewUrl': 'https://books.apple.com/us/book/kleos/id$id',
          'genres': ['Comics & Graphic Novels'],
          if (isbn != null) 'isbn': isbn,
        };
        return _jsonResponse({
          'results': [
            apple('101', complete),
            apple('102', firstVolume),
            apple('103', null),
          ],
        });
      });
      addTearDown(client.close);
      final results = await Catalog(client).discoverComics(complete);
      expect(results.single.id, 'applebooks:101');
      expect(results.single.bookIsbn, complete);
      expect(
        rankComicSearchResults(complete, results, requireRelevance: true),
        results,
      );
    },
  );
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/discover_comics.dart';
import 'package:miauboxd/library.dart';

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
          return http.Response(
            jsonEncode({
              'items': [
                volume('integrale', 'Kleos', complete, [
                  'Comics & Graphic Novels',
                ]),
                volume('first', 'Kleos', firstVolume, ['Bandes dessinées']),
                volume('novel', 'Kleos', '9780140328721', [
                  'Historical Fiction',
                ]),
                volume('criticism', 'Kleos', '9780140328714', [
                  'Graphic novels -- History and criticism',
                ]),
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'openlibrary.org') {
          return http.Response(
            jsonEncode({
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
            }),
            200,
          );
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
          return http.Response(
            jsonEncode({
              'items': [
                volume('wrong-edition', 'Kleos', firstVolume, [
                  'Graphic novels',
                ]),
              ],
            }),
            200,
          );
        }
        expect(request.url.host, 'openlibrary.org');
        expect(request.url.queryParameters['bibkeys'], 'ISBN:$complete');
        return http.Response(
          jsonEncode({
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
          }),
          200,
        );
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
          return http.Response(
            jsonEncode({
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
            }),
            200,
          );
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
        return http.Response(
          jsonEncode({
            'items': [
              volume('integrale', 'Kleos', complete, [
                'Comics & Graphic Novels',
              ]),
            ],
          }),
          200,
        );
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
        return http.Response(
          jsonEncode({
            'items': [
              volume('integrale', 'Kleos', complete, [
                'Comics & Graphic Novels',
              ]),
            ],
          }),
          200,
        );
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
}

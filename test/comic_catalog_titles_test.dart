import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/discover_comics.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/manga_catalog.dart';

http.Response response(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test(
    'AniList manhua is searchable by simplified Chinese or romanization',
    () async {
      final requests = <Uri>[];
      final catalog = MangaCatalog(
        MockClient((request) async {
          requests.add(request.url);
          expect(request.url.host, 'graphql.anilist.co');
          return response({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 101,
                    'title': {
                      'english': 'Cloud Pavilion',
                      'romaji': 'Yún Gé',
                      'native': '云阁',
                    },
                    'countryOfOrigin': 'CN',
                    'format': 'MANGA',
                  },
                ],
              },
            },
          });
        }),
      );
      final browsed = await catalog.popular();
      final comic = browsed.single;

      expect(discoverComicSubtypes(comic), {DiscoverComicSubtype.manhua});
      for (final query in ['云阁', ' YÚN　GÉ ']) {
        final matches = rankComicSearchResults(query, [], browsed: browsed);
        expect(matches.single.id, 'anilist:manga:101');
        expect(matches.single.title, 'Cloud Pavilion');
      }
      // A lookup in previously browsed results reuses the original page.
      expect(requests, hasLength(1));
    },
  );

  test('MAL manga adds variants only to records with matching IDs', () async {
    final requests = <String>[];
    final catalog = MangaCatalog(
      MockClient((request) async {
        requests.add(request.url.host);
        if (request.url.host == 'graphql.anilist.co') {
          expect(jsonDecode(request.body)['variables']['search'], '星の航海');
          return response({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 7,
                    'idMal': 10,
                    'title': {'english': 'Star Voyage'},
                    'countryOfOrigin': 'JP',
                    'format': 'MANGA',
                  },
                ],
              },
            },
          });
        }
        expect(request.url.host, 'api.tenrai.org');
        expect(request.url.queryParameters['q'], '星の航海');
        return response({
          'data': [
            {'mal_id': 9, 'title': 'Unrelated', 'type': 'Manga'},
            {
              'mal_id': 10,
              'title': 'Hoshi no Koukai',
              'title_japanese': '星の航海',
              'title_synonyms': ['Voyage of Stars'],
              'titles': [
                {'type': 'English', 'title': 'Sailing the Stars'},
              ],
              'type': 'Manga',
            },
            {
              'mal_id': 11,
              'title': 'Star Voyage Reprint',
              'title_japanese': '星の航海',
              'type': 'Manga',
            },
          ],
        });
      }),
    );
    final results = await catalog.search('星の航海');
    final matches = rankComicSearchResults('星の航海', results);

    expect(matches.map((comic) => comic.id), [
      'mal:manga:10',
      'mal:manga:11',
      'mal:manga:9',
    ]);
    expect(matches.first.title, 'Star Voyage');
    expect(matches.first.externalIds, contains('anilist:manga:7'));
    expect(matches[1].externalIds, ['mal:manga:11']);
    expect(sameCatalogWork(matches.first, matches[1]), isFalse);
    final decoded = MediaEntry.fromJson(matches.first.toJson());
    expect(
      decoded.comicCatalogTitles,
      containsAll([
        '星の航海',
        'Hoshi no Koukai',
        'Voyage of Stars',
        'Sailing the Stars',
      ]),
    );
    final legacy = MediaEntry.fromJson(
      decoded.toJson()..remove('comicCatalogTitles'),
    );
    expect(legacy.comicCatalogTitles, isEmpty);
    expect(requests, ['graphql.anilist.co', 'api.tenrai.org']);
  });

  test(
    'Kitsu manhwa matches Korean titles without linking a namesake',
    () async {
      final requests = <String>[];
      final catalog = MangaCatalog(
        MockClient((request) async {
          requests.add(request.url.host);
          if (request.url.host != 'kitsu.io') return http.Response('', 503);
          expect(request.url.queryParameters['filter[text]'], '달빛 정원');
          return response({
            'data': [
              {
                'id': '21',
                'attributes': {
                  'canonicalTitle': 'Moonlight Garden',
                  'titles': {'ko_kr': '달빛 정원', 'en': 'Garden in Moonlight'},
                  'abbreviatedTitles': ['달정'],
                  'subtype': 'manhwa',
                },
              },
              {
                'id': '22',
                'attributes': {
                  'canonicalTitle': 'Moonlight Garden Novel',
                  'titles': {'ko_kr': '달빛 정원'},
                  'subtype': 'novel',
                },
              },
            ],
          });
        }),
      );
      final results = await catalog.search('달빛 정원');
      final comic = results.first;
      final namesake = MediaEntry(
        id: 'mal:manga:21',
        title: 'Other Moonlight Garden',
        kind: MediaKind.book,
        platforms: ['Manhwa'],
        comicCatalogTitles: ['달빛 정원'],
      );

      expect(discoverComicSubtypes(comic), {DiscoverComicSubtype.manhwa});
      expect(results.last.comicCatalogTitles, isEmpty);
      expect(comic.title, 'Moonlight Garden');
      expect(
        rankComicSearchResults('달정', [], browsed: results).single.id,
        comic.id,
      );
      final matches = rankComicSearchResults(
        '달빛 정원',
        [comic],
        browsed: [namesake],
      );
      expect(matches.map((entry) => entry.id), [
        'kitsu:manga:21',
        'mal:manga:21',
      ]);
      expect(requests, ['graphql.anilist.co', 'api.tenrai.org', 'kitsu.io']);
    },
  );
}

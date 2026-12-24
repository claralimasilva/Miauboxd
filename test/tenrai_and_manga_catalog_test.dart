import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/artist_filmography.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_discover_model.dart';
import 'package:miauboxd/mal_catalog_api.dart';
import 'package:miauboxd/manga_catalog.dart';
import 'package:miauboxd/shared_catalog_resolver.dart';
import 'package:miauboxd/social_library.dart';

void main() {
  group('boxd-jikan-descontinuado (Tenrai / MAL migration)', () {
    test('tenraiUri targets api.tenrai.org/v1 without jikan host', () {
      final uri = tenraiUri('/anime/52991/episodes', {'page': '2'});
      expect(uri.host, 'api.tenrai.org');
      expect(uri.path, '/v1/anime/52991/episodes');
      expect(uri.queryParameters['page'], '2');
    });

    test(
      'artist credits, filmography, and shared resolver use Tenrai v1',
      () async {
        final requests = <Uri>[];
        final client = MockClient((request) async {
          requests.add(request.url);
          if (request.url.host == 'graphql.anilist.co') {
            return http.Response('', 503);
          }
          if (request.url.path == '/v1/anime/77/characters') {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'character': {'name': 'Frieren'},
                    'voice_actors': [
                      {
                        'language': 'Japanese',
                        'person': {'mal_id': 9, 'name': 'Atsumi Tanezaki'},
                      },
                    ],
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path == '/v1/people/9/full') {
            return http.Response(
              jsonEncode({
                'data': {
                  'voices': [
                    {
                      'anime': {'mal_id': 77, 'title': 'Frieren'},
                      'character': {'name': 'Frieren'},
                    },
                  ],
                  'anime': const [],
                },
              }),
              200,
            );
          }
          if (request.url.path == '/v1/anime/77') {
            return http.Response(
              jsonEncode({
                'data': {
                  'mal_id': 77,
                  'title': 'Frieren',
                  'synopsis': 'Jornada.',
                  'episodes': 28,
                  'images': {
                    'jpg': {'image_url': 'https://cdn.myanimelist.net/a.jpg'},
                  },
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        final anime = MediaEntry(
          id: 'mal:77',
          title: 'Frieren',
          kind: MediaKind.anime,
        );
        final credits = await ArtistCatalog(client).credits(anime);
        expect(credits.single.id, 'mal:person:9');

        final filmography = await ArtistFilmography(client)
            .load(credits.single);
        expect(filmography.works.single.entry.id, 'mal:77');

        final resolved = await SharedCatalogResolver(client).resolve(
          const SharedWork(
            key: 'mal:77',
            catalogId: 'mal:77',
            title: 'Frieren',
            kind: MediaKind.anime,
            status: MediaStatus.planned,
            favorite: false,
            platform: 0,
          ),
        );
        expect(resolved?.id, 'mal:77');
        expect(resolved?.total, 28);
        expect(requests.any((u) => u.host == 'api.jikan.moe'), isFalse);
        expect(requests.where((u) => u.host == 'api.tenrai.org').length, 3);
      },
    );

    test(
      'legacy anime details retain Tenrai attribution in stored feedback',
      () async {
        final legacy = MediaEntry(
          id: 'mal:42',
          title: 'Anime legado',
          kind: MediaKind.anime,
          source: 'AniList',
          sourceUrl: 'https://anilist.co/anime/42',
          poster: 'https://example.com/anime42.jpg',
          platforms: const ['TV'],
          rating: 5,
        );
        expect(LocalDiscoverModel.feedback(legacy), isNotNull);
        final client = MockClient((request) async {
          expect(request.url.host, tenraiApiHost);
          return http.Response(
            jsonEncode({
              'data': {
                'synopsis': 'Sinopse Tenrai',
                'episodes': 12,
                'year': 2020,
                'genres': [
                  {'name': 'Fantasy'},
                ],
              },
            }),
            200,
          );
        });
        final enriched = await Catalog(client).details(legacy);
        expect(enriched.synopsis, 'Sinopse Tenrai');
        expect(enriched.source, 'AniList · $tenraiApiSource');
        expect(enriched.sourceUrl, legacy.sourceUrl);

        final merged = fillMissingWorkMetadata(legacy, enriched);
        expect(merged.source, 'AniList · $tenraiApiSource');
        expect(merged.rating, 5);
        final stored = decodeLibrary(encodeLibrary([merged])).single;
        expect(stored.source, merged.source);
        expect(stored.sourceUrl, legacy.sourceUrl);
        expect(LocalDiscoverModel.feedback(stored), isNull);
        final repeated = fillMissingWorkMetadata(stored, enriched);
        expect(repeated.source, stored.source);

        final unavailable = MockClient((_) async => http.Response('', 503));
        final unchanged = await Catalog(unavailable).details(legacy);
        expect(unchanged.source, 'AniList');
        expect(unchanged.sourceUrl, legacy.sourceUrl);
      },
    );

    test(
      'legacy manga with Tenrai fallback stays excluded after serialization',
      () async {
        final legacy = MediaEntry(
          id: 'mal:manga:42',
          title: 'Mangá legado',
          kind: MediaKind.book,
          source: 'AniList',
          sourceUrl: 'https://anilist.co/manga/42',
          rating: 5,
          total: 180,
          progress: 80,
        );
        expect(LocalDiscoverModel.feedback(legacy), isNotNull);
        final client = MockClient((request) async {
          if (request.url.host == 'graphql.anilist.co') {
            return http.Response('', 503);
          }
          expect(request.url.host, tenraiApiHost);
          return http.Response(
            jsonEncode({
              'data': {
                'mal_id': 42,
                'title': 'Mangá legado',
                'synopsis': 'Sinopse Tenrai',
                'type': 'Manga',
              },
            }),
            200,
          );
        });
        final enriched = await MangaCatalog(client).details(legacy);
        expect(enriched.source, 'AniList · $tenraiApiSource');
        expect(enriched.sourceUrl, legacy.sourceUrl);
        expect(enriched.synopsis, 'Sinopse Tenrai');
        expect(enriched.total, 180);
        expect(enriched.progress, 80);
        final stored = decodeLibrary(encodeLibrary([enriched])).single;
        expect(stored.source, enriched.source);
        expect(LocalDiscoverModel.feedback(stored), isNull);
        final repeated = await MangaCatalog(client).details(stored);
        expect(repeated.source, stored.source);
        final unavailable = MockClient((_) async => http.Response('', 503));
        final unchanged = await MangaCatalog(unavailable).details(legacy);
        expect(unchanged.source, 'AniList');
        expect(unchanged.sourceUrl, legacy.sourceUrl);
      },
    );

    test('Tenrai-sourced entries are excluded from local ML training', () {
      final tenraiAnime = MediaEntry(
        id: 'mal:42',
        title: 'Anime Tenrai',
        kind: MediaKind.anime,
        source: tenraiApiSource,
        rating: 5,
        favorite: true,
        genres: const ['Fantasy'],
      );
      final anilistAnime = MediaEntry(
        id: 'mal:43',
        title: 'Anime AniList',
        kind: MediaKind.anime,
        source: 'AniList',
        rating: 5,
        genres: const ['Fantasy'],
      );
      expect(LocalDiscoverModel.feedback(tenraiAnime), isNull);
      expect(LocalDiscoverModel.feedback(anilistAnime), isNotNull);
    });
  });

  group('boxd-catalogos-manga-anilist-mal (reading search & IDs)', () {
    test('classifyMangaPlatforms respects explicit tags and never infers Webtoon from KR/CN origin alone', () {
      expect(
        classifyMangaPlatforms(
          format: 'MANGA',
          countryOfOrigin: 'KR',
          tags: const ['Action', 'Dungeons'],
          chapters: 180,
        ),
        ['Manhwa', '180 cap.'],
      );
      expect(
        classifyMangaPlatforms(
          format: 'MANGA',
          countryOfOrigin: 'KR',
          tags: const ['Action', 'Full Color Webtoon'],
          chapters: 200,
        ),
        ['Manhwa', 'Webtoon', '200 cap.'],
      );
      expect(
        classifyMangaPlatforms(
          format: 'MANGA',
          countryOfOrigin: 'CN',
          tags: const ['Long Strip'],
        ),
        ['Manhua', 'Webtoon'],
      );
      expect(
        classifyMangaPlatforms(
          format: 'NOVEL',
          countryOfOrigin: 'JP',
          volumes: 16,
        ),
        ['Light Novel', '16 vol.'],
      );
    });

    test('manga IDs are strictly separated from anime IDs and deduplicate by verified MAL relation', () {
      final anime = MediaEntry(
        id: 'mal:2',
        title: 'Berserk',
        kind: MediaKind.anime,
        externalIds: const ['anilist:33'],
      );
      final mangaAniList = MediaEntry(
        id: 'mal:manga:2',
        title: 'Berserk',
        kind: MediaKind.book,
        externalIds: const ['anilist:manga:30002', 'mal:manga:2'],
        source: 'AniList',
      );
      final mangaTenrai = MediaEntry(
        id: 'mal:manga:2',
        title: 'Berserk',
        kind: MediaKind.book,
        externalIds: const ['mal:manga:2'],
        source: tenraiApiSource,
      );

      expect(
        catalogIdentifiers(anime)
            .intersection(catalogIdentifiers(mangaAniList)),
        isEmpty,
      );
      expect(sameCatalogWork(anime, mangaAniList), isFalse);
      expect(sameCatalogWork(mangaAniList, mangaTenrai), isTrue);

      final deduped = uniqueCatalogWorks([mangaAniList, mangaTenrai]);
      expect(deduped.length, 1);
      expect(deduped.single.id, 'mal:manga:2');
      expect(deduped.single.externalIds, contains('anilist:manga:30002'));
    });

    test('MangaCatalog searches AniList MANGA, deduplicates Tenrai fallback, and falls back to Kitsu', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'graphql.anilist.co') {
          expect(request.body, contains('type:MANGA'));
          return http.Response(
            jsonEncode({
              'data': {
                'Page': {
                  'media': [
                    {
                      'id': 30002,
                      'idMal': 2,
                      'title': {'english': 'Berserk', 'romaji': 'Berserk'},
                      'description': 'Espadachim negro.',
                      'format': 'MANGA',
                      'countryOfOrigin': 'JP',
                      'chapters': 380,
                      'volumes': 42,
                      'startDate': {'year': 1989},
                      'genres': ['Action', 'Dark Fantasy'],
                      'tags': [
                        {'name': 'Demons', 'isMediaSpoiler': false},
                      ],
                      'averageScore': 93,
                      'siteUrl': 'https://anilist.co/manga/30002',
                      'coverImage': {
                        'large': 'https://s4.anilist.co/file/berserk.jpg',
                      },
                      'staff': {
                        'edges': [
                          {
                            'role': 'Story & Art',
                            'node': {
                              'name': {'full': 'Kentaro Miura'},
                            },
                          },
                        ],
                      },
                    },
                  ],
                },
              },
            }),
            200,
          );
        }
        if (request.url.host == 'api.tenrai.org') {
          expect(request.url.path, '/v1/manga');
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'mal_id': 2,
                  'title': 'Berserk',
                  'type': 'Manga',
                  'chapters': 380,
                  'volumes': 42,
                  'synopsis': 'Sinopse MAL',
                  'images': {
                    'jpg': {
                      'large_image_url': 'https://cdn.myanimelist.net/b.jpg',
                    },
                  },
                },
                {
                  'mal_id': 999,
                  'title': 'Solo Leveling',
                  'type': 'Manhwa',
                  'chapters': 200,
                  'synopsis': 'Caçador.',
                  'published': {
                    'prop': {
                      'from': {'year': 2018},
                    },
                  },
                  'images': {
                    'jpg': {
                      'large_image_url': 'https://cdn.myanimelist.net/s.jpg',
                    },
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final results = await MangaCatalog(client).search('Berserk');
      // AniList returned 1 (<3), so Tenrai supplemented and mal:manga:2 was deduplicated!
      expect(results.length, 2);
      expect(results.first.id, 'mal:manga:2');
      expect(results.first.bookAuthor, 'Kentaro Miura');
      expect(results.first.platforms, ['Mangá', '380 cap.', '42 vol.']);
      expect(results.first.releaseYear, '1989');
      expect(results.last.id, 'mal:manga:999');
      expect(results.last.platforms, ['Manhwa', '200 cap.']);
      expect(hosts, ['graphql.anilist.co', 'api.tenrai.org']);

      // When both AniList and Tenrai fail, Kitsu fallback returns valid reading entry.
      final kitsuClient = MockClient((request) async {
        if (request.url.host == 'kitsu.io') {
          expect(request.url.path, '/api/edge/manga');
          return http.Response(
            jsonEncode({
              'data': [
                {
                  'id': '555',
                  'attributes': {
                    'canonicalTitle': 'Tower of God',
                    'subtype': 'manhwa',
                    'chapterCount': 600,
                    'startDate': '2010-06-30',
                    'synopsis': 'Suba a torre.',
                    'nsfw': false,
                    'posterImage': {
                      'large': 'https://media.kitsu.app/manga/555/large.jpg',
                    },
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('', 503);
      });

      final kitsuResults = await MangaCatalog(kitsuClient).search('Tower');
      expect(kitsuResults.single.id, 'kitsu:manga:555');
      expect(kitsuResults.single.platforms, ['Manhwa', '600 cap.']);
      expect(kitsuResults.single.source, 'Kitsu');
    });

    test('Catalog.search(book) includes manga results and Catalog.details preserves edition pages and progress', () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'www.googleapis.com') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'unrelated',
                  'volumeInfo': {'title': 'Another book'},
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'graphql.anilist.co') {
          return http.Response(
            jsonEncode({
              'data': {
                'Page': {
                  'media': [
                    {
                      'id': 105778,
                      'idMal': 116778,
                      'title': {'english': 'Chainsaw Man'},
                      'description': 'Denji.',
                      'format': 'MANGA',
                      'countryOfOrigin': 'JP',
                      'chapters': 97,
                      'volumes': 11,
                      'startDate': {'year': 2018},
                      'coverImage': {
                        'large': 'https://s4.anilist.co/file/csm.jpg',
                      },
                    },
                  ],
                },
                'Media': {
                  'id': 105778,
                  'idMal': 116778,
                  'title': {'english': 'Chainsaw Man'},
                  'description': 'Sinopse completa.',
                  'format': 'MANGA',
                  'countryOfOrigin': 'JP',
                  'chapters': 97,
                  'volumes': 11,
                  'startDate': {'year': 2018},
                  'coverImage': {'large': 'https://s4.anilist.co/file/csm.jpg'},
                },
              },
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final catalog = Catalog(client, books: BookCatalog(client));
      final found = await catalog.search(MediaKind.book, 'Chainsaw Man');
      expect(found.first.id, 'mal:manga:116778');
      expect(hosts.first, 'www.googleapis.com');
      expect(hosts, contains('graphql.anilist.co'));

      // Existing book entry with user edition pages & progress must keep them intact!
      final existing = MediaEntry(
        id: 'mal:manga:116778',
        title: 'Chainsaw Man Vol. 1',
        kind: MediaKind.book,
        bookPublisher: 'Panini',
        bookIsbn: '9786555129533',
        bookEditionYear: '2021',
        total: 192,
        progress: 80,
      );
      final enriched = await catalog.details(existing);
      expect(enriched.poster, 'https://s4.anilist.co/file/csm.jpg');
      expect(enriched.synopsis, 'Sinopse completa.');
      expect(enriched.total, 192);
      expect(enriched.progress, 80);
      expect(enriched.bookPublisher, 'Panini');
      expect(enriched.bookIsbn, '9786555129533');
      expect(enriched.bookEditionYear, '2021');
    });
  });
}

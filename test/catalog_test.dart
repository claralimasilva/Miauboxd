import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('anime popularity falls back to AniList after Jikan failure', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.jikan.moe') {
        return http.Response('', 429);
      }
      expect(request.url.host, 'graphql.anilist.co');
      expect(request.body, contains('POPULARITY_DESC'));
      return http.Response(
        '{"data":{"Page":{"media":[{"id":1,"idMal":2,"title":{"romaji":"Anime"}}]}}}',
        200,
      );
    });
    final result = await Catalog(client).popular(MediaKind.anime);
    expect(result.single.id, 'mal:2');
    expect(result.single.source, 'AniList');
  });
  test('anime search falls back after empty Jikan results', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.jikan.moe') {
        return http.Response('{"data":[]}', 200);
      }
      expect(request.body, contains('Anime'));
      return http.Response(
        '{"data":{"Page":{"media":[{"id":1,"title":{"romaji":"Anime"}}]}}}',
        200,
      );
    });
    final result = await Catalog(client).search(MediaKind.anime, 'Anime');
    expect(result.single.id, 'anilist:1');
  });

  test('OMDb film search preserves stable ID', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['type'], 'movie');
      return http.Response(
        '{"Response":"True","Search":[{"imdbID":"tt123","Title":"Film","Poster":"N/A"}]}',
        200,
      );
    });
    final result = await Catalog(
      client,
    ).search(MediaKind.film, 'Film', omdb: 'test');
    expect(result.single.id, 'imdb:tt123');
    expect(result.single.poster, '');
  });

  test('rate limit is handled', () async {
    final client = MockClient((_) async => http.Response('', 429));
    await expectLater(
      Catalog(client).search(MediaKind.anime, 'Anime'),
      throwsA(isA<CatalogException>()),
    );
  });

  test('missing keys fail without requests', () async {
    final client = MockClient(
      (_) async => throw StateError('Unexpected network'),
    );
    await expectLater(
      Catalog(client).search(MediaKind.game, 'Game'),
      throwsA(isA<CatalogException>()),
    );
  });

  test('missing score remains absent', () {
    expect(score(null, 'Metacritic', 100), '');
    expect(score(90, 'Metacritic', 100), 'Metacritic 90/100');
  });
  test(
    'anime details preserve existing metadata and add available genres',
    () async {
      final catalog = Catalog(
        MockClient((request) async {
          expect(request.url.path, '/v4/anime/42');
          return http.Response(
            '{"data":{"episodes":12,"year":2024,"genres":[{"name":"Drama"}]}}',
            200,
          );
        }),
      );
      final entry = MediaEntry(
        id: 'mal:42',
        title: 'Anime',
        kind: MediaKind.anime,
        synopsis: 'Existing description',
      );
      final details = await catalog.details(entry);
      expect(details.total, 12);
      expect(details.releaseYear, '2024');
      expect(details.genres, ['Drama']);
      expect(details.synopsis, entry.synopsis);
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';

void main() {
  test(
    'TMDB recovers the localized Sinbad title without unrelated matches',
    () async {
      final queries = <(String?, String?)>[];
      final catalog = Catalog(
        MockClient((request) async {
          expect(request.url.path, '/3/search/movie');
          final query = request.url.queryParameters['query'];
          queries.add((query, request.url.queryParameters['language']));
          if (query == 'sinbad') {
            return http.Response(
              '{"results":[{"id":1,"title":"Sinbad: A Lenda dos Sete Mares"},'
              '{"id":2,"title":"Sinbad e o Olho do Tigre"},'
              '{"id":3,"title":"Sinbad e o Olho da Águia"}]}',
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('{"results":[]}', 200);
        }),
      );
      final found = await catalog.search(
        MediaKind.film,
        'Sinbad e o olho de tigre',
        tmdb: 'test',
      );
      expect(found.map((entry) => entry.id), ['tmdb:movie:2']);
      expect(queries, [
        ('Sinbad e o olho de tigre', 'pt-BR'),
        ('Sinbad e o olho de tigre', 'en-US'),
        ('sinbad', 'pt-BR'),
      ]);
    },
  );

  test('TMDB does not broaden when the original TV search succeeds', () async {
    final catalog = Catalog(
      MockClient((request) async {
        expect(request.url.path, '/3/search/tv');
        expect(request.url.queryParameters['query'], 'O Olho do Tigre');
        expect(request.url.queryParameters['language'], 'pt-BR');
        return http.Response(
          '{"results":[{"id":7,"name":"O Olho do Tigre"}]}',
          200,
        );
      }),
    );
    expect(
      (await catalog.search(
        MediaKind.series,
        'O Olho do Tigre',
        tmdb: 'test',
      )).single.id,
      'tmdb:tv:7',
    );
  });

  test('IMDb film runtime falls back to exact TMDB movie ID', () async {
    final catalog = Catalog(
      MockClient((request) async {
        if (request.url.host == 'www.omdbapi.com') {
          return http.Response(
            '{"Response":"False","Error":"Unavailable"}',
            200,
          );
        }
        if (request.url.path == '/3/find/tt123') {
          expect(request.url.queryParameters['external_source'], 'imdb_id');
          return http.Response('{"movie_results":[{"id":42}]}', 200);
        }
        expect(request.url.path, '/3/movie/42');
        return http.Response('{"runtime":125}', 200);
      }),
    );
    final details = await catalog.details(
      MediaEntry(id: 'imdb:tt123', title: 'Film', kind: MediaKind.film),
      tmdb: 'test',
      omdb: 'test',
    );
    expect(details.runtimeMinutes, 125);
  });

  test('film runtime never treats unknown or zero duration as valid', () {
    expect(Catalog.parseRuntime('N/A'), isNull);
    expect(Catalog.parseRuntime(0), isNull);
    expect(Catalog.parseRuntime('125 min'), 125);
  });

  test('TMDB runtime can use alternate language and OMDb fallback', () async {
    final catalog = Catalog(
      MockClient((request) async {
        if (request.url.host == 'api.themoviedb.org') {
          expect(request.url.path, '/3/movie/42');
          return http.Response('{"runtime":0,"imdb_id":"tt123"}', 200);
        }
        expect(request.url.queryParameters['i'], 'tt123');
        return http.Response('{"Runtime":"98 min"}', 200);
      }),
    );
    final runtime = await catalog.filmRuntime(
      MediaEntry(id: 'tmdb:movie:42', title: 'Film', kind: MediaKind.film),
      tmdb: 'test',
      omdb: 'test',
    );
    expect(runtime, 98);
  });

  test('anime popularity uses AniList directly', () async {
    final client = MockClient((request) async {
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
  test('anime search uses AniList directly', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'graphql.anilist.co');
      expect(request.body, contains('Anime'));
      return http.Response(
        '{"data":{"Page":{"media":[{"id":1,"title":{"romaji":"Anime"}}]}}}',
        200,
      );
    });
    final result = await Catalog(client).search(MediaKind.anime, 'Anime');
    expect(result.single.id, 'anilist:1');
  });

  test('anime catalog uses Tenrai only after AniList failure', () async {
    final hosts = <String>[];
    final client = MockClient((request) async {
      hosts.add(request.url.host);
      if (request.url.host == 'graphql.anilist.co') {
        return http.Response('', 503);
      }
      expect(request.url.path, '/v1/anime');
      expect(request.url.queryParameters['q'], 'Anime');
      return http.Response(
        '{"data":[{"mal_id":42,"title":"Anime","episodes":12}]}',
        200,
      );
    });
    final result = await Catalog(client).search(MediaKind.anime, 'Anime');
    expect(result.single.id, 'mal:42');
    expect(result.single.source, 'Tenrai / MyAnimeList');
    expect(hosts, ['graphql.anilist.co', 'api.tenrai.org']);
  });

  test('OMDb film search preserves stable ID', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['type'], 'movie');
      return http.Response(
        '{"Response":"True","Search":[{"imdbID":"tt123","Title":"Film","Poster":"N/A"}]}',
        200,
      );
    });
    final result = await Catalog(client)
        .search(MediaKind.film, 'Film', omdb: 'test');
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
          expect(request.url.path, '/v1/anime/42');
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
  test('catalog maps invalid credentials and malformed responses', () async {
    final uri = Uri.https('catalog.example', '/details');
    for (final code in [401, 403]) {
      final catalog = Catalog(MockClient((_) async => http.Response('', code)));
      await expectLater(
        catalog.get(uri),
        throwsA(
          isA<CatalogException>().having(
            (error) => error.message,
            'message',
            contains('chave da API'),
          ),
        ),
      );
    }
    final catalog = Catalog(
      MockClient((_) async => http.Response('<html>', 200)),
    );
    await expectLater(
      catalog.get(uri),
      throwsA(
        isA<CatalogException>().having(
          (error) => error.message,
          'message',
          contains('dados inválidos'),
        ),
      ),
    );
  });
}

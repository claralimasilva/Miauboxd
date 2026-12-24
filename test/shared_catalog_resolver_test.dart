import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_discover_model.dart';
import 'package:miauboxd/mal_catalog_api.dart';
import 'package:miauboxd/shared_catalog_resolver.dart';
import 'package:miauboxd/social_library.dart';

SharedWork work(MediaKind kind, String id) => SharedWork(
  key: 'work',
  kind: kind,
  status: MediaStatus.completed,
  favorite: false,
  title: 'Shared title',
  catalogId: id,
  platform: kind == MediaKind.game ? 1 : 0,
);

void main() {
  test('shared anime fallback identifies actual Tenrai source', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'graphql.anilist.co') {
        return http.Response(
          jsonEncode({
            'data': {'Media': null},
          }),
          200,
        );
      }
      expect(request.url.host, tenraiApiHost);
      expect(request.url.path, '/v1/anime/78233');
      return http.Response(
        jsonEncode({
          'data': {'mal_id': 78233, 'title': 'Anime'},
        }),
        200,
      );
    });
    final entry = (await SharedCatalogResolver(
      client,
    ).resolve(work(MediaKind.anime, 'mal:78233')))!;
    expect(entry.source, tenraiApiSource);
    expect(entry.sourceUrl, 'https://myanimelist.net/anime/78233');
    entry.rating = 5;
    expect(LocalDiscoverModel.feedback(entry), isNull);
    client.close();
  });

  test(
    'Steam covers use the official app ID without a catalog search or key',
    () async {
      final client = MockClient(
        (_) async => throw StateError('No request expected'),
      );
      final entry = await SharedCatalogResolver(client)
          .resolve(work(MediaKind.game, 'steam:42'));
      expect(
        entry!.poster,
        'https://cdn.cloudflare.steamstatic.com/steam/apps/42/library_600x900.jpg',
      );
      expect(entry.sourceUrl, 'https://store.steampowered.com/app/42/');
      expect(entry.status, MediaStatus.planned);
      client.close();
    },
  );

  test(
    'film and series use exact TMDB endpoints and reject mismatched IDs',
    () async {
      final client = MockClient((request) async {
        expect(
          request.url.path,
          anyOf('/3/movie/42', '/3/tv/43', '/3/movie/99'),
        );
        return http.Response(
          jsonEncode({
            'id': request.url.path.endsWith('/43') ? 43 : 42,
            'poster_path': '/cover.jpg',
            'title': 'Film',
            'name': 'Series',
          }),
          200,
        );
      });
      final resolver = SharedCatalogResolver(client);
      expect(
        (await resolver.resolve(
          work(MediaKind.film, 'tmdb:movie:42'),
          tmdb: 'key',
        ))!.poster,
        'https://image.tmdb.org/t/p/w342/cover.jpg',
      );
      expect(
        (await resolver.resolve(
          work(MediaKind.series, 'tmdb:tv:43'),
          tmdb: 'key',
        ))!.poster,
        'https://image.tmdb.org/t/p/w342/cover.jpg',
      );
      expect(
        await resolver.resolve(
          work(MediaKind.film, 'tmdb:movie:99'),
          tmdb: 'key',
        ),
        isNull,
      );
      client.close();
    },
  );

  test('RAWG covers use exact game ID instead of title', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/games/42');
      return http.Response(
        jsonEncode({
          'id': 42,
          'background_image': 'https://example.org/game.jpg',
        }),
        200,
      );
    });
    expect(
      (await SharedCatalogResolver(
        client,
      ).resolve(work(MediaKind.game, 'rawg:42'), rawg: 'key'))!.poster,
      'https://example.org/game.jpg',
    );
    client.close();
  });

  test('anime resolves by explicit MAL ID', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'graphql.anilist.co');
      expect(jsonDecode(request.body)['variables'], {'id': 42});
      return http.Response(
        jsonEncode({
          'data': {
            'Media': {
              'id': 123,
              'idMal': 42,
              'title': {'romaji': 'Anime'},
              'coverImage': {'large': 'https://example.org/anime.jpg'},
            },
          },
        }),
        200,
      );
    });
    expect(
      (await SharedCatalogResolver(client)
              .resolve(work(MediaKind.anime, 'mal:42')))!
          .poster,
      'https://example.org/anime.jpg',
    );
    client.close();
  });

  test(
    'missing and mismatched identifiers never guess covers by title',
    () async {
      final client = MockClient(
        (_) async => throw StateError('No request expected'),
      );
      final resolver = SharedCatalogResolver(client);
      expect(await resolver.resolve(work(MediaKind.game, '')), isNull);
      expect(await resolver.resolve(work(MediaKind.film, 'steam:42')), isNull);
      expect(
        await resolver.resolve(work(MediaKind.game, 'steam:../../42')),
        isNull,
      );
      client.close();
    },
  );
}

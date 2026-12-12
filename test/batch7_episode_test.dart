import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/library.dart';

void main() {
  test(
    'next episode crosses season boundary without exposing later plots',
    () async {
      final catalog = Catalog(
        MockClient((request) async {
          expect(request.url.path, '/shows/42/episodes');
          return http.Response(
            jsonEncode([
              {'season': 1, 'number': 1, 'name': 'First'},
              {
                'season': 2,
                'number': 1,
                'name': 'Next',
                'summary': '<p>Next plot</p>',
              },
              {'season': 2, 'number': 2, 'summary': 'Spoiler'},
            ]),
            200,
          );
        }),
      );
      final entry = MediaEntry(
        id: 'tvmaze:42',
        title: 'Series',
        kind: MediaKind.series,
        status: MediaStatus.active,
        progress: 1,
        total: 3,
      );
      final result = await nextEpisode(catalog, entry);
      expect(result?.label, 'T2 · E1');
      expect(result?.title, 'Next');
      expect(result?.synopsis, 'Next plot');
    },
  );

  test('anime requests only the next numbered episode', () async {
    final catalog = Catalog(
      MockClient((request) async {
        expect(request.url.path, '/v4/anime/10/episodes/3');
        return http.Response(
          '{"data":{"title":"Third","synopsis":"Plot"}}',
          200,
        );
      }),
    );
    final result = await nextEpisode(
      catalog,
      MediaEntry(
        id: 'mal:10',
        title: 'Anime',
        kind: MediaKind.anime,
        status: MediaStatus.active,
        progress: 2,
      ),
    );
    expect(result?.label, 'Episódio 3');
    expect(result?.synopsis, 'Plot');
  });

  test('completed and custom entries do not make requests', () async {
    final catalog = Catalog(
      MockClient((_) async => throw StateError('Unexpected request')),
    );
    final entry = MediaEntry(
      id: 'custom',
      title: 'Custom',
      kind: MediaKind.series,
      total: 1,
      status: MediaStatus.active,
    );
    expect(await nextEpisode(catalog, entry), isNull);
    entry.advance();
    expect(entry.status, MediaStatus.completed);
    expect(entry.progress, 1);
    entry.advance();
    expect(entry.progress, 1);
    expect(await nextEpisode(catalog, entry), isNull);
  });

  test('missing Portuguese episode overview falls back to English', () async {
    final catalog = Catalog(
      MockClient((request) async {
        final uri = request.url;
        Object data;
        if (uri.path == '/3/tv/42') {
          data = {
            'seasons': [
              {'season_number': 1, 'episode_count': 2},
            ],
          };
        } else {
          expect(uri.path, '/3/tv/42/season/1/episode/2');
          final english = uri.queryParameters['language'] == 'en-US';
          data = {
            'name': english ? 'Second' : 'Segundo',
            'overview': english ? 'Episode-specific plot' : '',
          };
        }
        return http.Response(jsonEncode(data), 200);
      }),
    );
    final result = await nextEpisode(
      catalog,
      MediaEntry(
        id: 'tmdb:tv:42',
        title: 'Series',
        kind: MediaKind.series,
        status: MediaStatus.active,
        progress: 1,
      ),
      tmdb: 'test',
    );
    expect(result?.label, 'T1 · E2');
    expect(result?.title, 'Segundo');
    expect(result?.synopsis, 'Episode-specific plot');
  });
}

import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
        expect(request.url.path, '/v1/anime/10/episodes/3');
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
  test('AniList anime resolves MAL ID for the requested episode', () async {
    final catalog = Catalog(
      MockClient((request) async {
        if (request.url.host == 'graphql.anilist.co') {
          expect(jsonDecode(request.body)['variables']['id'], 42);
          return http.Response('{"data":{"Media":{"idMal":10}}}', 200);
        }
        expect(request.url.path, '/v1/anime/10/episodes/2');
        return http.Response(
          '{"data":{"title":"Second","synopsis":"Exact plot"}}',
          200,
        );
      }),
    );
    final entry = MediaEntry(
      id: 'anilist:42',
      title: 'Anime',
      kind: MediaKind.anime,
      total: 4,
    );
    expect(
      (await nextEpisode(catalog, entry, episodeNumber: 2))?.synopsis,
      'Exact plot',
    );
  });

  test('Kitsu fills missing episode synopsis using exact mapping', () async {
    final catalog = Catalog(
      MockClient((request) async {
        if (request.url.host == 'api.tenrai.org') {
          return http.Response(
            '{"data":{"title":"Second","synopsis":null}}',
            200,
          );
        }
        if (request.url.path.endsWith('/mappings')) {
          expect(request.url.queryParameters['filter[externalId]'], '10');
          return http.Response(
            '{"data":[{"relationships":{"item":{"data":{"type":"anime","id":"20"}}}}]}',
            200,
          );
        }
        expect(request.url.queryParameters['filter[mediaId]'], '20');
        return http.Response(
          '{"data":[{"attributes":{"number":2,"synopsis":"Second plot","length":24}},{"attributes":{"number":3,"synopsis":"Later spoiler"}}]}',
          200,
        );
      }),
    );
    final entry = MediaEntry(
      id: 'mal:10',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    final info = await nextEpisode(catalog, entry, episodeNumber: 2);
    expect(info?.synopsis, 'Second plot');
    expect(info?.minutes, 24);
  });
  testWidgets(
    'home preview retains cached title on the first frame after reopening',
    (tester) async {
      final entry = MediaEntry(
        id: 'tvmaze:12345',
        title: 'Series',
        kind: MediaKind.series,
        status: MediaStatus.active,
        progress: 1,
        total: 10,
      );
      String row(String label, String title) => jsonEncode({
        'at': DateTime.now().millisecondsSinceEpoch,
        'label': label,
        'title': title,
        'synopsis': 'Plot',
        'image': '',
      });
      SharedPreferences.setMockInitialValues({
        'episode_cache_v1:${entry.id}:2': row('T1 · E2', 'Second'),
        'episode_cache_v1:${entry.id}:3': row('T1 · E3', 'Third'),
      });
      final prefs = await SharedPreferences.getInstance();
      Widget home() => MaterialApp(
        home: Scaffold(
          body: EpisodePreview(entry: entry, prefs: prefs),
        ),
      );
      await tester.pumpWidget(home());
      expect(find.text('Próximo: T1 · E2'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      expect(find.byType(AnimatedSwitcher), findsNothing);
      await tester.pumpAndSettle();
      // Dispose and recreate as a distant PageView tab may do.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(home());
      expect(find.text('Próximo: T1 · E2'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      // A true progress change must not retain the old episode, even if the
      // same entry instance is updated by the caller.
      entry.advance();
      await tester.pumpWidget(home());
      expect(find.text('Próximo: T1 · E3'), findsOneWidget);
      expect(find.text('Third'), findsOneWidget);
      expect(find.text('Second'), findsNothing);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  test('episode cache persists, expires and preserves offline data', () async {
    SharedPreferences.setMockInitialValues({'library_v1': 'preserve'});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime(2026, 12, 13);
    final entry = MediaEntry(
      id: 'mal:10',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    final cache = EpisodeCache(prefs, clock: () => now);
    var calls = 0;
    Future<EpisodeInfo?> fetch() async {
      calls++;
      return const EpisodeInfo(
        'Episódio 1',
        'First',
        'Plot',
        image: 'https://example.com/1.png',
      );
    }

    await cache.load(entry, 1, fetch);
    final restarted = EpisodeCache(prefs, clock: () => now);
    expect((await restarted.load(entry, 1, fetch))?.synopsis, 'Plot');
    expect(calls, 1);
    now = now.add(const Duration(days: 31));
    expect(restarted.read(entry, 1), isNull);
    expect(
      (await restarted.load(entry, 1, () async => null))?.synopsis,
      'Plot',
    );
    await cache.store(entry, 2, const EpisodeInfo('Episódio 2', 'Second', ''));
    now = now.add(const Duration(hours: 7));
    expect(cache.read(entry, 2), isNull);
    await EpisodeCache.clear(prefs);
    expect(cache.read(entry, 1, stale: true), isNull);
    expect(prefs.getString('library_v1'), 'preserve');
  });
  test('Jikan is not contacted when Kitsu supplies a synopsis', () async {
    final hosts = <String>[];
    final catalog = Catalog(
      MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.path.endsWith('/mappings')) {
          return http.Response(
            '{"data":[{"relationships":{"item":{"data":{"type":"anime","id":"20"}}}}]}',
            200,
          );
        }
        return http.Response(
          '{"data":[{"attributes":{"number":1,"synopsis":"Plot"}}]}',
          200,
        );
      }),
    );
    final entry = MediaEntry(
      id: 'mal:10',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    final result = await nextEpisode(catalog, entry, episodeNumber: 1);
    expect(result?.synopsisSource, 'Kitsu');
    expect(hosts, ['kitsu.io', 'kitsu.io']);
  });

  test('season label comes only from the catalog', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime(2026, 12, 13);
    final cache = EpisodeCache(prefs, clock: () => now);
    final entry = MediaEntry(
      id: 'tmdb:tv:77',
      title: 'Série',
      kind: MediaKind.series,
    );
    await cache.store(entry, 14, const EpisodeInfo('T2 · E1', 'Volta', ''));
    await cache.store(entry, 15, const EpisodeInfo('Episódio 15', 'Meio', ''));
    expect(cache.seasonLabel(entry, 14), 'T2 · E1');
    expect(cache.seasonLabel(entry, 15), isNull);
    expect(cache.seasonLabel(entry, 16), isNull);
    // The season of an episode does not expire with its synopsis.
    now = now.add(const Duration(days: 60));
    expect(cache.seasonLabel(entry, 14), 'T2 · E1');
  });

  test('clearing cache invalidates a pending episode fetch', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final cache = EpisodeCache(prefs);
    final entry = MediaEntry(
      id: 'mal:10',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    final gate = Completer<EpisodeInfo?>();
    final started = Completer<void>();
    final pending = cache.load(entry, 1, () {
      started.complete();
      return gate.future;
    });
    await started.future;
    await EpisodeCache.clear(prefs);
    gate.complete(const EpisodeInfo('Episode 1', 'Title', 'Plot'));
    expect(await pending, isNull);
    expect(cache.read(entry, 1, stale: true), isNull);
  });
}

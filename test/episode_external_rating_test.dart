import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/episode_external_rating.dart';
import 'package:miauboxd/episode_list.dart';
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

MediaEntry series({String id = 'tmdb:tv:123'}) => MediaEntry(
  id: id,
  title: 'Série de teste',
  kind: MediaKind.series,
  total: 3,
);

Map<String, Object> episode(int season, int number, double score, int votes) =>
    {
      'season_number': season,
      'episode_number': number,
      'name': 'Título com spoiler',
      'overview': 'Sinopse com spoiler',
      'still_path': '/example.jpg',
      'vote_average': score,
      'vote_count': votes,
    };

void main() {
  test(
    'aggregate rating requires a positive sample and finite valid score',
    () {
      expect(EpisodeExternalRating.tmdb(episode(1, 1, 9.2, 8)).score, 9.2);
      expect(EpisodeExternalRating.tmdb(episode(1, 1, 9.2, 0)).score, isNull);
      expect(
        EpisodeExternalRating.tmdb(episode(1, 1, 0, 0)).shortLabel,
        'Sem nota',
      );
      expect(EpisodeExternalRating.tmdb({'vote_average': 9.2}).score, isNull);
      expect(
        EpisodeExternalRating.tmdb({
          'vote_average': double.nan,
          'vote_count': 5,
        }).score,
        isNull,
      );
      expect(
        EpisodeExternalRating.tmdb({'vote_average': 11, 'vote_count': 5}).score,
        isNull,
      );
      expect(
        EpisodeExternalRating.tvmaze({
          'rating': {'average': null},
        }).score,
        isNull,
      );
      expect(
        EpisodeExternalRating.tvmaze({
          'rating': {'average': 7.4},
        }).votes,
        isNull,
      );
      final rating = EpisodeExternalRating.tmdb(episode(1, 1, 8.2, 10));
      expect(
        EpisodeExternalRating.fromJson(rating.toJson())?.description,
        '8,2/10 · 10 votos · TMDB',
      );
      expect(
        EpisodeExternalRating.fromJson({'source': 'unverified', 'score': 8}),
        isNull,
      );
    },
  );

  test('TMDB season data groups ratings without episode requests', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      paths.add(path);
      final Object data = switch (path) {
        '/3/tv/123' => {
          'seasons': [
            {'season_number': 0},
            {'season_number': 2},
            {'season_number': 1},
          ],
        },
        '/3/tv/123/season/1' => {
          'episodes': [episode(1, 1, 8.2, 12), episode(1, 2, 0, 0)],
        },
        '/3/tv/123/season/2' => {
          'episodes': [episode(2, 1, 9.1, 5)],
        },
        _ => throw StateError('Unexpected path $path'),
      };
      return http.Response(jsonEncode(data), 200);
    });
    addTearDown(client.close);
    final rows = await loadEpisodes(Catalog(client), series(), tmdb: 'fixture');
    expect(paths, ['/3/tv/123', '/3/tv/123/season/1', '/3/tv/123/season/2']);
    expect(rows.map((r) => (r.season, r.number, r.externalRating?.score)), [
      (1, 1, 8.2),
      (1, 2, null),
      (2, 1, 9.1),
    ]);
    expect(rows.last.absolute, 3);
  });

  test(
    'individual TMDB episode adds rating only for the matched identity',
    () async {
      final paths = <String>[];
      var mismatched = false;
      final client = MockClient((request) async {
        final path = request.url.path;
        paths.add(path);
        final Object data = switch (path) {
          '/3/tv/123' => {
            'seasons': [
              {'season_number': 1, 'episode_count': 2},
              {'season_number': 2, 'episode_count': 1},
            ],
          },
          '/3/tv/123/season/2/episode/1' => episode(
            mismatched ? 1 : 2,
            1,
            9.1,
            5,
          ),
          _ => throw StateError('Unexpected path $path'),
        };
        return http.Response(jsonEncode(data), 200);
      });
      addTearDown(client.close);
      final catalog = Catalog(client);
      final entry = series();
      final result = await fetchEpisode(
        catalog,
        entry,
        tmdb: 'fixture',
        episodeNumber: 3,
      );
      expect(result?.label, 'T2 · E1');
      expect(result?.externalRating?.score, 9.1);
      expect(paths.length, 2);
      mismatched = true;
      expect(
        (await fetchEpisode(
          catalog,
          entry,
          tmdb: 'fixture',
          episodeNumber: 3,
        ))?.externalRating,
        isNull,
      );
    },
  );

  test(
    'episode merge preserves source and clears a known zero-vote result',
    () {
      final older = EpisodeInfo(
        'T1 · E1',
        '',
        '',
        externalRating: EpisodeExternalRating.tmdb(episode(1, 1, 8.0, 20)),
      );
      final newer = EpisodeInfo(
        'T1 · E1',
        '',
        '',
        externalRating: EpisodeExternalRating.tmdb(episode(1, 1, 0, 0)),
      );
      expect(mergeEpisode(older, newer).externalRating?.score, isNull);
      expect(
        mergeEpisode(
          const EpisodeInfo('T2 · E1', '', ''),
          older,
        ).externalRating,
        isNull,
      );
    },
  );

  test(
    'absolute position reindexed to another season cannot reuse cached score',
    () {
      final stale = EpisodeInfo(
        'T1 · E1',
        'Título anterior',
        'Sinopse anterior',
        externalRating: EpisodeExternalRating.tmdb(episode(1, 1, 9.5, 23)),
      );
      final current = EpisodeRow(
        1,
        2,
        1,
        externalRating: EpisodeExternalRating.tmdb(episode(2, 1, 7.8, 10)),
      );
      final checked = current.checkExternalRating(stale);
      expect(checked.externalRating, isNull);
      expect(checked.title, stale.title);
      expect(checked.synopsis, stale.synopsis);
      expect(checked.label, stale.label);
      final matched = current.checkExternalRating(
        const EpisodeInfo('T2 · E1', '', ''),
      );
      expect(matched.externalRating?.score, 7.8);
      expect(mergeEpisode(stale, matched).externalRating, isNull);
    },
  );

  testWidgets(
    'drawer loads once; accessible cells never expose spoilers or mutate history',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final entry = series();
      final before = jsonEncode(entry.toJson());
      var loads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: EpisodeRatingHeatmapPanel(
                entry: entry,
                prefs: prefs,
                loader: () async {
                  loads++;
                  return [
                    EpisodeRow(
                      1,
                      1,
                      1,
                      title: 'Título com spoiler',
                      synopsis: 'Sinopse com spoiler',
                      externalRating: EpisodeExternalRating.tmdb(
                        episode(1, 1, 8.2, 12),
                      ),
                    ),
                    EpisodeRow(
                      2,
                      1,
                      2,
                      externalRating: EpisodeExternalRating.tmdb(
                        episode(1, 2, 0, 0),
                      ),
                    ),
                    EpisodeRow(
                      3,
                      2,
                      1,
                      externalRating: EpisodeExternalRating.tmdb(
                        episode(2, 1, 9.1, 5),
                      ),
                    ),
                  ];
                },
              ),
            ),
          ),
        ),
      );
      expect(loads, 0);
      await tester.tap(find.text('Notas dos episódios'));
      await tester.pumpAndSettle();
      expect(loads, 1);
      expect(find.text('Temporada 1'), findsOneWidget);
      expect(find.text('Temporada 2'), findsOneWidget);
      expect(find.text('8,2'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('Título com spoiler'), findsNothing);
      expect(find.text('Sinopse com spoiler'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('rating-episode-1-2')));
      await tester.pumpAndSettle();
      expect(
        find.text('Nota externa: Sem nota · 0 votos · TMDB'),
        findsOneWidget,
      );
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Notas dos episódios'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Notas dos episódios'));
      await tester.pumpAndSettle();
      expect(loads, 1);
      expect(jsonEncode(entry.toJson()), before);
    },
  );
}

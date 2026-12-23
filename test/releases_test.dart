import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/release_calendar.dart';
import 'package:miauboxd/releases.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final now = DateTime(2026, 12, 12, 12);
  test(
    'date-only releases preserve local date and configurable reminder hour',
    () async {
      final entry = MediaEntry(
        id: 'tmdb:tv:1',
        title: 'Series',
        kind: MediaKind.series,
        status: MediaStatus.active,
      );
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode({
            'next_episode_to_air': {
              'season_number': 2,
              'episode_number': 4,
              'air_date': '2026-12-13',
            },
          }),
          200,
        ),
      );
      final release = await upcomingRelease(
        Catalog(client),
        entry,
        now: now,
        tmdb: 'test',
        reminderHour: 20,
      );
      expect(release?.at, DateTime(2026, 12, 13, 20));
      expect(release?.exactTime, false);
      expect(release?.episode, 'T2 · E4');
      expect(releaseCountdown(release!.at, now), 'Amanhã');
      expect(releaseDate('2026-02-30', 18), isNull);
      expect(releaseDate('', 18), isNull);
    },
  );

  test(
    'planned films and games use full provider dates, not guessed dates',
    () async {
      final movie = MediaEntry(
        id: 'tmdb:movie:1',
        title: 'Film',
        kind: MediaKind.film,
        releaseYear: '2027',
      );
      final game = MediaEntry(
        id: 'rawg:2',
        title: 'Game',
        kind: MediaKind.game,
        releaseYear: '2027',
      );
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(
          request.url.path.contains('/movie/')
              ? '{"release_date":"2027-02-03"}'
              : '{"released":"2027-03-04","tba":true}',
          200,
        );
      });
      addTearDown(client.close);
      final catalog = Catalog(client);
      final film = await upcomingRelease(
        catalog,
        movie,
        now: now,
        tmdb: 'test',
      );
      expect(film?.wholeWork, isTrue);
      expect(film?.at, DateTime(2027, 2, 3, 18));
      expect(EpisodeRelease.fromJson(film!.toJson()).wholeWork, isTrue);
      expect(
        await upcomingRelease(catalog, game, now: now, rawg: 'test'),
        isNull,
      );
      expect(calls, 2);
      movie.status = MediaStatus.completed;
      expect(
        await upcomingRelease(catalog, movie, now: now, tmdb: 'test'),
        isNull,
      );
      expect(calls, 2);
    },
  );

  test('recent cached releases recover only while tracked and enabled', () {
    final entry = MediaEntry(
      id: 'mal:1',
      title: 'Anime',
      kind: MediaKind.anime,
      status: MediaStatus.active,
    );
    final recent = EpisodeRelease(
      entryId: entry.id,
      title: entry.title,
      episode: 'E2',
      at: now.subtract(const Duration(hours: 2)),
      exactTime: true,
    );
    final expired = EpisodeRelease(
      entryId: entry.id,
      title: entry.title,
      episode: 'E1',
      at: now.subtract(const Duration(hours: 25)),
      exactTime: true,
    );
    List<EpisodeRelease> schedule({
      bool enabled = true,
      Set<String> muted = const {},
    }) => eligibleReleases(
      [recent, expired, recent],
      [entry],
      now: now,
      enabled: enabled,
      muted: muted,
      recoverRecent: true,
    );
    expect(schedule().map((r) => r.key), [recent.key]);
    expect(schedule(enabled: false), isEmpty);
    expect(schedule(muted: {entry.id}), isEmpty);
    // Completed episodic works stay eligible for verified new seasons,
    // while dropped/paused stop tracking.
    entry.status = MediaStatus.completed;
    expect(schedule().map((r) => r.key), [recent.key]);
    expect(schedule(muted: {entry.id}), isEmpty);
    entry.status = MediaStatus.dropped;
    expect(schedule(), isEmpty);
  });

  test('AniList resolves MAL ID and preserves UTC airing timestamp', () async {
    final entry = MediaEntry(
      id: 'mal:123',
      title: 'Anime',
      kind: MediaKind.anime,
      status: MediaStatus.active,
    );
    final future = now.add(const Duration(days: 2)).toUtc();
    final client = MockClient((request) async {
      expect(request.body, contains('idMal'));
      return http.Response(
        jsonEncode({
          'data': {
            'Media': {
              'nextAiringEpisode': {
                'episode': 7,
                'airingAt': future.millisecondsSinceEpoch ~/ 1000,
              },
            },
          },
        }),
        200,
      );
    });
    final release = await upcomingRelease(Catalog(client), entry, now: now);
    expect(release?.at, future);
    expect(release?.exactTime, true);
    expect(release?.episode, 'Episódio 7');
  });

  test('provider failure keeps future cached date but inactive entries are excluded', () async {
    final active = MediaEntry(
      id: 'tvmaze:1',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
    );
    final paused = MediaEntry(
      id: 'tvmaze:2',
      title: 'Paused',
      kind: MediaKind.series,
      status: MediaStatus.paused,
    );
    final old = EpisodeRelease(
      entryId: active.id,
      title: active.title,
      episode: 'T1 · E2',
      at: now.add(const Duration(days: 1)),
      exactTime: true,
    );
    final result = await fetchReleases(
      MockClient((_) async => http.Response('unavailable', 503)),
      [active, paused],
      now: now,
      tmdb: '',
      reminderHour: 18,
      previous: [old],
    );
    expect(result.single.key, old.key);
    expect(EpisodeRelease.fromJson(old.toJson()).key, old.key);
  });

  group('Completed episodic works and official AniList sequels', () {
    test('completed series returning after hiatus notifies without changing status or history', () async {
      final completed = MediaEntry(
        id: 'tmdb:tv:99',
        title: 'Série em Hiato',
        kind: MediaKind.series,
        status: MediaStatus.completed,
        total: 10,
        progress: 10,
        history: [ActivityRecord(DateTime(2025, 6, 1), 10, 'Concluiu')],
      );
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'next_episode_to_air': {
              'season_number': 2,
              'episode_number': 1,
              'air_date': '2027-01-15',
            },
          }),
          200,
        ),
      );
      addTearDown(client.close);

      final releases = await fetchReleases(
        client,
        [completed],
        now: now,
        tmdb: 'key',
        reminderHour: 19,
      );
      expect(releases, hasLength(1));
      expect(releases.single.entryId, completed.id);
      expect(releases.single.episode, 'T2 · E1');
      expect(releases.single.at, DateTime(2027, 1, 15, 19));
      expect(completed.status, MediaStatus.completed);
      expect(completed.progress, 10);
      expect(completed.history, hasLength(1));
    });

    test('completed anime follows official SEQUEL chain (Jujutsu Kaisen) and ignores movie/spin-off/remake', () async {
      final jjk1 = MediaEntry(
        id: 'anilist:113415',
        title: 'Jujutsu Kaisen',
        kind: MediaKind.anime,
        status: MediaStatus.completed,
      );
      final futureAir = now.add(const Duration(days: 20)).toUtc();
      final client = MockClient((request) async {
        expect(request.url.host, 'graphql.anilist.co');
        return http.Response(
          jsonEncode({
            'data': {
              'Media': {
                'id': 113415,
                'idMal': 40748,
                'status': 'FINISHED',
                'format': 'TV',
                'startDate': {'year': 2020, 'month': 10, 'day': 3},
                'nextAiringEpisode': null,
                'relations': {
                  'edges': [
                    {
                      'relationType': 'PREQUEL',
                      'node': {
                        'id': 131573,
                        'type': 'ANIME',
                        'format': 'MOVIE',
                        'status': 'NOT_YET_RELEASED',
                        'startDate': {'year': 2026, 'month': 12, 'day': 20},
                        'nextAiringEpisode': null,
                      },
                    },
                    {
                      'relationType': 'SPIN_OFF',
                      'node': {
                        'id': 900001,
                        'type': 'ANIME',
                        'format': 'TV',
                        'status': 'NOT_YET_RELEASED',
                        'startDate': {'year': 2026, 'month': 12, 'day': 18},
                        'nextAiringEpisode': null,
                      },
                    },
                    {
                      'relationType': 'ALTERNATIVE',
                      'node': {
                        'id': 900002,
                        'type': 'ANIME',
                        'format': 'TV',
                        'status': 'NOT_YET_RELEASED',
                        'startDate': {'year': 2026, 'month': 12, 'day': 19},
                        'nextAiringEpisode': null,
                      },
                    },
                    {
                      'relationType': 'SEQUEL',
                      'node': {
                        'id': 900003,
                        'type': 'ANIME',
                        'format': 'MOVIE',
                        'status': 'NOT_YET_RELEASED',
                        'startDate': {'year': 2026, 'month': 12, 'day': 15},
                        'nextAiringEpisode': null,
                      },
                    },
                    {
                      'relationType': 'SEQUEL',
                      'node': {
                        'id': 145064,
                        'idMal': 51009,
                        'type': 'ANIME',
                        'format': 'TV',
                        'status': 'FINISHED',
                        'startDate': {'year': 2023, 'month': 7, 'day': 6},
                        'nextAiringEpisode': null,
                        'relations': {
                          'edges': [
                            {
                              'relationType': 'SEQUEL',
                              'node': {
                                'id': 172463,
                                'idMal': 57658,
                                'type': 'ANIME',
                                'format': 'TV',
                                'status': 'RELEASING',
                                'startDate': {
                                  'year': 2027,
                                  'month': 1,
                                  'day': 1,
                                },
                                'nextAiringEpisode': {
                                  'episode': 1,
                                  'airingAt':
                                      futureAir.millisecondsSinceEpoch ~/ 1000,
                                },
                              },
                            },
                          ],
                        },
                      },
                    },
                  ],
                },
              },
            },
          }),
          200,
        );
      });
      addTearDown(client.close);

      final release = await upcomingRelease(Catalog(client), jjk1, now: now);
      expect(release, isNotNull);
      expect(release!.entryId, 'anilist:113415');
      expect(release.targetId, 'anilist:172463');
      expect(release.episode, 'Nova temporada · Episódio 1');
      expect(release.at, futureAir);
      expect(release.exactTime, isTrue);
      expect(release.key, contains('anilist:172463'));
      expect(
        EpisodeRelease.fromJson(release.toJson()).targetId,
        'anilist:172463',
      );
      expect(jjk1.status, MediaStatus.completed);
    });

    test('completed anime accepts verified NOT_YET_RELEASED startDate and rejects incomplete dates', () async {
      final anime = MediaEntry(
        id: 'anilist:200',
        title: 'Anime Retornando',
        kind: MediaKind.anime,
        status: MediaStatus.completed,
      );
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'data': {
              'Media': {
                'id': 200,
                'status': 'FINISHED',
                'format': 'TV',
                'nextAiringEpisode': null,
                'relations': {
                  'edges': [
                    {
                      'relationType': 'SEQUEL',
                      'node': {
                        'id': 201,
                        'type': 'ANIME',
                        'format': 'TV',
                        'status': 'NOT_YET_RELEASED',
                        'startDate': {'year': 2027, 'month': 1, 'day': null},
                        'nextAiringEpisode': null,
                      },
                    },
                    {
                      'relationType': 'SEQUEL',
                      'node': {
                        'id': 202,
                        'type': 'ANIME',
                        'format': 'ONA',
                        'status': 'NOT_YET_RELEASED',
                        'startDate': {'year': 2027, 'month': 4, 'day': 10},
                        'nextAiringEpisode': null,
                      },
                    },
                  ],
                },
              },
            },
          }),
          200,
        );
      });
      addTearDown(client.close);

      final release = await upcomingRelease(
        Catalog(client),
        anime,
        now: now,
        reminderHour: 18,
      );
      expect(release, isNotNull);
      expect(release!.targetId, 'anilist:202');
      expect(release.episode, 'Nova temporada');
      expect(release.at, DateTime(2027, 4, 10, 18));
      expect(release.exactTime, isFalse);
    });

    test('deduplicates sequel when multiple seasons are in library and respects dropped sequel', () async {
      final s1 = MediaEntry(
        id: 'anilist:113415',
        title: 'Jujutsu Kaisen',
        kind: MediaKind.anime,
        status: MediaStatus.completed,
      );
      final s2 = MediaEntry(
        id: 'anilist:145064',
        title: 'Jujutsu Kaisen 2',
        kind: MediaKind.anime,
        status: MediaStatus.completed,
      );
      final futureAir = now.add(const Duration(days: 10)).toUtc();
      final client = MockClient((request) async {
        final vars =
            (jsonDecode(request.body) as Map)['variables']
                as Map<String, dynamic>;
        final id = vars['id'] as int;
        if (id == 113415) {
          return http.Response(
            jsonEncode({
              'data': {
                'Media': {
                  'id': 113415,
                  'status': 'FINISHED',
                  'format': 'TV',
                  'nextAiringEpisode': null,
                  'relations': {
                    'edges': [
                      {
                        'relationType': 'SEQUEL',
                        'node': {
                          'id': 145064,
                          'type': 'ANIME',
                          'format': 'TV',
                          'status': 'FINISHED',
                          'nextAiringEpisode': null,
                          'relations': {
                            'edges': [
                              {
                                'relationType': 'SEQUEL',
                                'node': {
                                  'id': 172463,
                                  'type': 'ANIME',
                                  'format': 'TV',
                                  'status': 'RELEASING',
                                  'nextAiringEpisode': {
                                    'episode': 1,
                                    'airingAt':
                                        futureAir.millisecondsSinceEpoch ~/
                                        1000,
                                  },
                                },
                              },
                            ],
                          },
                        },
                      },
                    ],
                  },
                },
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'data': {
              'Media': {
                'id': 145064,
                'status': 'FINISHED',
                'format': 'TV',
                'nextAiringEpisode': null,
                'relations': {
                  'edges': [
                    {
                      'relationType': 'SEQUEL',
                      'node': {
                        'id': 172463,
                        'type': 'ANIME',
                        'format': 'TV',
                        'status': 'RELEASING',
                        'nextAiringEpisode': {
                          'episode': 1,
                          'airingAt': futureAir.millisecondsSinceEpoch ~/ 1000,
                        },
                      },
                    },
                  ],
                },
              },
            },
          }),
          200,
        );
      });
      addTearDown(client.close);

      // S1 + S2 both completed -> only S2 emits S3 (no duplicate alert).
      final both = await fetchReleases(
        client,
        [s1, s2],
        now: now,
        tmdb: '',
        reminderHour: 18,
      );
      expect(both, hasLength(1));
      expect(both.single.entryId, s2.id);
      expect(both.single.targetId, 'anilist:172463');

      // If S3 is already in library and dropped, neither S1 nor S2 resurfaces it.
      final s3Dropped = MediaEntry(
        id: 'anilist:172463',
        title: 'Jujutsu Kaisen 3',
        kind: MediaKind.anime,
        status: MediaStatus.dropped,
      );
      final suppressed = await fetchReleases(
        client,
        [s1, s2, s3Dropped],
        now: now,
        tmdb: '',
        reminderHour: 18,
      );
      expect(suppressed, isEmpty);
    });

    test('spaced refresh skips completed network calls while preserving cached future releases', () async {
      final completed = MediaEntry(
        id: 'tmdb:tv:50',
        title: 'Série Concluída',
        kind: MediaKind.series,
        status: MediaStatus.completed,
      );
      final cached = EpisodeRelease(
        entryId: completed.id,
        title: completed.title,
        episode: 'T3 · E1',
        at: now.add(const Duration(days: 5)),
        exactTime: false,
      );
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      addTearDown(client.close);

      final result = await fetchReleases(
        client,
        [completed],
        now: now,
        tmdb: 'key',
        reminderHour: 18,
        previous: [cached],
        includeCompleted: false,
      );
      expect(calls, 0);
      expect(result.single.key, cached.key);
    });

    for (final (label, width, scale) in [
      ('320 dp with enlarged text', 320.0, 2.0),
      ('desktop 1280 dp', 1280.0, 1.0),
    ]) {
      testWidgets(
        'ReleaseCalendarPage shows completed work only when it has a verified date ($label)',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = Size(width, 900);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final future = DateTime.now().add(const Duration(days: 5));
          final completedWithDate = MediaEntry(
            id: 'anilist:145064',
            title: 'Jujutsu Kaisen 2',
            kind: MediaKind.anime,
            status: MediaStatus.completed,
          );
          final completedWithoutDate = MediaEntry(
            id: 'tmdb:tv:777',
            title: 'Série Encerrada',
            kind: MediaKind.series,
            status: MediaStatus.completed,
          );
          SharedPreferences.setMockInitialValues({
            'release_calendar': jsonEncode([
              EpisodeRelease(
                entryId: completedWithDate.id,
                title: completedWithDate.title,
                episode: 'Nova temporada · Episódio 1',
                at: future,
                exactTime: true,
                targetId: 'anilist:172463',
              ).toJson(),
            ]),
          });
          final prefs = await SharedPreferences.getInstance();
          final controller = ReleaseCalendarController(prefs)..restore();
          addTearDown(controller.dispose);

          await tester.pumpWidget(
            MaterialApp(
              home: ReleaseCalendarPage(
                controller: controller,
                entries: [completedWithDate, completedWithoutDate],
                onOpen: (_) async {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.scrollUntilVisible(
            find.text('Jujutsu Kaisen 2'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();

          expect(find.text('Jujutsu Kaisen 2'), findsOneWidget);
          expect(find.text('Série Encerrada'), findsNothing);
          expect(find.text('Sem data confirmada'), findsNothing);
          expect(tester.takeException(), isNull);

          // Mute completed work from calendar without changing its status.
          await tester.ensureVisible(find.byTooltip('Desativar aviso'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Desativar aviso'));
          await tester.pumpAndSettle();
          expect(controller.muted, contains(completedWithDate.id));
          expect(completedWithDate.status, MediaStatus.completed);
        },
      );
    }
  });
}

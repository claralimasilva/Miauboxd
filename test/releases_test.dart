import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/releases.dart';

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
    entry.status = MediaStatus.completed;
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

  test(
    'provider failure keeps future cached date but inactive entries are excluded',
    () async {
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
    },
  );
}

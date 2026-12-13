import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/episode_list.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';

void main() {
  MediaEntry series({int progress = 0}) => MediaEntry(
    id: 'tvmaze:42',
    title: 'Series',
    kind: MediaKind.series,
    total: 5,
    progress: progress,
    status: MediaStatus.active,
  );

  test(
    'nonconsecutive episodes identify first unwatched and avoid duplicates',
    () {
      final entry = series();
      final date = DateTime.utc(2026, 12, 12);
      entry.setEpisodeWatched(3, true, at: date);
      entry.setEpisodeWatched(3, true, at: date);
      expect(entry.progress, 1);
      expect(entry.nextUnwatched, 1);
      expect(entry.history.length, 1);
      entry.recordActivity(date);
      expect(entry.nextUnwatched, 2);
      expect(entry.history.last.episode, 1);
      entry.setEpisodeWatched(1, false);
      expect(entry.nextUnwatched, 1);
      expect(entry.progress, 1);
      final restored = LibraryBackup.decode(
        LibraryBackup.encode([entry]),
      ).single;
      expect(restored.watchedEpisodes, {3});
      expect(restored.history.length, 2);
    },
  );

  test(
    'legacy entries migrate without fabricated dates; rewatch preserves dates',
    () {
      final json = series(progress: 2).toJson()..remove('watchedEpisodes');
      final entry = MediaEntry.fromJson(json);
      expect(entry.watchedEpisodes, {1, 2});
      expect(entry.history, isEmpty);
      final date = DateTime.utc(2026, 12, 12);
      entry.recordActivity(date);
      entry.markEpisodes([4, 5]);
      expect(entry.status, MediaStatus.completed);
      expect(entry.history.length, 1);
      entry.startRewatch();
      expect(entry.status, MediaStatus.active);
      expect(entry.progress, 0);
      expect(entry.history.single.at, date);
      entry.recordActivity(date);
      expect(entry.history.length, 2);
    },
  );

  test(
    'TVmaze episode metadata retains season and absolute position',
    () async {
      final catalog = Catalog(
        MockClient((request) async {
          expect(request.url.path, '/shows/42/episodes');
          return http.Response(
            jsonEncode([
              {'season': 1, 'number': 1, 'name': 'First', 'runtime': 40},
              {
                'season': 2,
                'number': 1,
                'name': 'Second',
                'summary': '<p>Plot</p>',
                'airdate': '2026-01-01',
              },
            ]),
            200,
          );
        }),
      );
      final rows = await loadEpisodes(catalog, series());
      expect(rows.last.absolute, 2);
      expect(rows.last.season, 2);
      expect(rows.last.number, 1);
      expect(rows.last.synopsis, 'Plot');
      expect(rows.first.minutes, 40);
    },
  );

  test('anime keeps known episode numbers when provider fails', () async {
    final entry = MediaEntry(
      id: 'mal:42',
      title: 'Anime',
      kind: MediaKind.anime,
      total: 12,
      progress: 3,
    );
    final catalog = Catalog(
      MockClient((request) async => http.Response('unavailable', 503)),
    );
    final rows = await loadEpisodes(catalog, entry);
    expect(rows.length, 12);
    expect(rows.first.absolute, 1);
    expect(rows.last.absolute, 12);
    expect(entry.progress, 3);
  });

  test(
    'anime keeps successful pages and fills gaps after rate limit',
    () async {
      final entry = MediaEntry(
        id: 'mal:42',
        title: 'Anime',
        kind: MediaKind.anime,
        total: 4,
      );
      final catalog = Catalog(
        MockClient((request) async {
          if (request.url.queryParameters['page'] == '2') {
            return http.Response('limited', 429);
          }
          return http.Response(
            jsonEncode({
              'data': [
                {'mal_id': 1, 'title': 'First'},
                {'mal_id': 3, 'title': 'Third'},
              ],
              'pagination': {'has_next_page': true},
            }),
            200,
          );
        }),
      );
      final rows = await loadEpisodes(catalog, entry);
      expect(rows.map((row) => row.absolute), [1, 2, 3, 4]);
      expect(rows.first.title, 'First');
      expect(rows[2].title, 'Third');
    },
  );
  test('AniList without MAL uses known count without Jikan', () async {
    final entry = MediaEntry(
      id: 'anilist:42',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    final catalog = Catalog(
      MockClient((request) async {
        expect(request.url.host, 'graphql.anilist.co');
        return http.Response(
          jsonEncode({
            'data': {
              'Media': {'idMal': null, 'episodes': 12},
            },
          }),
          200,
        );
      }),
    );
    final rows = await loadEpisodes(catalog, entry);
    expect(rows.length, 12);
    expect(rows.last.absolute, 12);
  });
}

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
}

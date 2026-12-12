import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';
import 'package:miauboxd/statistics.dart';

void main() {
  test(
    'period statistics count unique works, rewatches and known durations',
    () {
      final date = DateTime(2026, 12, 12, 12);
      final series = MediaEntry(
        id: 'series',
        title: 'Series',
        kind: MediaKind.series,
        total: 5,
        rating: 4.5,
        history: [
          ActivityRecord(date, 1, 'Episódio 1 assistido', minutes: 40),
          ActivityRecord(date, 1, 'Episódio 1 assistido', minutes: 40),
          ActivityRecord(
            date.add(const Duration(days: 1)),
            1,
            'Episódio 1 assistido',
            minutes: 40,
          ),
          ActivityRecord(DateTime(2026, 11, 1), 2, 'Episódio 2 assistido'),
        ],
      );
      final game = MediaEntry(
        id: 'game',
        title: 'Game',
        kind: MediaKind.game,
        rating: 5,
        history: [
          ActivityRecord(date, null, 'Jogou', minutes: 90),
          ActivityRecord(date.add(const Duration(hours: 1)), null, 'Jogou'),
        ],
      );
      final stats = LibraryStatistics([series, game], 2026, month: 12);
      expect(stats.activities, 4);
      expect(stats.totalWorks, 2);
      expect(stats.episodes, 2);
      expect(stats.watchedMinutes, 80);
      expect(stats.playedMinutes, 90);
      expect(stats.unknownDuration, 1);
      expect(stats.ranked.first.id, 'game');
      expect(LibraryStatistics([series, game], 2026).activities, 5);
    },
  );

  test('new data survives backup while legacy data remains readable', () {
    final entry = MediaEntry(
      id: 'anime',
      title: 'Anime',
      kind: MediaKind.anime,
      favorite: true,
      subRatings: {'episode:1': 4.5, 'season:1': 5},
      subReviews: {'episode:1': 'Resenha'},
    );
    entry.setEpisodeWatched(1, true, at: DateTime(2026, 12, 12), minutes: 24);
    final restored = LibraryBackup.decode(LibraryBackup.encode([entry])).single;
    expect(restored.favorite, isTrue);
    expect(restored.subRatings['episode:1'], 4.5);
    expect(restored.subReviews['episode:1'], 'Resenha');
    expect(restored.history.single.minutes, 24);
    final json = entry.toJson()
      ..remove('favorite')
      ..remove('subRatings')
      ..remove('subReviews');
    final legacy = MediaEntry.fromJson(json);
    expect(legacy.favorite, isFalse);
    expect(legacy.subRatings, isEmpty);
  });

  test(
    'undated bulk progress is excluded rather than assigned false dates',
    () {
      final entry = MediaEntry(
        id: 'series',
        title: 'Series',
        kind: MediaKind.series,
        total: 3,
      );
      entry.markEpisodes([1, 2, 3]);
      expect(entry.progress, 3);
      expect(LibraryStatistics([entry], 2026).activities, 0);
    },
  );
}

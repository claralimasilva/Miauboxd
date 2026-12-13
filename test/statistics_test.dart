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
  test('API playtime uses observed deltas without mixing manual sessions', () {
    final game = MediaEntry(
      id: 'steam:1',
      title: 'Game',
      kind: MediaKind.game,
      steamAppId: 1,
      steamMinutes: 600,
      history: [
        ActivityRecord(DateTime(2027, 1, 5), null, 'Jogou', minutes: 30),
      ],
    );
    game.capturePlaytime(DateTime(2026, 12, 31, 12));
    game.steamMinutes = 660;
    game.capturePlaytime(DateTime(2027, 1, 1, 12));
    game.steamMinutes = 780;
    game.capturePlaytime(DateTime(2027, 1, 5, 12));
    game.capturePlaytime(DateTime(2027, 1, 5, 13));
    final stats = LibraryStatistics([game], 2027, month: 1);
    expect(stats.syncedPlayedMinutes, 120);
    expect(stats.unallocatedMinutes, 60);
    expect(stats.playedMinutes, 30);
    expect(stats.syncedByPlatform['Steam'], 120);
    final restored = LibraryBackup.decode(LibraryBackup.encode([game])).single;
    expect(restored.playtimeSnapshots.length, 3);
    restored.history.clear();
    expect(LibraryStatistics([restored], 2027).playedMinutes, 0);
    expect(LibraryStatistics([restored], 2027).syncedPlayedMinutes, 120);
    restored.steamMinutes = 10;
    restored.capturePlaytime(DateTime(2027, 1, 6));
    expect(LibraryStatistics([restored], 2027).syncedPlayedMinutes, 120);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_index.dart';
import 'package:miauboxd/statistics.dart';

void main() {
  test('history reflects same-length edits without rebuilding index', () {
    final original = ActivityRecord(DateTime.utc(2026, 1, 1), null, 'Old');
    final changed = ActivityRecord(DateTime.utc(2026, 1, 2), null, 'New');
    final film = MediaEntry(
      id: 'film',
      title: 'Film',
      kind: MediaKind.film,
      history: [original],
    );
    final index = LibraryIndex([film]);
    expect(index.history(index.entries).single.record, same(original));
    film.history[0] = changed;
    expect(index.matches([film]), isTrue);
    expect(index.history(index.entries).single.record, same(changed));
  });

  test('index preserves order and combines status, category and favorites', () {
    final film = MediaEntry(
      id: '1',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.active,
      favorite: true,
    );
    final anime = MediaEntry(
      id: '2',
      title: 'Anime',
      kind: MediaKind.anime,
      status: MediaStatus.active,
      favoriteEpisodes: {1},
    );
    final game = MediaEntry(id: '3', title: 'Game', kind: MediaKind.game);
    final index = LibraryIndex([film, anime, game]);
    expect(index.candidates(status: MediaStatus.active), [film, anime]);
    expect(index.candidates(kinds: {MediaKind.anime}), [anime]);
    expect(index.candidates(favorite: true), [film]);
    expect(index.episodeFavorites, [anime]);
    expect(index.byId['3'], same(game));
  });

  test(
    'Home includes planned films but not other planned or completed works',
    () {
      MediaEntry entry(String id, MediaKind kind, MediaStatus status) =>
          MediaEntry(id: id, title: id, kind: kind, status: status);

      final plannedFilm = entry('film', MediaKind.film, MediaStatus.planned);
      final activeFilm = entry('active', MediaKind.film, MediaStatus.active);
      final plannedSeries = entry(
        'series',
        MediaKind.series,
        MediaStatus.planned,
      );
      final activeSeries = entry(
        'watching',
        MediaKind.series,
        MediaStatus.active,
      );
      final watched = entry('done', MediaKind.film, MediaStatus.completed);
      final index = LibraryIndex([
        activeSeries,
        activeFilm,
        plannedSeries,
        plannedFilm,
        watched,
      ]);

      expect(index.homeCandidates(), [plannedFilm, activeSeries, activeFilm]);
      expect(index.homeCandidates(kinds: {MediaKind.film}), [
        plannedFilm,
        activeFilm,
      ]);
      expect(index.homeCandidates(kinds: {MediaKind.series}), [activeSeries]);
      expect(index.candidates(status: MediaStatus.planned), [
        plannedSeries,
        plannedFilm,
      ]);
    },
  );

  test('history count and sorted records include all matching entries', () {
    final older = ActivityRecord(DateTime(2026, 1, 1), null, 'Watched');
    final newer = ActivityRecord(DateTime(2026, 2, 1), null, 'Watched');
    final film = MediaEntry(
      id: '1',
      title: 'Film',
      kind: MediaKind.film,
      history: [older, newer],
    );
    final index = LibraryIndex([film]);
    expect(index.historyCount(index.entries), 2);
    expect(index.history(index.entries).map((row) => row.record), [
      newer,
      older,
    ]);
  });

  test('Home excludes planned comics and books while Lista keeps both', () {
    final comic = MediaEntry(
      id: 'anilist:manga:101',
      title: 'Comic',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      platforms: ['Manhwa'],
    );
    final book = MediaEntry(
      id: 'book',
      title: 'Book',
      kind: MediaKind.book,
      status: MediaStatus.planned,
    );
    final active = MediaEntry(
      id: 'custom:active-comic',
      title: 'Active comic',
      kind: MediaKind.book,
      status: MediaStatus.active,
      platforms: ['HQ'],
    );
    final index = LibraryIndex([book, comic, active]);
    expect(index.homeCandidates(), [active]);
    expect(index.homeCandidates(kinds: {MediaKind.book}), [active]);
    expect(index.homeCandidates(kinds: {MediaKind.film}), isEmpty);
    expect(index.candidates(status: MediaStatus.planned), [book, comic]);
  });

  test(
    'statistics snapshot preserves ratings and history without personal fields',
    () {
      final film = MediaEntry(
        id: '1',
        title: 'Film',
        kind: MediaKind.film,
        rating: 4,
        review: 'Personal',
        history: [
          ActivityRecord(DateTime(2026, 1, 1), null, 'Watched', minutes: 100),
        ],
      );
      final cache = StatisticsCache([film]);
      film.rating = 1;
      film.history.clear();
      final result = cache.forPeriod(2026, month: 1);
      expect(result.watchedMinutes, 100);
      expect(result.ranked.single.rating, 4);
      expect(result.ranked.single.review, isEmpty);
    },
  );

  test(
    'platform buckets and revision checks follow replacements and mutations',
    () {
      final steam = MediaEntry(
        id: 'steam:42',
        title: 'Steam',
        kind: MediaKind.game,
        steamAppId: 42,
      );
      final ps = MediaEntry(
        id: 'psn:1',
        title: 'PS',
        kind: MediaKind.game,
        source: 'PlayStation',
      );
      final manual = MediaEntry(
        id: 'custom',
        title: 'Manual',
        kind: MediaKind.game,
      );
      final entries = [steam, ps, manual];
      final index = LibraryIndex(entries);
      expect(index.candidates(platform: GamePlatformFilter.steam), [steam]);
      expect(index.candidates(platform: GamePlatformFilter.playstation), [ps]);
      expect(index.candidates(platform: GamePlatformFilter.unlinked), [manual]);
      expect(index.matches(entries), isTrue);
      manual.favorite = true;
      expect(index.matches(entries), isFalse);
      final updated = LibraryIndex(entries);
      entries[0] = MediaEntry.fromJson(steam.toJson());
      expect(updated.matches(entries), isFalse);
    },
  );

  test(
    'annual and monthly aggregation match individual period calculations',
    () {
      final film = MediaEntry(
        id: 'film',
        title: 'Film',
        kind: MediaKind.film,
        rating: 5,
        history: [
          ActivityRecord(DateTime(2026, 1, 1), null, 'Watched', minutes: 90),
          ActivityRecord(DateTime(2026, 2, 1), null, 'Watched', minutes: 90),
        ],
      );
      final game = MediaEntry(
        id: 'game',
        title: 'Game',
        kind: MediaKind.game,
        rating: 4,
        playtimeSnapshots: [
          PlaytimeSnapshot('steam:42', DateTime(2025, 12, 30), 10),
          PlaytimeSnapshot('steam:42', DateTime(2026, 1, 1), 20),
          PlaytimeSnapshot('steam:42', DateTime(2026, 1, 2), 40),
          PlaytimeSnapshot('steam:42', DateTime(2026, 2, 1), 80),
        ],
      );
      final entries = [film, game];
      final cache = StatisticsCache(entries);
      for (final month in <int?>[null, 1, 2, 3]) {
        final expected = LibraryStatistics(entries, 2026, month: month);
        final actual = cache.forPeriod(2026, month: month);
        expect(actual.activities, expected.activities);
        expect(actual.works, expected.works);
        expect(actual.frequency, expected.frequency);
        expect(actual.watchedMinutes, expected.watchedMinutes);
        expect(actual.syncedPlayedMinutes, expected.syncedPlayedMinutes);
        expect(actual.unallocatedMinutes, expected.unallocatedMinutes);
        expect(actual.syncedGames, expected.syncedGames);
        expect(
          actual.ranked.map((entry) => entry.id),
          expected.ranked.map((entry) => entry.id),
        );
      }
      expect(cache.forPeriod(2026).syncedPlayedMinutes, 60);
      expect(cache.forPeriod(2026, month: 2).unallocatedMinutes, 40);
    },
  );
}

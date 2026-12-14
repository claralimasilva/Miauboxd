import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_index.dart';
import 'package:miauboxd/statistics.dart';

void main() {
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
}

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_query.dart';

void main() {
  test('duration filters only audiovisual categories', () {
    for (final kind in [MediaKind.film, MediaKind.series, MediaKind.anime]) {
      expect(libraryBrowserSupportsDuration(kind), isTrue);
    }
    for (final kind in [null, MediaKind.book, MediaKind.game]) {
      expect(libraryBrowserSupportsDuration(kind), isFalse);
    }
  });

  test('status filter and category validity', () {
    final unread = MediaEntry(id: 'a', title: 'A', kind: MediaKind.book);
    final read = MediaEntry(
      id: 'b',
      title: 'B',
      kind: MediaKind.book,
      status: MediaStatus.completed,
    );
    expect(queryLibrary([unread, read], status: MediaStatus.completed), [read]);
    expect(
      libraryBrowserStatuses(MediaKind.book),
      isNot(contains(MediaStatus.notGame)),
    );
    expect(
      libraryBrowserStatuses(MediaKind.game),
      contains(MediaStatus.notGame),
    );
  });

  test(
    'activity sort combines history and platform timestamps deterministically',
    () {
      final older = MediaEntry(
        id: 'older',
        title: 'Z',
        kind: MediaKind.game,
        steamLastPlayed: DateTime.utc(2026, 1, 2),
      );
      final newest = MediaEntry(
        id: 'newest',
        title: 'A',
        kind: MediaKind.game,
        history: [ActivityRecord(DateTime.utc(2026, 1, 1), null, 'Play')],
        playStation: {
          'ps': PlayStationGame(
            id: 'ps',
            platform: 'PS5',
            lastPlayed: DateTime.utc(2026, 1, 3),
          ),
        },
      );
      final tie = MediaEntry(
        id: 'tie',
        title: 'a',
        kind: MediaKind.film,
        history: [ActivityRecord(DateTime.utc(2026, 1, 3), null, 'Watched')],
      );
      final empty = MediaEntry(id: 'empty', title: 'A', kind: MediaKind.film);
      expect(lastLibraryActivity(newest), DateTime.utc(2026, 1, 3));
      expect(
        queryLibrary([empty, tie, older, newest], sort: LibrarySort.activity),
        [newest, tie, older, empty],
      );
      older.history.add(ActivityRecord(DateTime.utc(2026, 1, 4), null, 'Play'));
      expect(queryLibrary([newest, older], sort: LibrarySort.activity), [
        older,
        newest,
      ]);
    },
  );

  test('search combines metadata filters and excludes unknown durations', () {
    final a = MediaEntry(
      id: 'a',
      title: 'Alpha',
      kind: MediaKind.film,
      genres: ['Drama'],
      releaseYear: '2024',
      rating: 4,
      runtimeMinutes: 90,
    );
    final b = MediaEntry(
      id: 'b',
      title: 'Alpha 2',
      kind: MediaKind.film,
      genres: ['Drama'],
      releaseYear: '2024',
      rating: 5,
    );
    expect(
      queryLibrary(
        [b, a],
        query: ' ALPHA ',
        genre: 'Drama',
        year: '2024',
        minimumRating: 4,
        maximumMinutes: 100,
      ),
      [a],
    );
    expect(queryLibrary([a, b], sort: LibrarySort.rating), [b, a]);
  });
  test('progress sorting handles missing totals and completed works', () {
    final a = MediaEntry(
      id: 'a',
      title: 'A',
      kind: MediaKind.series,
      total: 4,
      progress: 2,
    );
    final b = MediaEntry(
      id: 'b',
      title: 'B',
      kind: MediaKind.film,
      status: MediaStatus.completed,
    );
    final c = MediaEntry(id: 'c', title: 'C', kind: MediaKind.game);
    expect(queryLibrary([c, a, b], sort: LibrarySort.progress), [b, a, c]);
  });
}

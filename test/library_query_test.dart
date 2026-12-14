import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_query.dart';

void main() {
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

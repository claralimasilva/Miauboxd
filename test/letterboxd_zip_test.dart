import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/letterboxd_zip.dart';
import 'package:miauboxd/library.dart';

List<int> zip(Map<String, String> files) {
  final archive = Archive();
  for (final file in files.entries) {
    archive.addFile(ArchiveFile.string(file.key, file.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  const headers = 'Name,Year,Letterboxd URI,Rating,Review,Watched Date\n';
  const film = 'Film,2020,https://boxd.it/a';
  test(
    'ZIP combines watched list ratings reviews and diary without duplication',
    () {
      final preview = decodeLetterboxdZip(
        zip({
          'watchlist.csv':
              '$headers$film,,,\nOther,2021,https://boxd.it/b,,,\n',
          'watched.csv': '$headers$film,,,\n',
          'diary.csv':
              '${headers}Film,2020,https://boxd.it/log1,3,,2026-01-01\nFilm,2020,https://boxd.it/log2,4,,2026-02-01\n',
          'reviews.csv':
              '${headers}Film,2020,https://boxd.it/log1,4,Old,2026-01-01\nFilm,2020,https://boxd.it/log2,4.5,New,2026-02-01\n',
          'ratings.csv': '$headers$film,5,,\n',
          'deleted/diary.csv':
              '$headers Deleted,2022,https://boxd.it/c,,,2026-01-01\n',
          '../watched.csv':
              '$headers Other deleted,2022,https://boxd.it/d,,,\n',
        }),
      );
      expect(preview.entries, hasLength(2));
      final watched = preview.entries.firstWhere((e) => e.title == 'Film');
      expect(watched.status, MediaStatus.completed);
      expect(watched.rating, 5);
      expect(watched.review, 'New');
      expect(watched.history, hasLength(2));
      expect(
        preview.entries.firstWhere((e) => e.title == 'Other').status,
        MediaStatus.planned,
      );
    },
  );

  test('diary-only export groups separate logs of the same film', () {
    final preview = decodeLetterboxdZip(
      zip({
        'diary.csv':
            '${headers}Film,2020,https://boxd.it/log1,3,,2026-01-01\nFilm,2020,https://boxd.it/log2,4,,2026-02-01\n',
      }),
    );
    expect(preview.entries.single.history, hasLength(2));
    expect(preview.entries.single.sourceUrl, isEmpty);
  });

  test('ZIP rejects unknown files and malformed archives', () {
    expect(
      () => decodeLetterboxdZip(zip({'profile.csv': 'name\nx'})),
      throwsFormatException,
    );
    expect(() => decodeLetterboxdZip([1, 2, 3, 4]), throwsFormatException);
    expect(
      () => decodeLetterboxdZip(zip({'diary.csv': 'wrong\nheader'})),
      throwsFormatException,
    );
  });

  test('ZIP rejects a large expanded entry', () {
    final large = List.filled(10 * 1024 * 1024 + 1, 'a').join();
    expect(
      () => decodeLetterboxdZip(zip({'watched.csv': large})),
      throwsFormatException,
    );
  });
}

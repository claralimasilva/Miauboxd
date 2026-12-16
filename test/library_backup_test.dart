import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';

void main() {
  final entry = MediaEntry(
    id: '1',
    title: 'Anime',
    kind: MediaKind.anime,
    total: 12,
    progress: 3,
    rating: 4.5,
    review: 'Review',
  );
  test('backup roundtrip preserves progress and rating', () {
    final restored = LibraryBackup.decode(LibraryBackup.encode([entry])).single;
    expect(restored.toJson(), entry.toJson());
  });
  test('merge preserves current record and imports unique entries', () {
    final other = MediaEntry(id: '2', title: 'Film', kind: MediaKind.film);
    final old = MediaEntry(id: '1', title: 'Old', kind: MediaKind.anime);
    final merged = LibraryBackup.merge([entry], [old, other]);
    expect(merged.length, 2);
    expect(merged.first.title, 'Anime');
  });
  test('invalid and duplicate backups are rejected', () {
    expect(() => LibraryBackup.decode('{}'), throwsFormatException);
    expect(
      () => LibraryBackup.decode(LibraryBackup.encode([entry, entry])),
      throwsFormatException,
    );
  });
  test('incomplete records fail with a format exception', () {
    expect(
      () => LibraryBackup.decode(
        '{"format":"miauboxd-library","version":1,"entries":[{"id":"x"}]}',
      ),
      throwsFormatException,
    );
  });
  test('untrusted progress is bounded before constructing episodes', () {
    final invalid = entry.toJson()
      ..['progress'] = 1000000000
      ..['total'] = 0
      ..remove('watchedEpisodes');
    final raw = jsonEncode({
      'format': 'miauboxd-library',
      'version': 1,
      'entries': [invalid],
    });
    expect(() => LibraryBackup.decode(raw), throwsFormatException);
    expect(() => LibraryBackup.decodeEntry(invalid), throwsFormatException);
  });

  test('shared record validator rejects inconsistent episode progress', () {
    final invalid = entry.toJson()..['watchedEpisodes'] = [1];
    expect(() => LibraryBackup.decodeEntry(invalid), throwsFormatException);
  });

  test('credentials are excluded unless explicitly requested', () {
    final raw = LibraryBackup.encode([entry]);
    expect(LibraryBackup.decodeCredentials(raw), isEmpty);
    final included = LibraryBackup.encode(
      [entry],
      credentials: {'tmdb': 'example', 'unknown': 'ignored'},
    );
    expect(LibraryBackup.decodeCredentials(included), {'tmdb': 'example'});
  });
}

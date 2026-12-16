import 'dart:convert';

import 'package:archive/archive.dart';

import 'library.dart';
import 'portable_library.dart';

const _maxBytes = 10 * 1024 * 1024;
const _maxTotal = 30 * 1024 * 1024;
const _maxFiles = 2000;
const _maxRows = 30000;

ImportPreview decodeLetterboxdZip(List<int> bytes) {
  if (bytes.length > _maxBytes ||
      bytes.length < 4 ||
      bytes[0] != 0x50 ||
      bytes[1] != 0x4b) {
    throw const FormatException('ZIP inválido ou muito grande.');
  }
  const names = [
    'watchlist.csv',
    'watched.csv',
    'diary.csv',
    'reviews.csv',
    'ratings.csv',
  ];
  final csv = <String, String>{};
  var total = 0;
  var count = 0;
  try {
    ZipDecoder().decodeBytes(
      bytes,
      throwOnError: true,
      callback: (file) {
        count++;
        total += file.size;
        if (count > _maxFiles ||
            file.size < 0 ||
            file.size > _maxBytes ||
            total > _maxTotal) {
          throw const FormatException('ZIP excede os limites de importação.');
        }
        final name = file.name.toLowerCase();
        if (!names.contains(name)) return;
        if (!file.isFile || file.isSymbolicLink || csv.containsKey(name)) {
          throw const FormatException('Entrada ZIP inválida ou duplicada.');
        }
        final content = file.readBytes();
        if (content == null ||
            content.length != file.size ||
            getCrc32(content) != file.crc32) {
          throw const FormatException('CSV corrompido no ZIP.');
        }
        csv[name] = utf8.decode(content);
      },
    );
  } catch (_) {
    throw const FormatException('ZIP inválido, corrompido ou muito grande.');
  }
  if (csv.isEmpty) {
    throw const FormatException('Nenhum CSV Letterboxd reconhecido.');
  }

  final movies = <String, _FilmImport>{};
  var skipped = 0;
  var rows = 0;
  final byTitle = <String, Set<String>>{};
  final pending = <(String, MediaEntry)>[];
  for (final name in names) {
    final raw = csv[name];
    if (raw == null) continue;
    final decoded = decodePortableLibrary(
      raw,
      ImportFormat.letterboxd,
      letterboxdList: name == 'watchlist.csv' ? 'watchlist' : 'watched',
    );
    rows += decoded.entries.length + decoded.skipped;
    if (rows > _maxRows) {
      throw const FormatException('ZIP contém registros demais.');
    }
    skipped += decoded.skipped;
    for (final entry in decoded.entries) {
      pending.add((name, entry));
      if (!_isLog(name) &&
          entry.sourceUrl.isNotEmpty &&
          entry.releaseYear.isNotEmpty) {
        final key = _titleKey(entry);
        byTitle.putIfAbsent(key, () => {}).add(entry.id);
      }
    }
  }
  for (final (name, entry) in pending) {
    final candidates = byTitle[_titleKey(entry)];
    // Diary/review short links identify log entries, not the movie itself.
    final isLog = _isLog(name);
    final needsMatch = isLog || entry.sourceUrl.isEmpty;
    if (needsMatch && candidates != null && candidates.length > 1) {
      skipped++;
      continue;
    }
    final key = needsMatch && candidates != null && candidates.length == 1
        ? candidates.single
        : isLog && entry.releaseYear.isNotEmpty
        ? 'letterboxd:film:${Uri.encodeComponent(_titleKey(entry))}'
        : entry.id;
    final normalized = isLog
        ? MediaEntry.fromJson(
            entry.toJson()
              ..['id'] = key
              ..['sourceUrl'] = '',
          )
        : entry;
    movies
        .putIfAbsent(key, () => _FilmImport(normalized))
        .add(name, normalized);
  }
  return ImportPreview(
    movies.values.map((movie) => movie.build()).toList(),
    skipped,
  );
}

bool _isLog(String name) => name == 'diary.csv' || name == 'reviews.csv';

String _titleKey(MediaEntry entry) {
  final title = entry.title.trim().toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  return '$title|${entry.releaseYear}';
}

class _FilmImport {
  _FilmImport(this.first);
  MediaEntry first;
  bool watched = false;
  double rating = 0;
  String review = '';
  DateTime? reviewDate;
  final diary = <DateTime, List<ActivityRecord>>{};
  final reviewHistory = <DateTime, ActivityRecord>{};

  void add(String file, MediaEntry entry) {
    if (first.sourceUrl.isEmpty && entry.sourceUrl.isNotEmpty) first = entry;
    watched = watched || entry.status == MediaStatus.completed;
    if (entry.rating > 0) rating = entry.rating;
    final date = entry.history.firstOrNull?.at;
    if (entry.review.isNotEmpty &&
        (review.isEmpty ||
            reviewDate == null ||
            (date != null && !date.isBefore(reviewDate!)))) {
      review = entry.review;
      reviewDate = date;
    }
    for (final record in entry.history) {
      if (file == 'diary.csv') {
        diary.putIfAbsent(record.at, () => []).add(record);
      } else if (file == 'reviews.csv') {
        reviewHistory[record.at] = record;
      }
    }
  }

  MediaEntry build() {
    final history = [
      ...diary.values.expand((records) => records),
      for (final record in reviewHistory.values)
        if (!diary.containsKey(record.at)) record,
    ]..sort((a, b) => a.at.compareTo(b.at));
    return MediaEntry.fromJson(
      first.toJson()
        ..['status'] = watched ? 'completed' : 'planned'
        ..['rating'] = rating
        ..['review'] = review
        ..['history'] = history.map((record) => record.toJson()).toList(),
    );
  }
}

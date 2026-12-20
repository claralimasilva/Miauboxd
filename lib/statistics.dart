import 'library.dart';

class LibraryStatistics {
  LibraryStatistics(Iterable<MediaEntry> entries, this.year, {this.month}) {
    final seen = <String>{};
    for (final entry in entries) {
      if (entry.isSoftware || entry.isFanfic) continue;
      var included = false;
      for (final record in entry.history) {
        final date = record.at.toLocal();
        if (date.year != year || (month != null && date.month != month)) {
          continue;
        }
        if (addActivity(entry, record, date, seen)) included = true;
      }
      for (final delta in _playtimeDeltas(entry)) {
        final date = delta.after.at.toLocal();
        if (date.year != year || (month != null && date.month != month)) {
          continue;
        }
        if (_addDelta(entry, delta, seen)) included = true;
      }
      if (included) addWork(entry);
    }
    sortRanking();
  }

  LibraryStatistics._empty(this.year, this.month);

  bool addActivity(
    MediaEntry entry,
    ActivityRecord record,
    DateTime date,
    Set<String> seen,
  ) {
    if (entry.isFanfic) return false;
    final key =
        '${entry.id}|${record.at.toUtc().toIso8601String()}|${record.episode}|${record.label}';
    if (!seen.add(key)) return false;
    if (entry.kind == MediaKind.book && record.label == 'Livro lido') {
      _completedBooks.add(entry.id);
    }
    activities++;
    byKind[entry.kind] = byKind[entry.kind]! + 1;
    final bucket = month == null ? date.month : date.day;
    frequency[bucket] = (frequency[bucket] ?? 0) + 1;
    if (record.episode != null && entry.episodic) episodes++;
    if (record.minutes != null && record.minutes! > 0) {
      timedActivities++;
      if (entry.kind == MediaKind.game) {
        playedMinutes += record.minutes!;
      } else if (entry.kind == MediaKind.book) {
        readingMinutes += record.minutes!;
      } else {
        watchedMinutes += record.minutes!;
      }
    }
    return true;
  }

  bool _addDelta(MediaEntry entry, _PlaytimeDelta delta, Set<String> seen) {
    final start = delta.before.at.toLocal();
    final date = delta.after.at.toLocal();
    if (start.year != date.year ||
        (month != null && start.month != date.month)) {
      unallocatedMinutes += delta.minutes;
      return false;
    }
    final key =
        '${delta.source}|${delta.before.at.toUtc().toIso8601String()}|${delta.after.at.toUtc().toIso8601String()}';
    if (!seen.add(key)) return false;
    final platform = delta.source.split(':').first;
    syncedByPlatform[platform] =
        (syncedByPlatform[platform] ?? 0) + delta.minutes;
    syncedPlayedMinutes += delta.minutes;
    syncedGames[entry.title] = (syncedGames[entry.title] ?? 0) + delta.minutes;
    return true;
  }

  void addWork(MediaEntry entry) {
    works[entry.kind] = works[entry.kind]! + 1;
    if (entry.rating > 0) ranked.add(entry);
  }

  void sortRanking() {
    ranked.sort((a, b) {
      final score = b.rating.compareTo(a.rating);
      return score != 0 ? score : a.title.compareTo(b.title);
    });
  }

  final int year;
  final int? month;
  int activities = 0;
  int episodes = 0;
  int watchedMinutes = 0;
  int playedMinutes = 0;
  int readingMinutes = 0;
  final _completedBooks = <String>{};
  int get completedBooks => _completedBooks.length;
  String get completedBooksLabel =>
      completedBooks == 1 ? '1 livro lido' : '$completedBooks livros lidos';
  int syncedPlayedMinutes = 0;
  int unallocatedMinutes = 0;
  final syncedByPlatform = <String, int>{};
  final syncedGames = <String, int>{};
  int timedActivities = 0;
  final byKind = {for (final kind in MediaKind.values) kind: 0};
  final works = {for (final kind in MediaKind.values) kind: 0};
  final frequency = <int, int>{};
  final ranked = <MediaEntry>[];

  int get totalWorks => works.values.fold(0, (a, b) => a + b);
  int get unknownDuration => activities - timedActivities;

  String get period =>
      month == null ? '$year' : '${month.toString().padLeft(2, '0')}/$year';
}

typedef _PlaytimeDelta = ({
  String source,
  PlaytimeSnapshot before,
  PlaytimeSnapshot after,
  int minutes,
});

Iterable<_PlaytimeDelta> _playtimeDeltas(MediaEntry entry) sync* {
  if (entry.kind != MediaKind.game) return;
  final grouped = <String, List<PlaytimeSnapshot>>{};
  for (final row in entry.playtimeSnapshots) {
    grouped.putIfAbsent(row.source, () => []).add(row);
  }
  for (final group in grouped.entries) {
    final rows = group.value..sort((a, b) => a.at.compareTo(b.at));
    for (var i = 1; i < rows.length; i++) {
      final before = rows[i - 1];
      final after = rows[i];
      final minutes = after.minutes - before.minutes;
      if (minutes > 0) {
        yield (
          source: group.key,
          before: before,
          after: after,
          minutes: minutes,
        );
      }
    }
  }
}

String durationLabel(int minutes) => '${minutes ~/ 60}h ${minutes % 60}min';

/// Bounded period cache for a snapshot of the library.
class StatisticsCache {
  StatisticsCache(
    Iterable<MediaEntry> entries, {
    this.limit = 12,
    Map<String, List<int>>? historyPositions,
  }) : entries = List.unmodifiable(
         entries.map(
           (entry) => MediaEntry(
             id: entry.id,
             title: entry.title,
             kind: entry.kind,
             status: entry.status,
             bookFanfic: entry.isFanfic,
             rating: entry.rating,
             history: historyPositions == null
                 ? entry.history
                 : [
                     for (final position
                         in historyPositions[entry.id] ?? const <int>[])
                       entry.history[position],
                   ],
             playtimeSnapshots: entry.playtimeSnapshots,
           ),
         ),
       );
  final List<MediaEntry> entries;
  final int limit;
  final _periods = <(int, int?), LibraryStatistics>{};
  int? _indexedYear;
  Map<int?, LibraryStatistics> _yearPeriods = {};

  void _indexYear(int year) {
    final periods = <int?, LibraryStatistics>{};
    final seen = <int?, Set<String>>{};
    LibraryStatistics stats(int? month) =>
        periods.putIfAbsent(month, () => LibraryStatistics._empty(year, month));
    Set<String> keys(int? month) => seen.putIfAbsent(month, () => <String>{});
    for (final entry in entries) {
      if (entry.isSoftware || entry.isFanfic) continue;
      final included = <int?>{};
      for (final record in entry.history) {
        final date = record.at.toLocal();
        if (date.year != year) continue;
        for (final month in <int?>[null, date.month]) {
          if (stats(month).addActivity(entry, record, date, keys(month))) {
            included.add(month);
          }
        }
      }
      for (final delta in _playtimeDeltas(entry)) {
        final date = delta.after.at.toLocal();
        if (date.year != year) continue;
        for (final month in <int?>[null, date.month]) {
          if (stats(month)._addDelta(entry, delta, keys(month))) {
            included.add(month);
          }
        }
      }
      for (final month in included) {
        stats(month).addWork(entry);
      }
    }
    for (final value in periods.values) {
      value.sortRanking();
    }
    _indexedYear = year;
    _yearPeriods = periods;
  }

  LibraryStatistics forPeriod(int year, {int? month}) {
    final key = (year, month);
    var value = _periods.remove(key);
    if (value == null) {
      if (_indexedYear != year) _indexYear(year);
      value =
          _yearPeriods.remove(month) ??
          LibraryStatistics(entries, year, month: month);
    }
    _periods[key] = value;
    while (_periods.length > limit && _periods.isNotEmpty) {
      _periods.remove(_periods.keys.first);
    }
    return value;
  }
}

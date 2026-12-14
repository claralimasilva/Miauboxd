import 'library.dart';

class LibraryStatistics {
  LibraryStatistics(Iterable<MediaEntry> entries, this.year, {this.month}) {
    final seen = <String>{};
    for (final entry in entries) {
      var included = false;
      for (final record in entry.history) {
        final date = record.at.toLocal();
        if (date.year != year || (month != null && date.month != month)) {
          continue;
        }
        final key =
            '${entry.id}|${record.at.toUtc().toIso8601String()}|${record.episode}|${record.label}';
        if (!seen.add(key)) continue;
        included = true;
        activities++;
        byKind[entry.kind] = byKind[entry.kind]! + 1;
        final bucket = month == null ? date.month : date.day;
        frequency[bucket] = (frequency[bucket] ?? 0) + 1;
        if (record.episode != null && entry.episodic) episodes++;
        if (record.minutes != null && record.minutes! > 0) {
          timedActivities++;
          if (entry.kind == MediaKind.game) {
            playedMinutes += record.minutes!;
          } else {
            watchedMinutes += record.minutes!;
          }
        }
      }
      if (entry.kind == MediaKind.game) {
        final grouped = <String, List<PlaytimeSnapshot>>{};
        for (final row in entry.playtimeSnapshots) {
          grouped.putIfAbsent(row.source, () => []).add(row);
        }
        var gameMinutes = 0;
        for (final group in grouped.entries) {
          final rows = group.value..sort((a, b) => a.at.compareTo(b.at));
          for (var i = 1; i < rows.length; i++) {
            final before = rows[i - 1];
            final after = rows[i];
            final delta = after.minutes - before.minutes;
            if (delta <= 0) continue;
            final date = after.at.toLocal();
            final start = before.at.toLocal();
            if (date.year != year || (month != null && date.month != month)) {
              continue;
            }
            if (start.year != date.year ||
                (month != null && start.month != date.month)) {
              unallocatedMinutes += delta;
              continue;
            }
            final key =
                '${group.key}|${before.at.toUtc().toIso8601String()}|${after.at.toUtc().toIso8601String()}';
            if (!seen.add(key)) continue;
            final platform = group.key.split(':').first;
            syncedByPlatform[platform] =
                (syncedByPlatform[platform] ?? 0) + delta;
            gameMinutes += delta;
          }
        }
        if (gameMinutes > 0) {
          included = true;
          syncedPlayedMinutes += gameMinutes;
          syncedGames[entry.title] =
              (syncedGames[entry.title] ?? 0) + gameMinutes;
        }
      }
      if (included) {
        works[entry.kind] = works[entry.kind]! + 1;
        if (entry.rating > 0) ranked.add(entry);
      }
    }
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

String durationLabel(int minutes) => '${minutes ~/ 60}h ${minutes % 60}min';

/// Bounded period cache for a snapshot of the library.
class StatisticsCache {
  StatisticsCache(Iterable<MediaEntry> entries, {this.limit = 12})
    : entries = List.unmodifiable(
        entries.map(
          (entry) => MediaEntry(
            id: entry.id,
            title: entry.title,
            kind: entry.kind,
            rating: entry.rating,
            history: entry.history,
            playtimeSnapshots: entry.playtimeSnapshots,
          ),
        ),
      );
  final List<MediaEntry> entries;
  final int limit;
  final _periods = <(int, int?), LibraryStatistics>{};

  LibraryStatistics forPeriod(int year, {int? month}) {
    final key = (year, month);
    final value =
        _periods.remove(key) ?? LibraryStatistics(entries, year, month: month);
    _periods[key] = value;
    while (_periods.length > limit && _periods.isNotEmpty) {
      _periods.remove(_periods.keys.first);
    }
    return value;
  }
}

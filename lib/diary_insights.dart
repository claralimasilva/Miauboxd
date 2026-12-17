import 'library.dart';

typedef DiaryEvent = ({MediaEntry entry, ActivityRecord record});

/// Calendar dates use the local timezone, with UTC day keys to avoid DST gaps.
DateTime diaryDay(DateTime date) {
  final local = date.toLocal();
  return DateTime.utc(local.year, local.month, local.day);
}

class DiaryInsights {
  DiaryInsights(Iterable<MediaEntry> entries) {
    final seen = <String>{};
    for (final entry in entries) {
      if (entry.isSoftware) continue;
      for (final record in entry.history) {
        final key =
            '${entry.id}|${record.at.toUtc().toIso8601String()}|${record.episode}|${record.label}';
        if (!seen.add(key)) continue;
        days.putIfAbsent(diaryDay(record.at), () => []).add((
          entry: entry,
          record: record,
        ));
      }
    }
  }

  final days = <DateTime, List<DiaryEvent>>{};

  int count(DateTime day) => days[day]?.length ?? 0;

  int longestStreak({DateTime? now}) {
    final today = diaryDay(now ?? DateTime.now());
    final ordered = days.keys.where((day) => !day.isAfter(today)).toList()
      ..sort();
    var best = 0;
    var run = 0;
    DateTime? previous;
    for (final day in ordered) {
      run = previous != null && day.difference(previous).inDays == 1
          ? run + 1
          : 1;
      if (run > best) best = run;
      previous = day;
    }
    return best;
  }

  int currentStreak(DateTime now) {
    var day = diaryDay(now);
    if (!days.containsKey(day)) day = day.subtract(const Duration(days: 1));
    var count = 0;
    while (days.containsKey(day)) {
      count++;
      day = day.subtract(const Duration(days: 1));
    }
    return count;
  }

  int busiestDay(int year, {int? month}) => days.entries
      .where(
        (row) =>
            row.key.year == year && (month == null || row.key.month == month),
      )
      .fold<int>(
        0,
        (best, row) => row.value.length > best ? row.value.length : best,
      );

  Map<String, int> genres(int year, {int? month}) {
    final result = <String, int>{};
    for (final day in days.entries) {
      if (day.key.year != year || (month != null && day.key.month != month)) {
        continue;
      }
      for (final event in day.value) {
        for (final genre
            in event.entry.genres
                .map((value) => value.trim())
                .where((value) => value.isNotEmpty)
                .toSet()) {
          result[genre] = (result[genre] ?? 0) + 1;
        }
      }
    }
    return Map.fromEntries(
      result.entries.toList()..sort((a, b) {
        final count = b.value.compareTo(a.value);
        return count == 0 ? a.key.compareTo(b.key) : count;
      }),
    );
  }
}

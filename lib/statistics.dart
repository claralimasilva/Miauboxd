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

import 'artist_catalog.dart';
import 'artist_statistics.dart';
import 'diary_insights.dart';
import 'miau_rewards.dart';
import 'library.dart';
import 'statistics.dart';

/// A local, date-bounded edition. No catalog or social calls.
class MiauYear {
  MiauYear(
    Iterable<MediaEntry> entries,
    this.year, {
    required DateTime now,
    Map<String, List<ArtistCredit>> credits = const {},
    Map<String, String> unlockedRewards = const {},
  }) {
    final local = now.toLocal();
    if (year < 1 || year > local.year) {
      throw ArgumentError.value(year, 'year');
    }
    // The 2026 pilot alone closes after December 28 and reveals its final
    // edition on December 30, in the device's local calendar. Subsequent
    // years use January 1 as before.
    final periodEnd = year == 2026
        ? DateTime(2026, 12, 29)
        : DateTime(year + 1);
    final revealAt = year == 2026 ? DateTime(2026, 12, 30) : periodEnd;
    partial = local.isBefore(revealAt);
    awaitingReveal = !local.isBefore(periodEnd) && partial;
    final live = local.isBefore(periodEnd);
    final cutoff = live ? local : periodEnd;
    final comparable = live || year == 2026;
    final previousCutoff = comparable
        ? DateTime(
            year - 1,
            cutoff.month,
            cutoff.day
                .clamp(1, DateTime(year - 1, cutoff.month + 1, 0).day)
                .toInt(),
            cutoff.hour,
            cutoff.minute,
            cutoff.second,
            cutoff.millisecond,
            cutoff.microsecond,
          )
        : DateTime(year);
    matchedPeriod = comparable;
    final currentEntries = _through(entries, cutoff, inclusive: live);
    final previousEntries = _through(entries, previousCutoff, inclusive: live);
    stats = LibraryStatistics(currentEntries, year);
    previous = LibraryStatistics(previousEntries, year - 1);
    final insights = DiaryInsights(currentEntries);
    final dated =
        insights.days.entries.where((row) => row.key.year == year).toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    activeDays = dated.length;
    var run = 0;
    DateTime? last;
    for (final row in dated) {
      run = last != null && row.key.difference(last).inDays == 1 ? run + 1 : 1;
      if (run > longestStreak) longestStreak = run;
      if (row.value.length > busiestDay) busiestDay = row.value.length;
      last = row.key;
    }
    genres = insights.genres(year);
    // Only recorded unlock timestamps, never current lifetime trophy totals.
    medals = [
      for (final reward in miauRewards)
        if (unlockedRewards[reward.id] case final raw?)
          if (DateTime.tryParse(raw) case final at?)
            if (at.toLocal().year == year &&
                (at.isBefore(cutoff) || (live && at.isAtSameMomentAs(cutoff))))
              reward,
    ];
    final works = uniqueCatalogWorks(
      currentEntries.where((entry) {
        if (entry.isSoftware) return false;
        return entry.history.any(
              (record) => record.at.toLocal().year == year,
            ) ||
            LibraryStatistics([entry], year).syncedPlayedMinutes > 0;
      }),
    );
    artists = ArtistStatistics.build(currentEntries, credits, year: year);
    worksByKind = {
      for (final kind in MediaKind.values)
        kind: works.where((entry) => entry.kind == kind).length,
    };
    favorites =
        works.where((entry) => entry.favorite).map((e) => e.title).toList()
          ..sort();
    final ranked = works.where((entry) => entry.rating > 0).toList()
      ..sort((a, b) {
        final score = b.rating.compareTo(a.rating);
        return score == 0 ? a.title.compareTo(b.title) : score;
      });
    topRated = ranked.take(3).map((e) => (e.title, e.rating)).toList();
    final months = stats.frequency.entries.toList()
      ..sort((a, b) {
        final count = b.value.compareTo(a.value);
        return count == 0 ? a.key.compareTo(b.key) : count;
      });
    busiestMonth = months.isEmpty ? null : months.first.key;
  }

  final int year;
  late final bool partial, awaitingReveal, matchedPeriod;
  bool get pilot => year == 2026;
  String get editionLabel => awaitingReveal
      ? 'Prévia encerrada · final em 30/12'
      : partial
      ? 'Parcial'
      : pilot
      ? 'Edição final · até 28/12'
      : 'Ano encerrado';
  late final LibraryStatistics stats;
  late final LibraryStatistics previous;
  late final ArtistStatistics artists;
  late final List<MiauReward> medals;
  late final Map<MediaKind, int> worksByKind;
  late final Map<String, int> genres;
  late final List<String> favorites;
  late final List<(String, double)> topRated;
  late final int activeDays;
  late final int? busiestMonth;
  int longestStreak = 0;
  int busiestDay = 0;

  int get totalWorks => worksByKind.values.fold(0, (a, b) => a + b);
  bool get hasPrevious =>
      previous.activities > 0 || previous.syncedPlayedMinutes > 0;

  static List<MediaEntry> _through(
    Iterable<MediaEntry> entries,
    DateTime cutoff, {
    required bool inclusive,
  }) {
    bool allowed(DateTime at) =>
        at.isBefore(cutoff) || (inclusive && at.isAtSameMomentAs(cutoff));
    return [
      for (final entry in entries)
        if (!entry.isSoftware && !entry.isFanfic)
          MediaEntry(
            id: entry.id,
            title: entry.title,
            kind: entry.kind,
            status: entry.status,
            source: entry.source,
            externalIds: entry.externalIds,
            steamAppId: entry.steamAppId,
            playStation: entry.playStation,
            rating: entry.rating,
            favorite: entry.favorite,
            genres: entry.genres,
            history: entry.history.where((r) => allowed(r.at)).toList(),
            playtimeSnapshots: entry.playtimeSnapshots
                .where((r) => allowed(r.at))
                .toList(),
          ),
    ];
  }

  static List<int> availableYears(Iterable<MediaEntry> entries, DateTime now) {
    final current = now.toLocal().year;
    final years = <int>{current};
    for (final entry in entries) {
      if (entry.isSoftware || entry.isFanfic) continue;
      for (final at in [
        ...entry.history.map((r) => r.at),
        ...entry.playtimeSnapshots.map((r) => r.at),
      ]) {
        final year = at.toLocal().year;
        if (year >= 1 && year <= current && !at.isAfter(now)) years.add(year);
      }
    }
    return years.toList()..sort((a, b) => b.compareTo(a));
  }
}

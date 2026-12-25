import 'library.dart';

enum LibrarySort { title, rating, activity, progress }

bool libraryBrowserSupportsDuration(MediaKind? kind) =>
    kind == MediaKind.film ||
    kind == MediaKind.series ||
    kind == MediaKind.anime;

List<MediaStatus> libraryBrowserStatuses(MediaKind? kind) => [
  for (final status in MediaStatus.values)
    if (status != MediaStatus.notGame || kind == null || kind == MediaKind.game)
      status,
];

double libraryProgress(MediaEntry item) {
  if (item.status == MediaStatus.completed) return 1;
  if (item.total <= 0) return 0;
  return (item.progress / item.total).clamp(0.0, 1.0).toDouble();
}

DateTime? lastLibraryActivity(MediaEntry item) {
  DateTime? latest = item.steamLastPlayed;
  for (final record in item.history) {
    final date = record.at;
    if (latest == null || date.isAfter(latest)) latest = date;
  }
  for (final game in item.playStation.values) {
    final date = game.lastPlayed;
    if (date != null && (latest == null || date.isAfter(latest))) {
      latest = date;
    }
  }
  return latest;
}

List<MediaEntry> queryLibrary(
  Iterable<MediaEntry> entries, {
  String query = '',
  String? genre,
  String? year,
  double? minimumRating,
  int? maximumMinutes,
  MediaStatus? status,
  LibrarySort sort = LibrarySort.title,
}) {
  final term = query.trim().toLowerCase();
  final result = entries
      .where(
        (item) =>
            item.title.toLowerCase().contains(term) &&
            (genre == null || item.genres.contains(genre)) &&
            (year == null || item.releaseYear == year) &&
            (minimumRating == null || item.rating >= minimumRating) &&
            (status == null || item.status == status) &&
            (maximumMinutes == null ||
                (item.runtimeMinutes != null &&
                    item.runtimeMinutes! > 0 &&
                    item.runtimeMinutes! <= maximumMinutes)),
      )
      .toList();
  // Compute sort keys once per work rather than rescanning histories
  // and allocating lowercase titles on every comparison.
  final titles = {for (final item in result) item: item.title.toLowerCase()};
  final activity = sort == LibrarySort.activity
      ? {
          for (final item in result)
            item: lastLibraryActivity(item)?.millisecondsSinceEpoch ?? -1,
        }
      : const <MediaEntry, int>{};
  final progress = sort == LibrarySort.progress
      ? {for (final item in result) item: libraryProgress(item)}
      : const <MediaEntry, double>{};
  result.sort((a, b) {
    final comparison = switch (sort) {
      LibrarySort.title => 0,
      LibrarySort.rating => b.rating.compareTo(a.rating),
      LibrarySort.activity => activity[b]!.compareTo(activity[a]!),
      LibrarySort.progress => progress[b]!.compareTo(progress[a]!),
    };
    if (comparison != 0) return comparison;
    final title = titles[a]!.compareTo(titles[b]!);
    return title == 0 ? a.id.compareTo(b.id) : title;
  });
  return result;
}

import 'library.dart';

enum LibrarySort { title, rating, activity, progress }

double libraryProgress(MediaEntry item) {
  if (item.status == MediaStatus.completed) return 1;
  if (item.total <= 0) return 0;
  return (item.progress / item.total).clamp(0.0, 1.0).toDouble();
}

DateTime? lastLibraryActivity(MediaEntry item) {
  DateTime? latest = item.steamLastPlayed;
  for (final date in [
    ...item.history.map((record) => record.at),
    ...item.playStation.values.map((game) => game.lastPlayed),
  ]) {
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
            (maximumMinutes == null ||
                (item.runtimeMinutes != null &&
                    item.runtimeMinutes! > 0 &&
                    item.runtimeMinutes! <= maximumMinutes)),
      )
      .toList();
  result.sort((a, b) {
    final comparison = switch (sort) {
      LibrarySort.title => 0,
      LibrarySort.rating => b.rating.compareTo(a.rating),
      LibrarySort.activity =>
        (lastLibraryActivity(b)?.millisecondsSinceEpoch ?? -1).compareTo(
          lastLibraryActivity(a)?.millisecondsSinceEpoch ?? -1,
        ),
      LibrarySort.progress => libraryProgress(b).compareTo(libraryProgress(a)),
    };
    if (comparison != 0) return comparison;
    final title = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return title == 0 ? a.id.compareTo(b.id) : title;
  });
  return result;
}

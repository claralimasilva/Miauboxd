import 'library.dart';

typedef LibraryActivity = ({MediaEntry item, ActivityRecord record});

/// Read-only index for a library revision. Buckets retain library order.
class LibraryIndex {
  LibraryIndex(Iterable<MediaEntry> entries)
    : entries = List.unmodifiable(entries) {
    for (final entry in this.entries) {
      byId[entry.id] = entry;
      byKind.putIfAbsent(entry.kind, () => []).add(entry);
      byStatus.putIfAbsent(entry.status, () => []).add(entry);
      if (entry.favorite) favorites.add(entry);
      if (entry.episodic && entry.favoriteEpisodes.isNotEmpty) {
        episodeFavorites.add(entry);
      }
    }
  }

  final List<MediaEntry> entries;
  final byId = <String, MediaEntry>{};
  final byKind = <MediaKind, List<MediaEntry>>{};
  final byStatus = <MediaStatus, List<MediaEntry>>{};
  final favorites = <MediaEntry>[];
  final episodeFavorites = <MediaEntry>[];

  Iterable<MediaEntry> candidates({
    MediaStatus? status,
    Set<MediaKind> kinds = const {},
    bool favorite = false,
  }) {
    final source = favorite
        ? favorites
        : status != null
        ? byStatus[status] ?? const <MediaEntry>[]
        : kinds.length == 1
        ? byKind[kinds.single] ?? const <MediaEntry>[]
        : entries;
    return source.where(
      (entry) =>
          (status == null || entry.status == status) &&
          (kinds.isEmpty || kinds.contains(entry.kind)),
    );
  }

  int historyCount(Iterable<MediaEntry> source) =>
      source.fold(0, (sum, entry) => sum + entry.history.length);

  final _history = <MediaEntry, List<LibraryActivity>>{};

  List<LibraryActivity> history(Iterable<MediaEntry> source) {
    final result = <LibraryActivity>[
      for (final item in source)
        ..._history.putIfAbsent(
          item,
          () => [
            for (final record in item.history) (item: item, record: record),
          ],
        ),
    ];
    result.sort((a, b) => b.record.at.compareTo(a.record.at));
    return result;
  }
}

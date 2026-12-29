import 'discover_comics.dart';
import 'library.dart';

enum GamePlatformFilter { all, steam, playstation, unlinked }

bool matchesGamePlatform(MediaEntry entry, GamePlatformFilter filter) {
  if (filter == GamePlatformFilter.all) return true;
  if (entry.kind != MediaKind.game) return false;
  final steam =
      entry.steamAppId != null ||
      entry.steamMinutes != null ||
      entry.source.toLowerCase() == 'steam';
  final ps =
      entry.playStation.isNotEmpty ||
      entry.source.toLowerCase().contains('playstation');
  return switch (filter) {
    GamePlatformFilter.all => true,
    GamePlatformFilter.steam => steam,
    GamePlatformFilter.playstation => ps,
    GamePlatformFilter.unlinked => !steam && !ps,
  };
}

typedef LibraryActivity = ({MediaEntry item, ActivityRecord record});

/// Read-only index for a library revision. Buckets retain library order.
class LibraryIndex {
  LibraryIndex(Iterable<MediaEntry> entries)
    : entries = List.unmodifiable(entries) {
    for (final entry in this.entries) {
      _signatures.add(signature(entry));
      byId[entry.id] = entry;
      byKind.putIfAbsent(entry.kind, () => []).add(entry);
      byStatus.putIfAbsent(entry.status, () => []).add(entry);
      for (final platform in GamePlatformFilter.values) {
        if (matchesGamePlatform(entry, platform)) {
          byPlatform.putIfAbsent(platform, () => []).add(entry);
        }
      }
      if (entry.favorite) favorites.add(entry);
      if (entry.episodic && entry.favoriteEpisodes.isNotEmpty) {
        episodeFavorites.add(entry);
      }
    }
  }

  final List<MediaEntry> entries;
  final _signatures = <Object>[];

  static Object signature(MediaEntry entry) => (
    entry.status,
    entry.favorite,
    entry.favoriteEpisodes.length,
    entry.steamAppId,
    entry.steamMinutes,
    entry.playStation.isNotEmpty,
    entry.history.length,
  );

  bool matches(List<MediaEntry> next) {
    if (next.length != entries.length) return false;
    for (var i = 0; i < next.length; i++) {
      if (!identical(next[i], entries[i]) ||
          signature(next[i]) != _signatures[i]) {
        return false;
      }
    }
    return true;
  }

  final byId = <String, MediaEntry>{};
  final byKind = <MediaKind, List<MediaEntry>>{};
  final byStatus = <MediaStatus, List<MediaEntry>>{};
  final byPlatform = <GamePlatformFilter, List<MediaEntry>>{};
  final favorites = <MediaEntry>[];
  final episodeFavorites = <MediaEntry>[];

  Iterable<MediaEntry> candidates({
    MediaStatus? status,
    Set<MediaKind> kinds = const {},
    bool favorite = false,
    GamePlatformFilter platform = GamePlatformFilter.all,
  }) {
    final source = favorite
        ? favorites
        : status != null
        ? byStatus[status] ?? const <MediaEntry>[]
        : platform != GamePlatformFilter.all
        ? byPlatform[platform] ?? const <MediaEntry>[]
        : kinds.length == 1
        ? byKind[kinds.single] ?? const <MediaEntry>[]
        : entries;
    return source.where(
      (entry) =>
          matchesGamePlatform(entry, platform) &&
          (status == null || entry.status == status) &&
          (kinds.isEmpty || kinds.contains(entry.kind)),
    );
  }

  Iterable<MediaEntry> homeCandidates({
    Set<MediaKind> kinds = const {},
    GamePlatformFilter platform = GamePlatformFilter.all,
  }) sync* {
    if (kinds.isEmpty || kinds.contains(MediaKind.film)) {
      yield* candidates(
        status: MediaStatus.planned,
        kinds: const {MediaKind.film},
        platform: platform,
      );
    }
    // Planned comics are useful immediately when added for monitoring.
    // Planned textual books and the other media keep their existing rules.
    if (kinds.isEmpty || kinds.contains(MediaKind.book)) {
      yield* candidates(
        status: MediaStatus.planned,
        kinds: const {MediaKind.book},
        platform: platform,
      ).where(isDiscoverComic);
    }
    yield* candidates(
      status: MediaStatus.active,
      kinds: kinds,
      platform: platform,
    );
  }

  int historyCount(Iterable<MediaEntry> source) =>
      source.fold(0, (sum, entry) => sum + entry.history.length);

  List<LibraryActivity> history(Iterable<MediaEntry> source) {
    // History records can be replaced without changing their count.
    // Read the canonical records instead of retaining a stale second copy.
    final result = <LibraryActivity>[
      for (final item in source)
        for (final record in item.history) (item: item, record: record),
    ];
    result.sort((a, b) => b.record.at.compareTo(a.record.at));
    return result;
  }
}

part of 'library.dart';

bool sameCatalogWork(MediaEntry a, MediaEntry b) {
  if (a.kind != b.kind) return false;
  if (a.kind == MediaKind.game &&
      ((a.steamAppId != null && b.playStation.isNotEmpty) ||
          (b.steamAppId != null && a.playStation.isNotEmpty))) {
    return false;
  }
  final ids = {a.id, ...a.externalIds};
  return ids.contains(b.id) || b.externalIds.any(ids.contains);
}

List<MediaEntry> uniqueCatalogWorks(Iterable<MediaEntry> entries) {
  final result = <MediaEntry>[];
  for (final entry in entries) {
    if (!result.any((other) => sameCatalogWork(other, entry))) {
      result.add(entry);
    }
  }
  return result;
}

/// Preserve unclassified personal history on the original record only.
List<MediaEntry> separateGameAccounts(List<MediaEntry> entries) {
  final result = <MediaEntry>[];
  final occupied = entries.map((entry) => entry.id).toSet();
  for (final entry in entries) {
    if (entry.kind != MediaKind.game ||
        entry.steamAppId == null ||
        entry.playStation.isEmpty) {
      result.add(MediaEntry.fromJson(entry.toJson()));
      continue;
    }
    final keepPs = entry.id.startsWith('psn:') || entry.source == 'PlayStation';
    final steamId = entry.steamAppId!;
    final psId = entry.playStation.keys.first;
    final steam = entry.toJson()
      ..['playtimeSnapshots'] = entry.playtimeSnapshots
          .where((row) => row.source.startsWith('Steam:'))
          .map((row) => row.toJson())
          .toList()
      ..['playStation'] = <String, dynamic>{}
      ..['source'] = 'Steam'
      ..['sourceUrl'] = 'https://store.steampowered.com/app/$steamId/';
    final ps = entry.toJson()
      ..['playtimeSnapshots'] = entry.playtimeSnapshots
          .where((row) => !row.source.startsWith('Steam:'))
          .map((row) => row.toJson())
          .toList()
      ..['steamAppId'] = null
      ..['steamMinutes'] = null
      ..['steamUnlocked'] = null
      ..['steamAchievements'] = null
      ..['steamLastPlayed'] = null
      ..['source'] = 'PlayStation'
      ..['sourceUrl'] = '';
    final original = keepPs ? ps : steam;
    final separated = keepPs ? steam : ps;
    final base = keepPs ? 'steam:$steamId' : 'psn:$psId';
    var id = base;
    var suffix = 1;
    while (occupied.contains(id)) {
      id = '$base:separated:${suffix++}';
    }
    occupied.add(id);
    separated
      ..['id'] = id
      ..['history'] = []
      ..['rating'] = 0
      ..['review'] = ''
      ..['subRatings'] = <String, dynamic>{}
      ..['subReviews'] = <String, dynamic>{}
      ..['subEmotions'] = <String, dynamic>{}
      ..['gameHundredPercent'] = false
      ..['gamePlatinum'] = false
      ..['favorite'] = false
      ..['status'] =
          (keepPs
              ? (entry.steamMinutes ?? 0) > 0
              : entry.playStation.values.any(
                  (game) => (game.minutes ?? 0) > 0 || (game.progress ?? 0) > 0,
                ))
          ? 'active'
          : 'planned';
    result.add(MediaEntry.fromJson(original));
    separated.remove('reminder');
    result.add(MediaEntry.fromJson(separated));
  }
  return result;
}

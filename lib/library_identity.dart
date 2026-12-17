part of 'library.dart';

// Only provider identifiers with a known namespace are used as aliases.
String? _catalogId(String raw) {
  final value = raw.trim().toLowerCase();
  final imdb = RegExp(r'^imdb:(tt[0-9]+)$').firstMatch(value);
  if (imdb != null) return value;
  final match = RegExp(
    r'^(tmdb:movie|tmdb:tv|tvmaze|mal|anilist|rawg|steam|trakt:movie|trakt:show):([0-9]+)$',
  ).firstMatch(value);
  if (match == null) return null;
  final number = int.tryParse(match.group(2)!);
  if (number == null || number <= 0) return null;
  return '${match.group(1)}:$number';
}

Set<String> catalogIdentifiers(MediaEntry entry) => {
  for (final raw in [entry.id, ...entry.externalIds]) ?_catalogId(raw),
  if (entry.steamAppId case final id? when id > 0) 'steam:$id',
};

bool _steamWork(MediaEntry entry) =>
    entry.steamAppId != null ||
    entry.id.startsWith('steam:') ||
    entry.source == 'Steam';

bool _playStationWork(MediaEntry entry) =>
    entry.playStation.isNotEmpty ||
    entry.id.startsWith('psn:') ||
    entry.source == 'PlayStation';

bool conflictingCatalogIdentity(MediaEntry a, MediaEntry b) {
  if (a.kind != b.kind) return true;
  if (a.kind == MediaKind.game &&
      ((_steamWork(a) && _playStationWork(b)) ||
          (_steamWork(b) && _playStationWork(a)))) {
    return true;
  }
  if (a.playStation.isNotEmpty &&
      b.playStation.isNotEmpty &&
      !a.playStation.keys.any(b.playStation.containsKey)) {
    return true;
  }
  final left = catalogIdentifiers(a);
  final right = catalogIdentifiers(b);
  String namespace(String id) => id.substring(0, id.lastIndexOf(':'));
  for (final provider in left.map(namespace).toSet()) {
    final x = left.where((id) => namespace(id) == provider).toSet();
    final y = right.where((id) => namespace(id) == provider).toSet();
    if (y.isNotEmpty && x.intersection(y).isEmpty) return true;
  }
  return false;
}

bool sameCatalogWork(MediaEntry a, MediaEntry b) {
  if (conflictingCatalogIdentity(a, b)) return false;
  if (a.id.isNotEmpty && a.id == b.id) return true;
  return catalogIdentifiers(a).intersection(catalogIdentifiers(b)).isNotEmpty;
}

/// Preserve the first record's data; only accumulate verified provider aliases.
MediaEntry withCatalogAliases(MediaEntry first, MediaEntry other) {
  if (conflictingCatalogIdentity(first, other)) return first;
  final aliases = {
    ...first.externalIds,
    ...catalogIdentifiers(first),
    ...catalogIdentifiers(other),
  }..remove(first.id);
  if (aliases.length == first.externalIds.length &&
      aliases.containsAll(first.externalIds)) {
    return first;
  }
  return MediaEntry.fromJson(
    first.toJson()..['externalIds'] = aliases.toList(),
  );
}

List<MediaEntry> uniqueCatalogWorks(Iterable<MediaEntry> entries) {
  final result = <MediaEntry>[];
  for (final entry in entries) {
    final matches = result.indexed
        .where((pair) => sameCatalogWork(pair.$2, entry))
        .toList();
    if (matches.isEmpty) {
      result.add(entry);
      continue;
    }
    // A bridge can join multiple results only if their provider IDs agree.
    var merged = withCatalogAliases(matches.first.$2, entry);
    if (matches
        .skip(1)
        .any((pair) => conflictingCatalogIdentity(merged, pair.$2))) {
      result.add(entry);
      continue;
    }
    var compatible = true;
    for (final pair in matches.skip(1)) {
      if (conflictingCatalogIdentity(merged, pair.$2)) {
        compatible = false;
        break;
      }
      merged = withCatalogAliases(merged, pair.$2);
    }
    if (!compatible) {
      result.add(entry);
      continue;
    }
    result[matches.first.$1] = merged;
    for (final pair in matches.skip(1).toList().reversed) {
      result.removeAt(pair.$1);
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
      ..remove('gameStoryPercent')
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

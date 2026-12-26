part of 'library.dart';

// Only provider identifiers with a known namespace are used as aliases.
String? _catalogId(String raw) {
  final value = raw.trim().toLowerCase();
  final imdb = RegExp(r'^imdb:(tt[0-9]+)$').firstMatch(value);
  if (imdb != null) return value;
  final match = RegExp(
    r'^(tmdb:movie|tmdb:tv|tvmaze|mal|anilist|rawg|igdb|steam|trakt:movie|trakt:show):([0-9]+)$',
  ).firstMatch(value);
  if (match == null) return null;
  final number = int.tryParse(match.group(2)!);
  if (number == null || number <= 0) return null;
  return '${match.group(1)}:$number';
}

String? _bookCatalogId(String raw) {
  final value = raw.trim();
  final lower = value.toLowerCase();
  final manga = RegExp(r'^(mal:manga|anilist:manga|kitsu:manga):([0-9]+)$')
      .firstMatch(lower);
  if (manga != null) {
    final number = int.tryParse(manga.group(2)!);
    return number != null && number > 0 ? '${manga.group(1)}:$number' : null;
  }
  if (!lower.startsWith('isbn:')) return null;
  var digits = value
      .substring(5)
      .replaceAll(RegExp(r'[\s-]'), '')
      .toUpperCase();
  if (RegExp(r'^\d{9}[\dX]$').hasMatch(digits)) {
    var checksum = 0;
    for (var index = 0; index < 10; index++) {
      final char = digits[index];
      checksum += (char == 'X' ? 10 : int.parse(char)) * (10 - index);
    }
    if (checksum % 11 != 0) return null;
    digits = '978${digits.substring(0, 9)}';
    final score = Iterable<int>.generate(12)
        .fold(0, (sum, i) => sum + int.parse(digits[i]) * (i.isEven ? 1 : 3));
    digits += ((10 - score % 10) % 10).toString();
  }
  if (!RegExp(r'^97[89]\d{10}$').hasMatch(digits)) return null;
  final score = Iterable<int>.generate(13)
      .fold(0, (sum, i) => sum + int.parse(digits[i]) * (i.isEven ? 1 : 3));
  return score % 10 == 0 ? 'isbn:$digits' : null;
}

Set<String> catalogIdentifiers(MediaEntry entry) => {
  if (entry.kind == MediaKind.book) ...{
    for (final raw in [
      entry.id,
      'isbn:${entry.bookIsbn}',
      ...entry.externalIds,
    ])
      ?_bookCatalogId(raw),
  } else ...{
    for (final raw in [entry.id, ...entry.externalIds]) ?_catalogId(raw),
    if (entry.steamAppId case final id? when id > 0) 'steam:$id',
  },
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

Set<String> _authorTokens(String value) {
  final normalized = value
      .toLowerCase()
      .replaceAll(RegExp(r'[áàâãä]'), 'a')
      .replaceAll(RegExp(r'[éèêë]'), 'e')
      .replaceAll(RegExp(r'[íìîï]'), 'i')
      .replaceAll(RegExp(r'[óòôõö]'), 'o')
      .replaceAll(RegExp(r'[úùûü]'), 'u')
      .replaceAll('ç', 'c')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();
  if (normalized.isEmpty) return const {};
  return normalized.split(' ').where((token) => token.length >= 2).toSet();
}

String _fourDigitYear(String value) =>
    RegExp(r'\b(1[0-9]{3}|20[0-9]{2})\b').firstMatch(value)?.group(1) ?? '';

/// Explains why [candidate] does not match [current], or returns `null` when
/// it can be selected. Never conflates an incompatible work with "already in
/// library". When [coverOrSynopsisOnly] is true for books, another edition of
/// the same work (same author, different ISBN) remains selectable.
String? catalogMatchMismatchReason(
  MediaEntry current,
  MediaEntry candidate, {
  bool coverOrSynopsisOnly = false,
}) {
  if (current.kind != candidate.kind) {
    return 'Outra categoria de obra';
  }
  if (current.kind == MediaKind.book && coverOrSynopsisOnly) {
    final currentAuthors = _authorTokens(current.bookAuthor);
    final candidateAuthors = _authorTokens(candidate.bookAuthor);
    final authorDiffers =
        currentAuthors.isNotEmpty &&
        candidateAuthors.isNotEmpty &&
        currentAuthors.intersection(candidateAuthors).isEmpty;
    final currentYear = _fourDigitYear(current.releaseYear);
    final candidateYear = _fourDigitYear(candidate.releaseYear);
    final yearDiffers =
        currentYear.isNotEmpty &&
        candidateYear.isNotEmpty &&
        currentYear != candidateYear;
    if (authorDiffers && yearDiffers) {
      return 'Outra obra · autoria e ano diferentes';
    }
    if (authorDiffers) {
      return 'Outra obra · autoria diferente';
    }
    if (currentAuthors.isEmpty &&
        yearDiffers &&
        conflictingCatalogIdentity(current, candidate)) {
      return 'Outra obra · ano e identificador diferentes';
    }
    return null;
  }
  if (conflictingCatalogIdentity(current, candidate)) {
    final currentYear = _fourDigitYear(current.releaseYear);
    final candidateYear = _fourDigitYear(candidate.releaseYear);
    if (current.kind == MediaKind.book) {
      final currentAuthors = _authorTokens(current.bookAuthor);
      final candidateAuthors = _authorTokens(candidate.bookAuthor);
      final authorDiffers =
          currentAuthors.isNotEmpty &&
          candidateAuthors.isNotEmpty &&
          currentAuthors.intersection(candidateAuthors).isEmpty;
      final yearDiffers =
          currentYear.isNotEmpty &&
          candidateYear.isNotEmpty &&
          currentYear != candidateYear;
      if (authorDiffers && yearDiffers) {
        return 'Outra obra · autoria e ano diferentes';
      }
      if (authorDiffers) return 'Outra obra · autoria diferente';
      if (yearDiffers) return 'Outra obra · ano e identificador diferentes';
    }
    return 'Outra obra · identificador incompatível';
  }
  return null;
}

/// Optional status note comparing a candidate book's work/edition years against
/// a user-supplied 4-digit [requestedYear]. Never invents a year.
String? bookYearMatchNote(MediaEntry entry, String requestedYear) {
  final target = _fourDigitYear(requestedYear);
  if (target.isEmpty) return null;
  final workYear = _fourDigitYear(entry.releaseYear);
  final editionYear = _fourDigitYear(entry.bookEditionYear);
  if (workYear.isEmpty && editionYear.isEmpty) return 'Ano desconhecido';
  if (workYear == target || editionYear == target) return null;
  return 'Ano diferente';
}

/// Ranks book search candidates for manual cover/synopsis matching when the
/// user supplies optional [author] and/or [year] filters.
///
/// Exact year matches come first; candidates with an unknown or divergent year
/// are never silently discarded.
List<MediaEntry> rankBookMatchCandidates(
  List<MediaEntry> items, {
  required String title,
  String author = '',
  String year = '',
}) {
  final targetYear = _fourDigitYear(year);
  final targetAuthors = _authorTokens(author);
  final targetTitle = _authorTokens(title).join(' ');
  if (targetYear.isEmpty && targetAuthors.isEmpty) return items;

  int score(MediaEntry entry) {
    var value = 0;
    if (targetYear.isNotEmpty) {
      final workYear = _fourDigitYear(entry.releaseYear);
      final editionYear = _fourDigitYear(entry.bookEditionYear);
      if (workYear == targetYear) {
        value += 400;
      } else if (editionYear == targetYear) {
        value += 360;
      } else if (workYear.isEmpty && editionYear.isEmpty) {
        value += 100;
      }
    }
    if (targetAuthors.isNotEmpty) {
      final entryAuthors = _authorTokens(entry.bookAuthor);
      if (entryAuthors.isNotEmpty) {
        final overlap = targetAuthors.intersection(entryAuthors).length;
        if (overlap == targetAuthors.length) {
          value += 200;
        } else if (overlap > 0) {
          value += 120;
        }
      } else {
        value += 40;
      }
    }
    if (targetTitle.isNotEmpty &&
        _authorTokens(entry.title).join(' ') == targetTitle) {
      value += 50;
    }
    if (entry.bookLanguage.toLowerCase().startsWith('pt')) value += 20;
    if (entry.poster.isNotEmpty) value += 10;
    return value;
  }

  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  indexed.sort((a, b) {
    final cmp = score(b.$2).compareTo(score(a.$2));
    return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
  });
  return [for (final pair in indexed) pair.$2];
}

/// Accept only remote HTTPS image URLs. No credentials or local file paths.
bool validCatalogPoster(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      (uri.path.isNotEmpty && uri.path != '/');
}

bool missingWorkMetadata(MediaEntry entry) =>
    !entry.isSoftware &&
    (!validCatalogPoster(entry.poster) || entry.synopsis.trim().isEmpty);

/// Call only for a verified provider ID or an explicitly selected match.
/// Never replace local identity, personal data, platforms or populated fields.
MediaEntry fillMissingWorkMetadata(
  MediaEntry entry,
  MediaEntry candidate, {
  bool replaceBrokenPoster = false,
}) {
  if (entry.isSoftware || conflictingCatalogIdentity(entry, candidate)) {
    return entry;
  }
  final json = entry.toJson();
  if ((replaceBrokenPoster || !validCatalogPoster(entry.poster)) &&
      validCatalogPoster(candidate.poster)) {
    json['poster'] = candidate.poster.trim();
  }
  if (entry.synopsis.trim().isEmpty && candidate.synopsis.trim().isNotEmpty) {
    json['synopsis'] = candidate.synopsis;
  }
  if (entry.releaseYear.isEmpty) json['releaseYear'] = candidate.releaseYear;
  if (entry.externalRating.isEmpty) {
    json['externalRating'] = candidate.externalRating;
  }
  if (entry.genres.isEmpty) json['genres'] = candidate.genres;
  if (entry.runtimeMinutes == null || entry.runtimeMinutes! <= 0) {
    json['runtimeMinutes'] = candidate.runtimeMinutes;
  }
  if (entry.source.isEmpty && entry.sourceUrl.isEmpty) {
    json['sourceUrl'] = candidate.sourceUrl;
  }
  // The selected candidate can enrich a legacy entry without replacing its
  // original source. Preserve attribution for any incorporated Tenrai data.
  if (isTenraiSource(candidate.source) &&
      (json['poster'] != entry.poster ||
          json['synopsis'] != entry.synopsis ||
          json['releaseYear'] != entry.releaseYear ||
          json['externalRating'] != entry.externalRating ||
          (entry.genres.isEmpty && candidate.genres.isNotEmpty) ||
          json['runtimeMinutes'] != entry.runtimeMinutes ||
          json['sourceUrl'] != entry.sourceUrl)) {
    json['source'] = withTenraiAttribution(entry.source);
  }
  final aliases = {...entry.externalIds, ...catalogIdentifiers(candidate)}
    ..remove(entry.id);
  json['externalIds'] = aliases.toList();
  return MediaEntry.fromJson(json);
}

/// Preserve the first record's data; accumulate provider titles only for
/// the same confirmed catalog work.
MediaEntry withCatalogAliases(MediaEntry first, MediaEntry other) {
  if (conflictingCatalogIdentity(first, other)) return first;
  final aliases = {
    ...first.externalIds,
    ...catalogIdentifiers(first),
    ...catalogIdentifiers(other),
  }..remove(first.id);
  final titles = {
    ...first.comicCatalogTitles,
    if (other.comicCatalogTitles.isNotEmpty && sameCatalogWork(first, other))
      ...other.comicCatalogTitles,
  };
  if (aliases.length == first.externalIds.length &&
      aliases.containsAll(first.externalIds) &&
      titles.length == first.comicCatalogTitles.length) {
    return first;
  }
  return MediaEntry.fromJson(
    first.toJson()
      ..['externalIds'] = aliases.toList()
      ..['comicCatalogTitles'] = titles.toList(),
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

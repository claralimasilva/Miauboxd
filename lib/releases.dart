import 'dart:convert';

import 'package:http/http.dart' as http;

import 'catalog.dart';
import 'shared_catalog.dart';
import 'library.dart';

class EpisodeRelease {
  const EpisodeRelease({
    required this.entryId,
    required this.title,
    required this.episode,
    required this.at,
    required this.exactTime,
    this.wholeWork = false,
    this.releaseAt,
    this.targetId,
  });

  final String entryId;
  final String title;
  final String episode;
  final DateTime at;
  final bool exactTime;
  final bool wholeWork;
  // Set only on derived day-before alerts, never on the catalog date itself.
  final DateTime? releaseAt;
  // Set only when resolved from an official sequel entry (e.g. AniList SEQUEL).
  final String? targetId;
  bool get advance => releaseAt != null;

  String get key =>
      '$entryId:${targetId == null ? '' : '$targetId:'}$episode${advance ? ":eve" : ""}';

  Map<String, Object> toJson() => {
    'entryId': entryId,
    'title': title,
    'episode': episode,
    'at': at.millisecondsSinceEpoch,
    'exactTime': exactTime,
    'wholeWork': wholeWork,
    if (releaseAt != null) 'releaseAt': releaseAt!.millisecondsSinceEpoch,
    'targetId': ?targetId,
  };

  factory EpisodeRelease.fromJson(Map<String, dynamic> json) => EpisodeRelease(
    entryId: json['entryId'] as String,
    title: json['title'] as String,
    episode: json['episode'] as String,
    at: DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
    exactTime: json['exactTime'] as bool,
    wholeWork: json['wholeWork'] == true,
    releaseAt: json['releaseAt'] is int
        ? DateTime.fromMillisecondsSinceEpoch(json['releaseAt'] as int)
        : null,
    targetId: json['targetId'] is String ? json['targetId'] as String : null,
  );
}

/// Keep the calendar's actual dates separate from notification alarm times.
Iterable<EpisodeRelease> releaseNoticeEvents(
  Iterable<EpisodeRelease> releases, {
  required int reminderHour,
}) sync* {
  for (final release in releases) {
    yield release;
    if (release.advance) continue;
    final day = release.at.toLocal();
    yield EpisodeRelease(
      entryId: release.entryId,
      title: release.title,
      episode: release.episode,
      at: DateTime(
        day.year,
        day.month,
        day.day - 1,
        reminderHour.clamp(0, 23).toInt(),
      ),
      exactTime: false,
      wholeWork: release.wholeWork,
      releaseAt: release.at,
      targetId: release.targetId,
    );
  }
}

DateTime? releaseDate(String value, int hour) {
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime(year, month, day, hour);
  return date.year == year && date.month == month && date.day == day
      ? date
      : null;
}

String releaseCountdown(DateTime at, DateTime now) {
  final local = at.toLocal();
  final today = now.toLocal();
  final days = DateTime.utc(
    local.year,
    local.month,
    local.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  return switch (days) {
    0 => 'Hoje',
    1 => 'Amanhã',
    > 1 => 'Em $days dias',
    _ => 'Já lançado',
  };
}

/// Release tracking is independent from consumption completion for episodic
/// works so completed series and animes still surface verified new seasons.
/// Planned films/games with a plausible release year keep their existing route.
bool releaseTracked(MediaEntry entry, DateTime now) {
  if (entry.episodic) {
    return entry.status == MediaStatus.active ||
        entry.status == MediaStatus.completed;
  }
  if (entry.status != MediaStatus.planned || entry.isSoftware) return false;
  final year = int.tryParse(entry.releaseYear);
  if (year == null || year < now.toLocal().year) return false;
  return (entry.kind == MediaKind.film &&
          [
            entry.id,
            ...entry.externalIds,
          ].any((id) => id.startsWith('tmdb:movie:'))) ||
      (entry.kind == MediaKind.game &&
          [entry.id, ...entry.externalIds].any((id) => id.startsWith('rawg:')));
}

final _animeCatalogIdRe = RegExp(r'^(anilist|mal):[1-9][0-9]*$');
const _episodicAnimeFormats = {'TV', 'TV_SHORT', 'ONA'};
const _aniListReleaseQuery =
    'query(\$id:Int){Media(__FILTER__:\$id,type:ANIME){id idMal status format startDate{year month day} nextAiringEpisode{episode airingAt} relations{edges{relationType node{id idMal type format status startDate{year month day} nextAiringEpisode{episode airingAt} relations{edges{relationType node{id idMal type format status startDate{year month day} nextAiringEpisode{episode airingAt}}}}}}}}}';

Set<String> _animeProviderIds(MediaEntry entry) => {
  for (final value in [entry.id, ...entry.externalIds])
    if (_animeCatalogIdRe.hasMatch(value)) value,
};

DateTime? _aniListStartDate(Object? raw, int reminderHour) {
  if (raw is! JsonMap) return null;
  final year = raw['year'];
  final month = raw['month'];
  final day = raw['day'];
  if (year is! int || month is! int || day is! int) return null;
  final formatted =
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  return releaseDate(formatted, reminderHour);
}

Future<JsonMap?> _fetchAniListMedia(
  Catalog catalog, {
  required int id,
  required bool byMal,
}) async {
  final response = await catalog.client
      .post(
        Uri.https('graphql.anilist.co', '/'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'query': _aniListReleaseQuery.replaceFirst(
            '__FILTER__',
            byMal ? 'idMal' : 'id',
          ),
          'variables': {'id': id},
        }),
      )
      .timeout(const Duration(seconds: 15));
  if (response.statusCode != 200) {
    throw const CatalogException('Agenda indisponível.');
  }
  final data = jsonDecode(response.body) as JsonMap;
  if (data['errors'] != null) {
    throw const CatalogException('Agenda indisponível.');
  }
  final row = (data['data'] as JsonMap?)?['Media'];
  if (row is! JsonMap || !row.containsKey('nextAiringEpisode')) {
    throw const CatalogException('Agenda indisponível.');
  }
  return row;
}

Future<EpisodeRelease?> _upcomingAnimeRelease(
  Catalog catalog,
  MediaEntry entry, {
  required DateTime now,
  required int reminderHour,
  required EpisodeRelease? Function(
    String episode,
    DateTime? at,
    bool exact, {
    bool wholeWork,
    String? targetId,
  })
  make,
  Set<String> ownedOtherAnimeIds = const {},
}) async {
  // The primary entry can be Kitsu or TMDB after metadata repair/import.
  // Only use exact stored AniList/MAL identifiers, never title guessing.
  final identifiers = [entry.id, ...entry.externalIds];
  final animeId = identifiers.where(_animeCatalogIdRe.hasMatch).firstOrNull;
  if (animeId == null) return null;
  final numeric = int.tryParse(animeId.split(':').last);
  if (numeric == null) return null;
  final root = await _fetchAniListMedia(
    catalog,
    id: numeric,
    byMal: animeId.startsWith('mal:'),
  );
  if (root == null) return null;

  EpisodeRelease? directRelease(JsonMap node, {required bool isSequel}) {
    final target = isSequel && node['id'] is int
        ? 'anilist:${node['id']}'
        : null;
    final next = node['nextAiringEpisode'];
    if (next != null) {
      if (next is! JsonMap ||
          next['episode'] is! int ||
          next['airingAt'] is! int) {
        if (!isSequel) throw const CatalogException('Agenda indisponível.');
        return null;
      }
      final label = isSequel
          ? 'Nova temporada · Episódio ${next['episode']}'
          : 'Episódio ${next['episode']}';
      return make(
        label,
        DateTime.fromMillisecondsSinceEpoch(
          (next['airingAt'] as int) * 1000,
          isUtc: true,
        ),
        true,
        targetId: target,
      );
    }
    if (node['status'] == 'NOT_YET_RELEASED') {
      final start = _aniListStartDate(node['startDate'], reminderHour);
      if (start != null) {
        return make(
          isSequel ? 'Nova temporada' : 'Estreia',
          start,
          false,
          targetId: target,
        );
      }
    }
    return null;
  }

  final direct = directRelease(root, isSequel: false);
  if (direct != null) return direct;

  bool ownedElsewhere(JsonMap node) {
    final aniId = node['id'];
    final malId = node['idMal'];
    return (aniId is int && ownedOtherAnimeIds.contains('anilist:$aniId')) ||
        (malId is int && ownedOtherAnimeIds.contains('mal:$malId'));
  }

  // Follow only official episodic SEQUEL relations (TV, TV_SHORT, ONA),
  // strictly rejecting movies, OVAs, specials, spin-offs, side stories, and remakes.
  final visited = <int>{if (root['id'] is int) root['id'] as int};
  final frontier = <(JsonMap, int)>[(root, 0)];
  EpisodeRelease? earliest;
  var extraQueries = 0;

  while (frontier.isNotEmpty) {
    final (current, depth) = frontier.removeAt(0);
    if (depth >= 4) continue;
    var relations = current['relations'];
    if (relations == null &&
        depth > 0 &&
        current['status'] == 'FINISHED' &&
        current['id'] is int &&
        extraQueries < 2) {
      extraQueries++;
      try {
        final expanded = await _fetchAniListMedia(
          catalog,
          id: current['id'] as int,
          byMal: false,
        );
        relations = expanded?['relations'];
      } catch (_) {
        relations = null;
      }
    }
    final edges = relations is JsonMap ? relations['edges'] : null;
    if (edges is! List) continue;
    for (final edge in edges) {
      if (edge is! JsonMap || edge['relationType'] != 'SEQUEL') continue;
      final node = edge['node'];
      if (node is! JsonMap) continue;
      if (node['type'] != 'ANIME') continue;
      if (!_episodicAnimeFormats.contains(node['format'])) continue;
      final nodeId = node['id'];
      if (nodeId is! int || !visited.add(nodeId)) continue;
      // If the user already tracks/paused/dropped this sequel as its own entry,
      // let that entry own its release and mute/status choices instead of duplicating.
      if (ownedElsewhere(node)) continue;

      final candidate = directRelease(node, isSequel: true);
      if (candidate != null) {
        if (earliest == null || candidate.at.isBefore(earliest.at)) {
          earliest = candidate;
        }
        continue;
      }
      if (node['status'] == 'FINISHED') {
        frontier.add((node, depth + 1));
      }
    }
  }
  return earliest;
}

Future<EpisodeRelease?> upcomingRelease(
  Catalog catalog,
  MediaEntry entry, {
  required DateTime now,
  String tmdb = '',
  String rawg = '',
  int reminderHour = 18,
  Set<String> ownedOtherAnimeIds = const {},
}) async {
  tmdb = catalogAccessKey(tmdb);
  rawg = catalogAccessKey(rawg);
  if (!releaseTracked(entry, now)) return null;
  final identifiers = [entry.id, ...entry.externalIds];
  EpisodeRelease? make(
    String episode,
    DateTime? at,
    bool exact, {
    bool wholeWork = false,
    String? targetId,
  }) {
    if (at == null || !at.isAfter(now)) return null;
    return EpisodeRelease(
      entryId: entry.id,
      title: entry.title,
      episode: episode,
      at: at,
      exactTime: exact,
      wholeWork: wholeWork,
      targetId: targetId,
    );
  }

  if (!entry.episodic) {
    if (entry.kind == MediaKind.film && tmdb.isNotEmpty) {
      final movie = identifiers.firstWhere(
        (id) => id.startsWith('tmdb:movie:'),
      );
      final row = await catalog.get(
        Uri.https('api.themoviedb.org', '/3/movie/${movie.split(':').last}', {
          'api_key': tmdb,
          'language': 'pt-BR',
          'append_to_response': 'external_ids',
        }),
      ) as JsonMap;
      return make(
        'Estreia',
        releaseDate(cleanText(row['release_date']), reminderHour),
        false,
        wholeWork: true,
      );
    }
    if (entry.kind == MediaKind.game && rawg.isNotEmpty) {
      final game = identifiers.firstWhere((id) => id.startsWith('rawg:'));
      final row = await catalog.get(
        Uri.https('api.rawg.io', '/api/games/${game.split(':').last}', {
          'key': rawg,
        }),
      ) as JsonMap;
      if (row['tba'] == true) return null;
      return make(
        'Lançamento',
        releaseDate(cleanText(row['released']), reminderHour),
        false,
        wholeWork: true,
      );
    }
    return null;
  }

  final tvmazeId = identifiers
      .where((value) => value.startsWith('tvmaze:'))
      .firstOrNull;
  if (tvmazeId != null) {
    final id = tvmazeId.split(':').last;
    final rows = await catalog.get(
      Uri.https('api.tvmaze.com', '/shows/$id/episodes'),
    ) as List;
    EpisodeRelease? earliest;
    for (final raw in rows) {
      if (raw is! JsonMap) continue;
      final season = raw['season'];
      final number = raw['number'];
      if (season is! int || number is! int || season < 1 || number < 1) {
        continue;
      }
      final stamp = cleanText(raw['airstamp']);
      final exact =
          stamp.endsWith('Z') || RegExp(r'[+-]\d\d:\d\d$').hasMatch(stamp);
      final at = exact
          ? DateTime.tryParse(stamp)
          : releaseDate(cleanText(raw['airdate']), reminderHour);
      final release = make('T$season · E$number', at, exact);
      if (release != null &&
          (earliest == null || release.at.isBefore(earliest.at))) {
        earliest = release;
      }
    }
    return earliest;
  }
  final tmdbTvId = identifiers
      .where((value) => value.startsWith('tmdb:tv:'))
      .firstOrNull;
  if (tmdbTvId != null) {
    if (tmdb.isEmpty) return null;
    final id = tmdbTvId.split(':').last;
    final data = await catalog.get(
      Uri.https('api.themoviedb.org', '/3/tv/$id', {
        'api_key': tmdb,
        'language': 'pt-BR',
      }),
    ) as JsonMap;
    final row = data['next_episode_to_air'];
    if (row is! JsonMap) return null;
    final season = row['season_number'];
    final number = row['episode_number'];
    if (season is! int || number is! int || season < 1 || number < 1) {
      return null;
    }
    return make(
      'T$season · E$number',
      releaseDate(cleanText(row['air_date']), reminderHour),
      false,
    );
  }
  if (entry.kind == MediaKind.anime) {
    return _upcomingAnimeRelease(
      catalog,
      entry,
      now: now,
      reminderHour: reminderHour,
      make: make,
      ownedOtherAnimeIds: ownedOtherAnimeIds,
    );
  }
  return null;
}

Future<List<EpisodeRelease>> fetchReleases(
  http.Client client,
  Iterable<MediaEntry> entries, {
  required DateTime now,
  required String tmdb,
  String rawg = '',
  required int reminderHour,
  Iterable<EpisodeRelease> previous = const [],
  bool includeCompleted = true,
}) async {
  final catalog = Catalog(client);
  final allEntries = entries.toList();
  final byId = {for (final entry in allEntries) entry.id: entry};
  final old = {for (final release in previous) release.entryId: release};
  final ownedAnimeByProvider = <String, Set<String>>{};
  for (final entry in allEntries) {
    if (entry.kind != MediaKind.anime) continue;
    for (final providerId in _animeProviderIds(entry)) {
      ownedAnimeByProvider
          .putIfAbsent(providerId, () => <String>{})
          .add(entry.id);
    }
  }
  final result = <EpisodeRelease>[];
  final trackedEntries = allEntries
      .where((entry) => releaseTracked(entry, now))
      .toList();
  final toFetch = <MediaEntry>[];
  for (final entry in trackedEntries) {
    if (!includeCompleted &&
        entry.episodic &&
        entry.status == MediaStatus.completed) {
      final cached = old[entry.id];
      if (cached != null && cached.at.isAfter(now)) result.add(cached);
      continue;
    }
    toFetch.add(entry);
  }
  // Bound concurrency; the HTTP cache still enforces per-provider spacing.
  var cursor = 0;
  Future<void> worker() async {
    while (cursor < toFetch.length) {
      final entry = toFetch[cursor++];
      final otherAnimeIds = entry.kind == MediaKind.anime
          ? {
              for (final pair in ownedAnimeByProvider.entries)
                if (pair.value.any((owner) => owner != entry.id)) pair.key,
            }
          : const <String>{};
      try {
        final release = await upcomingRelease(
          catalog,
          entry,
          now: now,
          tmdb: tmdb,
          rawg: rawg,
          reminderHour: reminderHour,
          ownedOtherAnimeIds: otherAnimeIds,
        );
        if (release != null) result.add(release);
      } catch (_) {
        final cached = old[entry.id];
        if (cached != null && cached.at.isAfter(now)) result.add(cached);
      }
    }
  }

  await Future.wait(List.generate(3, (_) => worker()));
  // Deduplicate distinct library entries pointing to the same sequel target,
  // preferring active entries over completed ones.
  final deduped = <EpisodeRelease>[];
  final byTarget = <String, int>{};
  for (final release in result) {
    final target = release.targetId;
    if (target == null) {
      deduped.add(release);
      continue;
    }
    final existingIndex = byTarget[target];
    if (existingIndex == null) {
      byTarget[target] = deduped.length;
      deduped.add(release);
    } else {
      final existing = deduped[existingIndex];
      final existingActive =
          byId[existing.entryId]?.status == MediaStatus.active;
      final currentActive = byId[release.entryId]?.status == MediaStatus.active;
      if (!existingActive && currentActive) {
        deduped[existingIndex] = release;
      }
    }
  }
  final tracked = trackedEntries.map((entry) => entry.id).toSet();
  final keys = deduped.map((release) => release.key).toSet();
  // Retain only already-known recent dates for native missed-alarm recovery.
  // A newly fetched future date for the same key wins.
  for (final cached in previous) {
    if (tracked.contains(cached.entryId) &&
        !cached.at.isAfter(now) &&
        now.difference(cached.at) <= const Duration(hours: 24) &&
        keys.add(cached.key)) {
      deduped.add(cached);
    }
  }
  deduped.sort((a, b) => a.at.compareTo(b.at));
  return deduped;
}

/// Eligible releases, deduplicated by provider identity. Native recovery may
/// include recent cached dates; the native ledger rejects unscheduled history.
List<EpisodeRelease> eligibleReleases(
  Iterable<EpisodeRelease> releases,
  Iterable<MediaEntry> entries, {
  required DateTime now,
  required bool enabled,
  required Set<String> muted,
  bool recoverRecent = false,
}) {
  if (!enabled) return [];
  final active = entries
      .where((entry) => releaseTracked(entry, now))
      .map((entry) => entry.id)
      .toSet();
  return {
    for (final release in releases)
      if (active.contains(release.entryId) &&
          !muted.contains(release.entryId) &&
          (release.at.isAfter(now) ||
              (recoverRecent &&
                  now.difference(release.at) <= const Duration(hours: 24))))
        release.key: release,
  }.values.toList();
}

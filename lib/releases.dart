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
  });

  final String entryId;
  final String title;
  final String episode;
  final DateTime at;
  final bool exactTime;
  final bool wholeWork;
  // Set only on derived day-before alerts, never on the catalog date itself.
  final DateTime? releaseAt;
  bool get advance => releaseAt != null;

  String get key => '$entryId:$episode${advance ? ":eve" : ""}';

  Map<String, Object> toJson() => {
    'entryId': entryId,
    'title': title,
    'episode': episode,
    'at': at.millisecondsSinceEpoch,
    'exactTime': exactTime,
    'wholeWork': wholeWork,
    if (releaseAt != null) 'releaseAt': releaseAt!.millisecondsSinceEpoch,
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

/// Planned films/games with a plausible release year are checked through
/// their existing catalog routes; older wishlists do not trigger bulk lookups.
bool releaseTracked(MediaEntry entry, DateTime now) {
  if (entry.episodic) return entry.status == MediaStatus.active;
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

Future<EpisodeRelease?> upcomingRelease(
  Catalog catalog,
  MediaEntry entry, {
  required DateTime now,
  String tmdb = '',
  String rawg = '',
  int reminderHour = 18,
}) async {
  tmdb = catalogAccessKey(tmdb);
  rawg = catalogAccessKey(rawg);
  if (!releaseTracked(entry, now)) return null;
  final id = entry.id.split(':').last;
  EpisodeRelease? make(
    String episode,
    DateTime? at,
    bool exact, {
    bool wholeWork = false,
  }) {
    if (at == null || !at.isAfter(now)) return null;
    return EpisodeRelease(
      entryId: entry.id,
      title: entry.title,
      episode: episode,
      at: at,
      exactTime: exact,
      wholeWork: wholeWork,
    );
  }

  if (!entry.episodic) {
    final identifiers = [entry.id, ...entry.externalIds];
    if (entry.kind == MediaKind.film && tmdb.isNotEmpty) {
      final movie = identifiers.firstWhere(
        (id) => id.startsWith('tmdb:movie:'),
      );
      final row =
          await catalog.get(
                Uri.https(
                  'api.themoviedb.org',
                  '/3/movie/${movie.split(':').last}',
                  {
                    'api_key': tmdb,
                    'language': 'pt-BR',
                    'append_to_response': 'external_ids',
                  },
                ),
              )
              as JsonMap;
      return make(
        'Estreia',
        releaseDate(cleanText(row['release_date']), reminderHour),
        false,
        wholeWork: true,
      );
    }
    if (entry.kind == MediaKind.game && rawg.isNotEmpty) {
      final game = identifiers.firstWhere((id) => id.startsWith('rawg:'));
      final row =
          await catalog.get(
                Uri.https('api.rawg.io', '/api/games/${game.split(':').last}', {
                  'key': rawg,
                }),
              )
              as JsonMap;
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

  if (entry.id.startsWith('tvmaze:')) {
    final rows =
        await catalog.get(Uri.https('api.tvmaze.com', '/shows/$id/episodes'))
            as List;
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
  if (entry.id.startsWith('tmdb:tv:')) {
    if (tmdb.isEmpty) return null;
    final data =
        await catalog.get(
              Uri.https('api.themoviedb.org', '/3/tv/$id', {
                'api_key': tmdb,
                'language': 'pt-BR',
              }),
            )
            as JsonMap;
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
    // The primary entry can be Kitsu or TMDB after metadata repair/import.
    // Only use exact stored AniList/MAL identifiers, never title guessing.
    final identifiers = [entry.id, ...entry.externalIds];
    final animeId = identifiers
        .where(
          (value) => RegExp(r'^(anilist|mal):[1-9][0-9]*$').hasMatch(value),
        )
        .firstOrNull;
    if (animeId == null) return null;
    final numeric = int.tryParse(animeId.split(':').last);
    if (numeric == null) return null;
    final response = await catalog.client
        .post(
          Uri.https('graphql.anilist.co', '/'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'query':
                'query(\$id:Int){Media(${animeId.startsWith('mal:') ? 'idMal' : 'id'}:\$id,type:ANIME){nextAiringEpisode{episode airingAt}}}',
            'variables': {'id': numeric},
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
    final next = row['nextAiringEpisode'];
    // Explicit null means the catalog no longer confirms a date.
    // Do not schedule a withdrawn date; malformed or missing data is a failure.
    if (next == null) return null;
    if (next is! JsonMap ||
        next['episode'] is! int ||
        next['airingAt'] is! int) {
      throw const CatalogException('Agenda indisponível.');
    }
    return make(
      'Episódio ${next['episode']}',
      DateTime.fromMillisecondsSinceEpoch(
        (next['airingAt'] as int) * 1000,
        isUtc: true,
      ),
      true,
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
}) async {
  final catalog = Catalog(client);
  final old = {for (final release in previous) release.entryId: release};
  final result = <EpisodeRelease>[];
  final active = entries.where((entry) => releaseTracked(entry, now)).toList();
  // Bound concurrency; the HTTP cache still enforces per-provider spacing.
  var cursor = 0;
  Future<void> worker() async {
    while (cursor < active.length) {
      final entry = active[cursor++];
      try {
        final release = await upcomingRelease(
          catalog,
          entry,
          now: now,
          tmdb: tmdb,
          rawg: rawg,
          reminderHour: reminderHour,
        );
        if (release != null) result.add(release);
      } catch (_) {
        final cached = old[entry.id];
        if (cached != null && cached.at.isAfter(now)) result.add(cached);
      }
    }
  }

  await Future.wait(List.generate(3, (_) => worker()));
  final tracked = active.map((entry) => entry.id).toSet();
  final keys = result.map((release) => release.key).toSet();
  // Retain only already-known recent dates for native missed-alarm recovery.
  // A newly fetched future date for the same key wins.
  for (final cached in previous) {
    if (tracked.contains(cached.entryId) &&
        !cached.at.isAfter(now) &&
        now.difference(cached.at) <= const Duration(hours: 24) &&
        keys.add(cached.key)) {
      result.add(cached);
    }
  }
  result.sort((a, b) => a.at.compareTo(b.at));
  return result;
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

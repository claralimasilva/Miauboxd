import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_action_feedback.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'episode_external_rating.dart';
import 'cache_store.dart';
import 'catalog.dart';
import 'mal_catalog_api.dart';
import 'miau_spacing.dart';
import 'shared_catalog.dart';
import 'catalog_screen.dart';
import 'library.dart';
import 'loading_skeleton.dart';
import 'emotions.dart';
import 'rating_stars.dart';
import 'share_card.dart';
import 'experience_preferences.dart';
import 'social_review_widgets.dart';
import 'local_review_media.dart';
import 'social_review_projection.dart' show socialCatalogId;

/// Repair only the known multiply-sign mojibake from older episode caches.
String cleanEpisodeTitle(Object? value) =>
    cleanText(value)
        .replaceAll('\u00c3\u0097', '×')
        .replaceAll(' \u00c3\u2014 ', ' × ');

class EpisodeInfo {
  const EpisodeInfo(
    this.label,
    this.title,
    this.synopsis, {
    this.minutes,
    this.image = '',
    this.synopsisSource = '',
    this.externalRating,
  });

  final String label;
  final String title;
  final String synopsis;
  final int? minutes;
  final String image;
  final String synopsisSource;
  final EpisodeExternalRating? externalRating;
}

// Keep the first available synopsis; later results enrich missing fields.
EpisodeInfo mergeEpisode(EpisodeInfo first, EpisodeInfo next) => EpisodeInfo(
  first.label,
  preferredTitle(cleanEpisodeTitle(first.title), cleanEpisodeTitle(next.title)),
  preferredTitle(first.synopsis, next.synopsis),
  minutes: first.minutes ?? next.minutes,
  image: preferredTitle(first.image, next.image),
  synopsisSource: first.synopsis.isNotEmpty
      ? first.synopsisSource
      : next.synopsisSource,
  externalRating: first.label == next.label
      ? next.externalRating ?? first.externalRating
      : null,
);

class EpisodeCache {
  EpisodeCache(this.prefs, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;
  final SharedPreferences prefs;
  final DateTime Function() clock;
  static const prefix = 'episode_cache_v1:';
  static final _pending = <String, Future<EpisodeInfo?>>{};
  static final updates = ValueNotifier<int>(0);

  String key(MediaEntry entry, int number) => '$prefix${entry.id}:$number';

  EpisodeInfo? read(MediaEntry entry, int number, {bool stale = false}) {
    try {
      final store = CacheStore.active;
      final raw = store == null
          ? prefs.getString(key(entry, number))
          : store.episode(key(entry, number));
      if (raw == null) return null;
      final row = jsonDecode(raw) as JsonMap;
      final age = clock().difference(
        DateTime.fromMillisecondsSinceEpoch(row['at'] as int),
      );
      final synopsis = row['synopsis'] as String;
      final ttl = synopsis.isEmpty
          ? const Duration(hours: 6)
          : const Duration(days: 30);
      if (!stale && (age.isNegative || age >= ttl)) return null;
      return EpisodeInfo(
        row['label'] as String,
        cleanEpisodeTitle(row['title']),
        synopsis,
        minutes: row['minutes'] as int?,
        image: row['image'] as String,
        synopsisSource: row['synopsisSource'] as String? ?? '',
        externalRating: EpisodeExternalRating.fromJson(row['externalRating']),
      );
    } catch (_) {
      return null;
    }
  }

  /// "T2 · E4" only when the catalog already said so. Never inferred from the
  /// absolute number.
  String? seasonLabel(MediaEntry entry, int number) {
    final label = read(entry, number, stale: true)?.label;
    return label != null && RegExp(r'^T\d+ · E\d+$').hasMatch(label)
        ? label
        : null;
  }

  Future<void> store(MediaEntry entry, int number, EpisodeInfo info) async {
    final id = key(entry, number);
    final generation = ApiCacheClient.episodeGeneration;
    try {
      await (await CacheStore.ready())?.episodeOnDisk(id);
    } catch (_) {
      // Keep the newly fetched metadata even when disk read fails.
    }
    if (generation != ApiCacheClient.episodeGeneration) return;
    final old = read(entry, number, stale: true);
    final merged = EpisodeInfo(
      info.label,
      preferredTitle(
        cleanEpisodeTitle(info.title),
        cleanEpisodeTitle(old?.title),
      ),
      preferredTitle(info.synopsis, old?.synopsis),
      minutes: info.minutes ?? old?.minutes,
      image: preferredTitle(info.image, old?.image),
      synopsisSource: info.synopsis.isNotEmpty
          ? info.synopsisSource
          : old?.synopsisSource ?? '',
      externalRating:
          info.externalRating ??
          (old?.label == info.label ? old?.externalRating : null),
    );
    final payload = jsonEncode({
      'at': clock().millisecondsSinceEpoch,
      'label': merged.label,
      'title': merged.title,
      'synopsis': merged.synopsis,
      'minutes': merged.minutes,
      'image': merged.image,
      'synopsisSource': merged.synopsisSource,
      'externalRating': merged.externalRating?.toJson(),
    });
    final store = await CacheStore.ready();
    if (generation != ApiCacheClient.episodeGeneration) return;
    if (store != null) {
      try {
        await store.write(id, payload, limit: 5000);
      } catch (_) {
        return;
      }
      updates.value++;
      return;
    }
    final keys = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
    if (!keys.contains(id) && keys.length >= 5000) {
      int stamp(String k) {
        try {
          return (jsonDecode(prefs.getString(k)!) as JsonMap)['at'] as int;
        } catch (_) {
          return 0;
        }
      }

      final timestamps = {for (final k in keys) k: stamp(k)};
      keys.sort((a, b) => timestamps[a]!.compareTo(timestamps[b]!));
      while (keys.length >= 5000) {
        await prefs.remove(keys.removeAt(0));
      }
    }
    if (generation != ApiCacheClient.episodeGeneration) return;
    await prefs.setString(id, payload);
    updates.value++;
  }

  Future<EpisodeInfo?> load(
    MediaEntry entry,
    int number,
    Future<EpisodeInfo?> Function() fetch,
  ) async {
    final id = key(entry, number);
    final generation = ApiCacheClient.episodeGeneration;
    try {
      await (await CacheStore.ready())?.episodeOnDisk(id);
    } catch (_) {
      // Disk cache is optional.
    }
    final cached = read(entry, number);
    if (cached != null) return cached;
    if (generation != ApiCacheClient.episodeGeneration) return null;
    final pendingKey = '$id:$generation';
    final future = _pending.putIfAbsent(pendingKey, () async {
      try {
        final info = await fetch();
        if (generation != ApiCacheClient.episodeGeneration) return null;
        if (info != null) {
          final existing = read(entry, number);
          await store(
            entry,
            number,
            existing == null ? info : mergeEpisode(existing, info),
          );
          return read(entry, number, stale: true);
        }
      } catch (_) {
        // Keep offline metadata; do not persist transport failures.
      }
      return generation == ApiCacheClient.episodeGeneration
          ? read(entry, number, stale: true)
          : null;
    });
    try {
      return await future;
    } finally {
      if (identical(_pending[pendingKey], future)) _pending.remove(pendingKey);
    }
  }

  static Future<void> clear(SharedPreferences prefs) async {
    ApiCacheClient.episodeGeneration++;
    await (await CacheStore.ready())?.clearEpisodes();
    for (final key
        in prefs
            .getKeys()
            .where(
              (k) =>
                  k.startsWith(prefix) ||
                  k.startsWith(ApiCacheClient.episodePrefix),
            )
            .toList()) {
      await prefs.remove(key);
    }
  }
}

Future<EpisodeInfo?> nextEpisode(
  Catalog catalog,
  MediaEntry entry, {
  String tmdb = '',
  int? episodeNumber,
}) async {
  final client = catalog.client;
  if (client is ApiCacheClient &&
      entry.episodic &&
      (episodeNumber != null || entry.status != MediaStatus.completed)) {
    final number = episodeNumber ?? entry.nextUnwatched;
    if (number < 1 || (entry.total > 0 && number > entry.total)) return null;
    return EpisodeCache(client.prefs).load(
      entry,
      number,
      () => fetchEpisode(catalog, entry, tmdb: tmdb, episodeNumber: number),
    );
  }
  return fetchEpisode(catalog, entry, tmdb: tmdb, episodeNumber: episodeNumber);
}

Future<EpisodeInfo?> fetchEpisode(
  Catalog catalog,
  MediaEntry entry, {
  String tmdb = '',
  int? episodeNumber,
}) async {
  tmdb = catalogAccessKey(tmdb);
  if (!entry.episodic ||
      (episodeNumber == null && entry.status == MediaStatus.completed)) {
    return null;
  }
  final id = entry.id.split(':').last;
  final number = episodeNumber ?? entry.nextUnwatched;
  if (number < 1 || (entry.total > 0 && number > entry.total)) return null;

  Future<EpisodeInfo?> attempt(Future<EpisodeInfo?> Function() task) async {
    try {
      return await task();
    } catch (_) {
      return null;
    }
  }

  Future<EpisodeInfo?> mazeEpisode(
    String show, {
    int? season,
    int? episode,
  }) async {
    final dynamic data = await catalog.get(
      Uri.https(
        'api.tvmaze.com',
        season == null
            ? '/shows/$show/episodes'
            : '/shows/$show/episodebynumber',
        season == null ? null : {'season': '$season', 'number': '$episode'},
      ),
    );
    if (season == null && number > (data as List).length) return null;
    final row = (season == null ? (data as List)[number - 1] : data) as JsonMap;
    return EpisodeInfo(
      'T${row['season']} · E${row['number']}',
      cleanEpisodeTitle(row['name']),
      cleanText(row['summary']),
      minutes: row['runtime'] as int?,
      externalRating:
          entry.id.startsWith('tvmaze:') &&
              (row['season'] is int && (row['season'] as int) > 0) &&
              (row['number'] is int && (row['number'] as int) > 0)
          ? EpisodeExternalRating.tvmaze(row)
          : null,
      image: cleanText(
        (row['image'] as JsonMap?)?['original'] ??
            (row['image'] as JsonMap?)?['medium'],
      ),
    );
  }

  Future<EpisodeInfo?> tmdbEpisode(String show) async {
    final data = await catalog.get(
      Uri.https('api.themoviedb.org', '/3/tv/$show', {
        'api_key': tmdb,
        'language': 'pt-BR',
      }),
    ) as JsonMap;
    var remaining = number;
    final seasons = (data['seasons'] as List).cast<JsonMap>()
      ..sort(
        (a, b) =>
            (a['season_number'] as int).compareTo(b['season_number'] as int),
      );
    for (final season in seasons) {
      final index = season['season_number'] as int;
      final count = season['episode_count'] as int;
      if (index == 0) continue;
      if (remaining > count) {
        remaining -= count;
        continue;
      }
      final path = '/3/tv/$show/season/$index/episode/$remaining';
      Future<JsonMap> localized(String language) async => await catalog.get(
        Uri.https('api.themoviedb.org', path, {
          'api_key': tmdb,
          'language': language,
        }),
      ) as JsonMap;
      final row = await localized('pt-BR');
      var title = cleanEpisodeTitle(row['name']);
      var synopsis = cleanText(row['overview']);
      var minutes = row['runtime'] as int?;
      var still = cleanText(row['still_path']);
      var image = still.isEmpty ? '' : 'https://image.tmdb.org/t/p/w780$still';
      if (synopsis.isEmpty) {
        try {
          final english = await localized('en-US');
          if (title.isEmpty) title = cleanEpisodeTitle(english['name']);
          synopsis = cleanText(english['overview']);
          minutes ??= english['runtime'] as int?;
          if (image.isEmpty) {
            still = cleanText(english['still_path']);
            if (still.isNotEmpty) {
              image = 'https://image.tmdb.org/t/p/w780$still';
            }
          }
        } catch (_) {
          // Continue with independently matched metadata.
        }
      }
      if (synopsis.isEmpty || image.isEmpty) {
        final fallback = await attempt(() async {
          final external = await catalog.get(
            Uri.https('api.themoviedb.org', '/3/tv/$show/external_ids', {
              'api_key': tmdb,
            }),
          ) as JsonMap;
          final imdb = cleanText(external['imdb_id']);
          if (imdb.isEmpty) return null;
          final maze = await catalog.get(
            Uri.https('api.tvmaze.com', '/lookup/shows', {'imdb': imdb}),
          ) as JsonMap;
          return mazeEpisode(
            '${maze['id']}',
            season: index,
            episode: remaining,
          );
        });
        if (fallback != null) {
          if (title.isEmpty) title = fallback.title;
          if (synopsis.isEmpty) synopsis = fallback.synopsis;
          minutes ??= fallback.minutes;
          if (image.isEmpty) image = fallback.image;
        }
      }
      return EpisodeInfo(
        'T$index · E$remaining',
        title,
        synopsis,
        minutes: minutes,
        image: image,
        externalRating:
            entry.id.startsWith('tmdb:tv:') &&
                row['season_number'] == index &&
                row['episode_number'] == remaining
            ? EpisodeExternalRating.tmdb(row)
            : null,
      );
    }
    return null;
  }

  if (entry.id.startsWith('tmdb:tv:') && tmdb.isNotEmpty) {
    return attempt(() => tmdbEpisode(id));
  }
  if (entry.id.startsWith('tvmaze:')) {
    final primary = await attempt(() => mazeEpisode(id));
    if ((primary?.synopsis.isNotEmpty ?? false) || tmdb.isEmpty) return primary;
    final alternate = await attempt(() async {
      final show = await catalog.get(
        Uri.https('api.tvmaze.com', '/shows/$id'),
      ) as JsonMap;
      final imdb = cleanText((show['externals'] as JsonMap?)?['imdb']);
      if (imdb.isEmpty) return null;
      final matches = await catalog.get(
        Uri.https('api.themoviedb.org', '/3/find/$imdb', {
          'api_key': tmdb,
          'external_source': 'imdb_id',
          'language': 'pt-BR',
        }),
      ) as JsonMap;
      final rows = matches['tv_results'] as List? ?? [];
      if (rows.length != 1) return null;
      final result = await tmdbEpisode('${(rows.single as JsonMap)['id']}');
      if (primary != null && result?.label != primary.label) return null;
      return result;
    });
    if (alternate == null || primary == null) return alternate ?? primary;
    // The existing IMDb mapping and exact season/episode label check above
    // confirm the fallback synopsis, but the rating remains TVmaze's.
    return EpisodeInfo(
      alternate.label,
      alternate.title,
      alternate.synopsis,
      minutes: alternate.minutes,
      image: alternate.image,
      synopsisSource: alternate.synopsisSource,
      externalRating: primary.externalRating,
    );
  }

  if (entry.kind == MediaKind.anime) {
    final originalClient = catalog.client;
    final ownedClient = originalClient is ApiCacheClient
        ? ApiCacheClient(
            http.Client(),
            originalClient.prefs,
            background: originalClient.background,
          )
        : null;
    final animeCatalog = ownedClient == null ? catalog : Catalog(ownedClient);
    int? malId;
    int? aniId;
    for (final alias in [entry.id, ...entry.externalIds]) {
      if (alias.startsWith('mal:')) {
        malId ??= int.tryParse(alias.split(':').last);
      }
      if (alias.startsWith('anilist:')) {
        aniId ??= int.tryParse(alias.split(':').last);
      }
    }
    Future<int?> resolveMal() async {
      if (malId == null && aniId != null) {
        try {
          final response = await animeCatalog.client
              .post(
                Uri.https('graphql.anilist.co', '/'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'query': r'query($id:Int){Media(id:$id,type:ANIME){idMal}}',
                  'variables': {'id': aniId},
                }),
              )
              .timeout(const Duration(seconds: 8));
          if (response.statusCode == 200) {
            final payload = jsonDecode(catalogJsonBody(response)) as JsonMap;
            malId =
                ((payload['data'] as JsonMap?)?['Media'] as JsonMap?)?['idMal']
                    as int?;
          }
        } catch (_) {
          // Keep the local entry if the mapping is unavailable.
        }
      }
      return malId;
    }

    final resolved = resolveMal();
    Future<EpisodeInfo?> tenrai() async {
      final resolvedId = await resolved;
      return resolvedId == null || resolvedId <= 0
          ? null
          : await attempt(() async {
              final data = await animeCatalog.get(
                tenraiUri('/anime/$resolvedId/episodes/$number'),
              ) as JsonMap;
              final row = data['data'] as JsonMap;
              return EpisodeInfo(
                'Episódio $number',
                cleanEpisodeTitle(row['title']),
                cleanText(row['synopsis']),
                synopsisSource: cleanText(row['synopsis']).isEmpty
                    ? ''
                    : 'MAL (Tenrai)',
                minutes: row['duration'] is int && (row['duration'] as int) > 0
                    ? ((row['duration'] as int) / 60).round()
                    : null,
              );
            });
    }

    // Kitsu exposes episode descriptions. Resolve the exact MAL mapping
    // instead of matching titles or assuming equivalent season numbering.
    Future<EpisodeInfo?> kitsu(
      int? resolvedId,
      int? anilistId,
    ) => attempt(() async {
      if ((resolvedId == null || resolvedId <= 0) && anilistId == null) {
        return null;
      }
      final mapped = await animeCatalog.get(
        Uri.https('kitsu.io', '/api/edge/mappings', {
          'filter[externalSite]': resolvedId != null && resolvedId > 0
              ? 'myanimelist/anime'
              : 'anilist/anime',
          'filter[externalId]':
              '${resolvedId != null && resolvedId > 0 ? resolvedId : anilistId}',
          'include': 'item',
        }),
      ) as JsonMap;
      final matches = (mapped['data'] as List? ?? [])
          .whereType<JsonMap>()
          .map(
            (row) =>
                ((row['relationships'] as JsonMap?)?['item']
                    as JsonMap?)?['data'],
          )
          .whereType<JsonMap>()
          .where((row) => row['type'] == 'anime')
          .map((row) => cleanText(row['id']))
          .where((id) => id.isNotEmpty)
          .toSet();
      if (matches.length != 1) return null;
      final kitsuId = matches.single;
      final payload = await animeCatalog.get(
        Uri.https('kitsu.io', '/api/edge/episodes', {
          'filter[mediaId]': kitsuId,
          'filter[mediaType]': 'Anime',
          'filter[number]': '$number',
          'page[limit]': '20',
        }),
      ) as JsonMap;
      final rows = (payload['data'] as List? ?? [])
          .whereType<JsonMap>()
          .where((row) => (row['attributes'] as JsonMap?)?['number'] == number)
          .toList();
      if (rows.length != 1) return null;
      final attrs = rows.single['attributes'] as JsonMap;
      return EpisodeInfo(
        'Episódio $number',
        cleanEpisodeTitle(attrs['canonicalTitle']),
        preferredTitle(attrs['synopsis'], attrs['description']),
        synopsisSource:
            preferredTitle(attrs['synopsis'], attrs['description']).isEmpty
            ? ''
            : 'Kitsu',
        minutes: attrs['length'] as int?,
        image: cleanText((attrs['thumbnail'] as JsonMap?)?['original']),
      );
    });
    Future<EpisodeInfo?> kitsuLookup() async {
      // An AniList mapping can start without waiting for the MAL lookup.
      if (malId == null && aniId != null) {
        final direct = await kitsu(null, aniId);
        if (direct != null) return direct;
      }
      return kitsu(await resolved, aniId);
    }

    // Prefer Kitsu's exact episode mapping. Jikan supplies missing metadata.
    try {
      final primary = await kitsuLookup().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
      if (primary != null && primary.synopsis.isNotEmpty) return primary;
      final fallback = await tenrai();
      if (primary == null) return fallback;
      return fallback == null ? primary : mergeEpisode(primary, fallback);
    } finally {
      ownedClient?.close();
    }
  }
  return null;
}

class EpisodePreview extends StatefulWidget {
  const EpisodePreview({
    super.key,
    required this.entry,
    required this.prefs,
    this.onRuntime,
    this.onOpenDetails,
    this.onWatched,
    this.onReaction,
    this.onFavorite,
    this.readCurrent,
    this.restoreSnapshot,
    this.onMissingCommunityWork,
  });

  final MediaEntry entry;
  final SharedPreferences prefs;
  final MediaEntry? Function()? readCurrent;
  final Future<bool> Function(String)? onMissingCommunityWork;
  final Future<bool> Function(MediaEntry)? restoreSnapshot;
  final void Function(int number, int minutes)? onRuntime;
  final VoidCallback? onOpenDetails;
  final Future<bool> Function(int episode, int? minutes, bool value)? onWatched;
  final Future<bool> Function(int episode, bool value)? onFavorite;
  final Future<bool> Function(
    int episode,
    double rating,
    String review,
    String emotion,
    bool privateReview,
  )?
  onReaction;

  @override
  State<EpisodePreview> createState() => _EpisodePreviewState();
}

/// The shared cache owns the fetch, not the lifecycle of a particular card.
/// A card disposed during a tab transition must not cancel another card's
/// in-flight request for the same episode.
Future<EpisodeInfo?> _loadPreviewEpisode(
  SharedPreferences prefs,
  MediaEntry entry,
  int number,
) {
  if (!entry.episodic ||
      number < 1 ||
      (entry.total > 0 && number > entry.total)) {
    return Future.value(null);
  }
  return EpisodeCache(prefs).load(entry, number, () async {
    final client = ApiCacheClient(http.Client(), prefs);
    try {
      final key = entry.kind == MediaKind.series
          ? await storage.read(key: 'tmdb') ?? ''
          : '';
      return await fetchEpisode(
        Catalog(client),
        entry,
        tmdb: key,
        episodeNumber: number,
      );
    } finally {
      client.close();
    }
  });
}

class _EpisodePreviewState extends State<EpisodePreview> {
  late String _workId;
  late int _number;
  late Future<EpisodeInfo?> pending;

  @override
  void initState() {
    super.initState();
    _startLoad();
  }

  void _startLoad() {
    final entry = widget.entry;
    final number = entry.nextUnwatched;
    _workId = entry.id;
    _number = number;
    pending = _load(entry, number);
  }

  Future<EpisodeInfo?> _load(MediaEntry entry, int number) async {
    try {
      final result = await _loadPreviewEpisode(widget.prefs, entry, number);
      final minutes = result?.minutes;
      if (mounted &&
          minutes != null &&
          minutes > 0 &&
          widget.entry.id == entry.id &&
          widget.entry.nextUnwatched == number) {
        widget.onRuntime?.call(number, minutes);
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(covariant EpisodePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_workId != widget.entry.id ||
        _number != widget.entry.nextUnwatched ||
        oldWidget.prefs != widget.prefs) {
      _startLoad();
    }
  }

  void showEpisode() {
    final entry = widget.entry;
    final prefs = widget.prefs;
    openEpisodeDetails(
      context,
      entry,
      pending,
      prefs: prefs,
      loadEpisode: (number) => _loadPreviewEpisode(prefs, entry, number),
      onOpenDetails: widget.onOpenDetails,
      onWatched: widget.onWatched,
      onReaction: widget.onReaction,
      onFavorite: widget.onFavorite,
      readCurrent: widget.readCurrent,
      restoreSnapshot: widget.restoreSnapshot,
      onMissingCommunityWork: widget.onMissingCommunityWork,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Display the known label and title on the very first frame, even if
    // the cache needs revalidation. Key the FutureBuilder by episode so that
    // a real progress change never displays the previous episode's title.
    final cached = EpisodeCache(widget.prefs)
        .read(widget.entry, _number, stale: true);
    return FutureBuilder<EpisodeInfo?>(
      key: ValueKey((_workId, _number)),
      future: pending,
      initialData: cached,
      builder: (context, snapshot) {
        final episode = snapshot.data ?? cached;
        final hidden = hideEpisodeSpoilers(
          widget.prefs,
          widget.entry.watchedEpisodes.contains(_number),
        );
        final titleStyle = Theme.of(context).textTheme.bodySmall;
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: showEpisode,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Próximo: ${episode?.label ?? 'Episódio $_number'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (hidden)
                Text(
                  'Detalhes protegidos contra spoilers',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: titleStyle,
                )
              else
                Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Text(
                      episode?.title.isNotEmpty == true ? episode!.title : ' ',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle,
                    ),
                    if ((episode?.title.isEmpty ?? true) &&
                        snapshot.connectionState != ConnectionState.done)
                      const SkeletonBlock(width: 120, height: 12),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

Future<void> openEpisodeDetails(
  BuildContext context,
  MediaEntry entry,
  Future<EpisodeInfo?> future, {
  Future<EpisodeInfo?> Function(int)? loadEpisode,
  int? initialEpisode,
  SharedPreferences? prefs,
  bool readEpisodeCache = true,
  VoidCallback? onOpenDetails,
  MediaEntry? Function()? readCurrent,
  Future<bool> Function(MediaEntry)? restoreSnapshot,
  Future<bool> Function(String)? onMissingCommunityWork,
  bool reviewAttachmentsEnabled = false,
  LocalReviewMediaScope? localMediaScope,
  Future<bool> Function(
    int episode,
    double rating,
    String review,
    String emotion,
    bool privateReview,
    LocalReviewMediaChange media,
  )?
  onLocalMediaReaction,
  Future<bool> Function(int episode, int? minutes, bool value)? onWatched,
  Future<bool> Function(int episode, bool value)? onFavorite,
  Future<bool> Function(
    int episode,
    double rating,
    String review,
    String emotion,
    bool privateReview,
  )?
  onReaction,
}) async {
  final number = initialEpisode ?? entry.nextUnwatched;
  final undo = readCurrent == null || restoreSnapshot == null
      ? null
      : EpisodeUndoSession(readCurrent, restoreSnapshot);
  final details = await showDialog<String>(
    context: context,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: Duration(milliseconds: 230),
            reverseDuration: Duration(milliseconds: 170),
            curve: Curves.easeOutCubic,
          ),
    builder: (_) => EpisodeDetailsCard(
      entry: entry,
      number: number,
      future: future,
      prefs: prefs,
      loadEpisode: loadEpisode,
      readEpisodeCache: readEpisodeCache,
      canOpenDetails: onOpenDetails != null,
      onWatched: onWatched == null
          ? null
          : (number, minutes, value) => undo == null
                ? onWatched(number, minutes, value)
                : undo.record(() => onWatched(number, minutes, value)),
      onReaction: onReaction == null
          ? null
          : (number, rating, review, emotion, privateReview) => undo == null
                ? onReaction(number, rating, review, emotion, privateReview)
                : undo.record(
                    () => onReaction(
                      number,
                      rating,
                      review,
                      emotion,
                      privateReview,
                    ),
                  ),
      onFavorite: onFavorite == null
          ? null
          : (number, value) => undo == null
                ? onFavorite(number, value)
                : undo.record(() => onFavorite(number, value)),
      undo: undo,
      reviewAttachmentsEnabled: reviewAttachmentsEnabled,
      localMediaScope: localMediaScope,
      onLocalMediaReaction: onLocalMediaReaction,
      onMissingCommunityWork: onMissingCommunityWork,
    ),
  );
  if (context.mounted && details == 'details') onOpenDetails?.call();
}

class EpisodeDetailsCard extends StatefulWidget {
  const EpisodeDetailsCard({
    super.key,
    required this.entry,
    required this.number,
    required this.future,
    this.prefs,
    this.loadEpisode,
    this.readEpisodeCache = true,
    this.canOpenDetails = false,
    this.onWatched,
    this.onReaction,
    this.onFavorite,
    this.undo,
    this.reviewAttachmentsEnabled = false,
    this.localMediaScope,
    this.onLocalMediaReaction,
    this.onMissingCommunityWork,
  });
  final MediaEntry entry;
  final int number;
  final Future<EpisodeInfo?> future;
  final SharedPreferences? prefs;
  final Future<EpisodeInfo?> Function(int)? loadEpisode;
  final bool readEpisodeCache;
  final bool canOpenDetails;
  final EpisodeUndoSession? undo;
  final bool reviewAttachmentsEnabled;
  final LocalReviewMediaScope? localMediaScope;
  final Future<bool> Function(
    int,
    double,
    String,
    String,
    bool,
    LocalReviewMediaChange,
  )?
  onLocalMediaReaction;
  final Future<bool> Function(String)? onMissingCommunityWork;
  final Future<bool> Function(int episode, int? minutes, bool value)? onWatched;
  final Future<bool> Function(int episode, bool value)? onFavorite;
  final Future<bool> Function(
    int episode,
    double rating,
    String review,
    String emotion,
    bool privateReview,
  )?
  onReaction;

  @override
  State<EpisodeDetailsCard> createState() => _EpisodeDetailsCardState();
}

class _EpisodeDetailsCardState extends State<EpisodeDetailsCard> {
  late MediaEntry entry = MediaEntry.fromJson(widget.entry.toJson());
  late int number = widget.number;
  late Future<EpisodeInfo?> pending = widget.future;
  final loaded = <int, Future<EpisodeInfo?>>{};
  late bool watched = entry.watchedEpisodes.contains(number);
  late String emotion = entry.subEmotions['episode:$number'] ?? '';
  late double rating = entry.subRatings['episode:$number'] ?? 0;
  late bool privateReview = entry.privateEpisodeReviews.contains(number);
  late final review = TextEditingController(
    text: entry.subReviews['episode:$number'] ?? '',
  );
  double drag = 0;
  int slideDirection = 1;
  bool get canPrevious => widget.loadEpisode != null && number > 1;
  bool get canNext =>
      widget.loadEpisode != null &&
      (entry.total > 0
          ? number < entry.total
          : number < widget.number ||
                entry.watchedEpisodes.any((episode) => episode > number));

  Future<void> navigate(int direction) async {
    if (busy || (direction < 0 ? !canPrevious : !canNext)) {
      return;
    }
    if (!await saveReaction() || !mounted) return;
    setState(() {
      slideDirection = direction;
      number += direction;
      final target = number;
      pending = loaded.putIfAbsent(target, () async {
        try {
          return await widget.loadEpisode!(target);
        } catch (_) {
          return null;
        }
      });
      watched = entry.watchedEpisodes.contains(number);
      emotion = entry.subEmotions['episode:$number'] ?? '';
      rating = entry.subRatings['episode:$number'] ?? 0;
      review.text = entry.subReviews['episode:$number'] ?? '';
      privateReview = entry.privateEpisodeReviews.contains(number);
      dirty = false;
      error = '';
    });
  }

  Future<void> toggleEpisodeFavorite() async {
    if (busy || widget.onFavorite == null) return;
    final value = !entry.favoriteEpisodes.contains(number);
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final ok = await widget.onFavorite!(number, value);
      if (mounted) {
        setState(() {
          if (ok) {
            entry.setEpisodeFavorite(number, value);
          } else {
            error = 'Não foi possível salvar o favorito.';
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível salvar o favorito.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> shareEpisode() async {
    if (busy || !watched || !await saveReaction() || !mounted) return;
    final records = entry.history.where((record) => record.episode == number);
    await openShareCard(
      context,
      entry,
      record: records.isEmpty ? null : records.last,
      episodeNumber: number,
    );
  }

  bool busy = false;
  bool dirty = false;
  String error = '';

  @override
  void initState() {
    super.initState();
    loaded[number] = pending;
    if (widget.prefs != null) EpisodeCache.updates.addListener(cacheChanged);
  }

  void cacheChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    EpisodeCache.updates.removeListener(cacheChanged);
    review.dispose();
    super.dispose();
  }

  Future<void> undoChange() async {
    if (busy || dirty || widget.undo == null) return;
    setState(() => busy = true);
    try {
      final restored = await widget.undo!.undo();
      if (!mounted) return;
      setState(() {
        if (restored == null) {
          error = 'Não foi possível desfazer esta alteração.';
          return;
        }
        entry = restored;
        watched = entry.watchedEpisodes.contains(number);
        final key = 'episode:$number';
        emotion = entry.subEmotions[key] ?? '';
        rating = entry.subRatings[key] ?? 0;
        review.text = entry.subReviews[key] ?? '';
        privateReview = entry.privateEpisodeReviews.contains(number);
        error = '';
      });
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível desfazer esta alteração.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> mark(int? minutes) async {
    if (busy || widget.onWatched == null) return;
    if (!await saveReaction() || !mounted) return;
    final value = !watched;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final ok = await widget.onWatched!(number, minutes, value);
      if (mounted) {
        setState(() {
          if (ok) {
            watched = value;
            entry.setEpisodeWatched(
              number,
              value,
              at: DateTime.now(),
              minutes: minutes,
            );
          }
          if (!ok) error = 'Não foi possível registrar o episódio.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível registrar o episódio.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _updateReactionDirty() {
    final key = 'episode:$number';
    dirty =
        rating != (entry.subRatings[key] ?? 0) ||
        emotion != (entry.subEmotions[key] ?? '') ||
        review.text.trim() != (entry.subReviews[key] ?? '').trim() ||
        privateReview != entry.privateEpisodeReviews.contains(number);
  }

  Future<void> _openReviewComposer() async {
    if (busy || !watched || widget.onReaction == null) return;
    if (!await saveReaction() || !mounted) return;
    final target = number;
    await openCommunityReviewComposer(
      context,
      entry,
      episode: target,
      onSyncReview: widget.reviewAttachmentsEnabled
          ? widget.onMissingCommunityWork
          : null,
      allowReviewAttachments: widget.reviewAttachmentsEnabled,
      localMediaScope: widget.localMediaScope,
      onSaveLocalMedia: widget.onLocalMediaReaction == null
          ? null
          : (_, text, isPrivate, _, media) async {
              if (!mounted || busy || !watched || number != target) {
                return false;
              }
              final previousText = review.text;
              final previousPrivacy = privateReview;
              setState(() {
                review.text = text;
                privateReview = isPrivate;
                _updateReactionDirty();
              });
              final saved = await saveReaction(media: media);
              if (!saved && mounted && number == target) {
                setState(() {
                  review.text = previousText;
                  privateReview = previousPrivacy;
                  _updateReactionDirty();
                });
              }
              return saved;
            },
      onSaveReview: (_, text, isPrivate) async {
        if (!mounted || busy || !watched || number != target) return false;
        final previousText = review.text;
        final previousPrivacy = privateReview;
        setState(() {
          review.text = text;
          privateReview = isPrivate;
          _updateReactionDirty();
        });
        final saved = await saveReaction();
        if (!saved && mounted && number == target) {
          setState(() {
            review.text = previousText;
            privateReview = previousPrivacy;
            _updateReactionDirty();
          });
        }
        return saved;
      },
    );
  }

  Future<void> _showPreviousLocalReview() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Resenha anterior'),
      scrollable: true,
      content: SelectableText(review.text),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );

  Future<bool> saveReaction({LocalReviewMediaChange? media}) async {
    if ((!dirty && media == null) || !watched || widget.onReaction == null) {
      return media == null;
    }
    if (busy) return false;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final ok = media == null
          ? await widget.onReaction!(
              number,
              rating,
              review.text.trim(),
              emotion,
              privateReview,
            )
          : await (widget.onLocalMediaReaction?.call(
                  number,
                  rating,
                  review.text.trim(),
                  emotion,
                  privateReview,
                  media,
                ) ??
                Future.value(false));
      if (mounted) {
        setState(() {
          dirty = !ok;
          if (ok) {
            final key = 'episode:$number';
            entry.subRatings[key] = rating;
            entry.subReviews[key] = review.text.trim();
            entry.subEmotions[key] = emotion;
            if (privateReview) {
              entry.privateEpisodeReviews.add(number);
            } else {
              entry.privateEpisodeReviews.remove(number);
            }
          }
          if (!ok) error = 'Não foi possível salvar a avaliação.';
        });
      }
      return ok;
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível salvar a avaliação.');
      }
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hidden = hideEpisodeSpoilers(widget.prefs, watched);
    final reacted =
        emotion.isNotEmpty || rating > 0 || review.text.trim().isNotEmpty;
    final checkColor = !watched
        ? colors.onSurfaceVariant
        : reacted && !dirty
        ? (Theme.of(context).brightness == Brightness.dark
              ? Colors.greenAccent.shade200
              : Colors.green.shade800)
        : colors.primary;
    return PopScope(
      canPop: !busy && !dirty,
      child: AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        title: Text(widget.entry.title),
        content: SizedBox(
          width: 420,
          child: FutureBuilder<EpisodeInfo?>(
            future: pending,
            builder: (context, snapshot) {
              final cached = !widget.readEpisodeCache || widget.prefs == null
                  ? null
                  : EpisodeCache(widget.prefs!)
                        .read(entry, number, stale: true);
              final result = snapshot.connectionState == ConnectionState.done
                  ? snapshot.data
                  : null;
              final episode = cached == null
                  ? result
                  : result == null
                  ? cached
                  : mergeEpisode(cached, result);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => drag = 0,
                onHorizontalDragUpdate: (details) => drag += details.delta.dx,
                onHorizontalDragEnd: (_) {
                  if (drag.abs() >= 45) navigate(drag < 0 ? 1 : -1);
                },
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(number),
                  tween: Tween(
                    begin: number == widget.number && loaded.length == 1
                        ? 0.0
                        : 1.0,
                    end: 0.0,
                  ),
                  duration: Duration(
                    milliseconds: MediaQuery.disableAnimationsOf(context)
                        ? 0
                        : 250,
                  ),
                  curve: Curves.easeOutCubic,
                  builder: (context, offset, child) => ClipRect(
                    child: FractionalTranslation(
                      translation: Offset(offset * slideDirection, 0),
                      child: child,
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (watched ||
                            widget.onFavorite != null ||
                            (episode?.image.startsWith('https://') ??
                                false)) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (hidden)
                                    ColoredBox(
                                      color: colors.surfaceContainerHighest,
                                      child: const Center(
                                        child: Icon(
                                          Icons.visibility_off_outlined,
                                          size: 36,
                                        ),
                                      ),
                                    )
                                  else if (episode?.image.startsWith(
                                        'https://',
                                      ) ??
                                      false)
                                    CachedNetworkImage(
                                      imageUrl: episode!.image,
                                      memCacheWidth:
                                          (420 *
                                                  MediaQuery.devicePixelRatioOf(
                                                    context,
                                                  ))
                                              .round()
                                              .clamp(420, 1440)
                                              .toInt(),
                                      fit: BoxFit.cover,
                                      placeholder: (_, _) =>
                                          const SkeletonBlock(height: 120),
                                      errorWidget: (_, _, _) => const Icon(
                                        Icons.image_not_supported_outlined,
                                      ),
                                    )
                                  else if (snapshot.connectionState !=
                                      ConnectionState.done)
                                    const SkeletonBlock(height: 120)
                                  else
                                    ColoredBox(
                                      color: colors.surfaceContainerHighest,
                                      child: const Icon(Icons.movie_outlined),
                                    ),
                                  if (widget.onFavorite != null)
                                    Positioned(
                                      top: 8,
                                      left: 8,
                                      child: IconButton.filledTonal(
                                        style:
                                            entry.favoriteEpisodes.contains(
                                              number,
                                            )
                                            ? IconButton.styleFrom(
                                                backgroundColor: colors.primary,
                                                foregroundColor:
                                                    colors.onPrimary,
                                              )
                                            : null,
                                        tooltip:
                                            entry.favoriteEpisodes.contains(
                                              number,
                                            )
                                            ? 'Remover episódio dos favoritos'
                                            : 'Favoritar episódio',
                                        onPressed: busy
                                            ? null
                                            : toggleEpisodeFavorite,
                                        icon: Icon(
                                          entry.favoriteEpisodes.contains(
                                                number,
                                              )
                                              ? Icons.favorite_rounded
                                              : Icons.favorite_border_rounded,
                                        ),
                                      ),
                                    ),
                                  if (watched)
                                    Positioned(
                                      top: 8,
                                      right: 8,
                                      child: IconButton.filled(
                                        tooltip:
                                            'Compartilhar episódio assistido',
                                        onPressed: busy ? null : shareEpisode,
                                        icon: const Icon(Icons.share_rounded),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final compact =
                                constraints.maxWidth < 360 ||
                                MediaQuery.textScalerOf(context).scale(1) >=
                                    1.5;
                            final title = Text(
                              episode?.label ?? 'Episódio $number',
                              style: Theme.of(context).textTheme.titleLarge,
                            );
                            final previous = widget.loadEpisode == null
                                ? null
                                : IconButton(
                                    tooltip: 'Episódio anterior',
                                    onPressed: busy || !canPrevious
                                        ? null
                                        : () => navigate(-1),
                                    icon: const Icon(
                                      Icons.chevron_left_rounded,
                                    ),
                                  );
                            final next = widget.loadEpisode == null
                                ? null
                                : IconButton(
                                    tooltip: 'Próximo episódio',
                                    onPressed: busy || !canNext
                                        ? null
                                        : () => navigate(1),
                                    icon: const Icon(
                                      Icons.chevron_right_rounded,
                                    ),
                                  );
                            final watchButton = widget.onWatched == null
                                ? null
                                : IconButton(
                                    tooltip: watched
                                        ? 'Desmarcar assistido'
                                        : 'Marcar assistido',
                                    onPressed: busy
                                        ? null
                                        : () => mark(episode?.minutes),
                                    disabledColor: checkColor,
                                    color: checkColor,
                                    icon: Icon(
                                      watched
                                          ? Icons.check_circle_rounded
                                          : Icons.check_circle_outline_rounded,
                                      size: 32,
                                    ),
                                  );
                            final community = CommunityReviewButton(
                              entry: entry,
                              iconOnly: true,
                              iconStyle: IconButton.styleFrom(
                                minimumSize: const Size.square(48),
                              ),
                              episode: number,
                              onMissingWork: widget.onMissingCommunityWork,
                              readEntry: () => entry,
                              key: ValueKey('community-$number'),
                              beforeOpen: () async {
                                if (busy) return false;
                                return saveReaction();
                              },
                            );
                            if (compact) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  title,
                                  const SizedBox(height: MiauSpacing.buttonGap),
                                  Wrap(
                                    spacing: MiauSpacing.buttonGap,
                                    runSpacing: MiauSpacing.buttonGap,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      ?previous,
                                      ?next,
                                      ?watchButton,
                                      community,
                                    ],
                                  ),
                                ],
                              );
                            }
                            return Row(
                              spacing: MiauSpacing.buttonGap,
                              children: [
                                ?previous,
                                Expanded(child: title),
                                ?next,
                                ?watchButton,
                                community,
                              ],
                            );
                          },
                        ),
                        if (!hidden &&
                            episode != null &&
                            episode.title.isNotEmpty)
                          Text(
                            episode.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        if (entry.id.startsWith('tmdb:tv:') ||
                            entry.id.startsWith('tvmaze:'))
                          if (episode?.externalRating != null ||
                              snapshot.connectionState == ConnectionState.done)
                            EpisodeExternalRatingLine(
                              rating: episode?.externalRating,
                            ),
                        if (episode?.minutes != null)
                          Text('Duração: ${episode!.minutes} min'),
                        const SizedBox(height: 12),
                        Text(
                          'Sinopse do episódio',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (hidden)
                          const Text(
                            'Sinopse protegida até marcar o episódio como assistido.',
                          )
                        else if (snapshot.connectionState !=
                                ConnectionState.done &&
                            (episode?.synopsis.isEmpty ?? true))
                          const SynopsisSkeleton()
                        else
                          Text(
                            episode != null && episode.synopsis.isNotEmpty
                                ? episode.synopsis
                                : 'Sinopse deste episódio indisponível.',
                          ),
                        if (!hidden &&
                            episode != null &&
                            episode.synopsis.isNotEmpty &&
                            episode.synopsisSource.isNotEmpty)
                          Text(
                            'Fonte da sinopse: ${episode.synopsisSource}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        if (watched && widget.onReaction != null) ...[
                          const Divider(height: 24),
                          const Text('Como você se sentiu?'),
                          EmotionPicker(
                            selected: emotion,
                            onChanged: (value) {
                              if (!busy) {
                                setState(() {
                                  emotion = value;
                                  _updateReactionDirty();
                                });
                              }
                            },
                          ),
                          const SizedBox(height: 12),
                          Center(
                            child: RatingStars(
                              rating: rating,
                              onChanged: (value) {
                                if (!busy) {
                                  setState(() {
                                    rating = value;
                                    _updateReactionDirty();
                                  });
                                }
                              },
                            ),
                          ),
                          TextButton(
                            onPressed: busy || rating == 0
                                ? null
                                : () => setState(() {
                                    rating = 0;
                                    _updateReactionDirty();
                                  }),
                            child: const Text('Remover nota'),
                          ),
                          const SizedBox(height: MiauSpacing.buttonGap),
                          if (socialCatalogId(entry).isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: busy ? null : _openReviewComposer,
                              icon: const Icon(Icons.edit_note_rounded),
                              label: const Text('Resenha'),
                            )
                          else if (review.text.trim().isNotEmpty)
                            TextButton.icon(
                              onPressed: busy ? null : _showPreviousLocalReview,
                              icon: const Icon(Icons.history_rounded),
                              label: const Text('Resenha anterior'),
                            ),
                          const SizedBox(height: 8),
                          Wrap(
                            alignment: WrapAlignment.end,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: MiauSpacing.buttonGap,
                            runSpacing: MiauSpacing.buttonGap,
                            children: [
                              ReviewVisibilityButton(
                                isPrivate: privateReview,
                                onChanged: busy
                                    ? null
                                    : (value) async {
                                        if (await confirmLegacyReviewVisibility(
                                              context,
                                              wasPrivate: privateReview,
                                              nextPrivate: value,
                                              legacyText: review.text,
                                            ) &&
                                            mounted) {
                                          setState(() {
                                            privateReview = value;
                                            _updateReactionDirty();
                                          });
                                        }
                                      },
                              ),
                              FilledButton(
                                onPressed: busy || !dirty
                                    ? null
                                    : () async {
                                        await saveReaction();
                                      },
                                child: Text(
                                  !dirty && reacted
                                      ? 'Avaliação salva'
                                      : 'Salvar avaliação',
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (busy) const LinearProgressIndicator(),
                        if (error.isNotEmpty)
                          Text(error, style: TextStyle(color: colors.error)),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        actions: [
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: MiauSpacing.buttonGap,
            runSpacing: MiauSpacing.buttonGap,
            children: [
              if (widget.undo?.available == true)
                MiauFeedbackIcon(
                  icon: Icons.undo_rounded,
                  tooltip: 'Desfazer',
                  onPressed: busy || dirty ? null : undoChange,
                ),
              if (widget.canOpenDetails)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: busy
                      ? null
                      : () async {
                          if (await saveReaction() && context.mounted) {
                            Navigator.pop(context, 'details');
                          }
                        },
                  child: const Text('Detalhes da obra'),
                ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: busy
                    ? null
                    : () async {
                        if (await saveReaction() && context.mounted) {
                          Navigator.pop(context);
                        }
                      },
                child: const Text('Fechar'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

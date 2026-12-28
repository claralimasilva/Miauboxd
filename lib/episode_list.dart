import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_action_feedback.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'mal_catalog_api.dart';
import 'miau_spacing.dart';
import 'shared_catalog.dart';
import 'catalog_screen.dart';
import 'library.dart';
import 'loading_skeleton.dart';
import 'emotions.dart';
import 'rating_stars.dart';
import 'episode_preview.dart';
import 'episode_external_rating.dart';
import 'experience_preferences.dart';
import 'work_availability.dart';
import 'social_review_widgets.dart';

class EpisodeRow {
  const EpisodeRow(
    this.absolute,
    this.season,
    this.number, {
    this.title = '',
    this.synopsis = '',
    this.date = '',
    this.minutes,
    this.image = '',
    this.isChapter = false,
    this.hasChapterIdentity = true,
    this.externalRating,
  });

  final int absolute;
  final int season;
  final int number;
  final String title;
  final String synopsis;
  final String date;
  final int? minutes;
  final String image;
  final bool isChapter;
  final bool hasChapterIdentity;
  final EpisodeExternalRating? externalRating;

  /// Absolute position may change after a season list is refreshed.
  /// Never attach an external score to a different episode label.
  EpisodeInfo checkExternalRating(EpisodeInfo info) {
    final matching = hasChapterIdentity && info.label == 'T$season · E$number';
    final confirmed = matching ? externalRating ?? info.externalRating : null;
    if (identical(confirmed, info.externalRating)) return info;
    return EpisodeInfo(
      info.label,
      info.title,
      info.synopsis,
      minutes: info.minutes,
      image: info.image,
      synopsisSource: info.synopsisSource,
      externalRating: confirmed,
    );
  }

  EpisodeInfo chapterPreview(EpisodeInfo? cached, {required String source}) {
    // A local tracking placeholder has no confirmed season/episode identity.
    // Its synthetic T1/E number must never match cached provider metadata.
    if (!hasChapterIdentity) return EpisodeInfo('Capítulo $absolute', '', '');
    final label = 'T$season · E$number';
    final matching = cached?.label == label ? cached : null;
    final catalogInfo = EpisodeInfo(
      label,
      title,
      synopsis,
      minutes: minutes,
      image: image,
      synopsisSource: synopsis.isEmpty ? '' : source,
      externalRating: externalRating,
    );
    return matching == null
        ? catalogInfo
        : checkExternalRating(mergeEpisode(catalogInfo, matching));
  }
}

bool _hasSoapGenre(MediaEntry entry) =>
    entry.kind == MediaKind.series &&
    entry.genres.any(
      (genre) => const {
        'novela',
        'soap',
        'soap opera',
        'telenovela',
      }.contains(genre.trim().toLowerCase()),
    );

String episodeStill(Object? path) => path is String && path.startsWith('/')
    ? 'https://image.tmdb.org/t/p/w300$path'
    : '';

Future<List<EpisodeRow>> loadEpisodes(
  Catalog catalog,
  MediaEntry entry, {
  String tmdb = '',
}) async {
  tmdb = catalogAccessKey(tmdb);
  var id = entry.id.split(':').last;
  var knownTotal = entry.total;
  var mal = entry.id.startsWith('mal:');
  if (entry.id.startsWith('anilist:')) {
    try {
      final response = await catalog.client
          .post(
            Uri.https('graphql.anilist.co', '/'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'query': r'query($id:Int){Media(id:$id,type:ANIME){idMal episodes nextAiringEpisode{episode}}}',
              'variables': {'id': int.parse(id)},
            }),
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = jsonDecode(catalogJsonBody(response)) as JsonMap;
        final media = (data['data'] as JsonMap?)?['Media'] as JsonMap?;
        final total = media?['episodes'] as int?;
        final next =
            (media?['nextAiringEpisode'] as JsonMap?)?['episode'] as int?;
        if (total != null && total > knownTotal) {
          knownTotal = total;
        } else if (next != null && next - 1 > knownTotal) {
          knownTotal = next - 1;
        }
        final malId = media?['idMal'];
        if (malId is int && malId > 0) {
          id = '$malId';
          mal = true;
        }
      }
    } catch (_) {
      // Keep known local episode counts.
    }
  }
  final rows = <EpisodeRow>[];
  var isChapter = _hasSoapGenre(entry);
  if (entry.id.startsWith('tvmaze:')) {
    final data = await catalog.get(
      Uri.https('api.tvmaze.com', '/shows/$id/episodes'),
    ) as List;
    for (final row in data.cast<JsonMap>()) {
      final season = row['season'] as int? ?? 1;
      final number = row['number'] as int?;
      if (season <= 0 || number == null || number <= 0) continue;
      rows.add(
        EpisodeRow(
          rows.length + 1,
          season,
          number,
          title: cleanEpisodeTitle(row['name']),
          synopsis: cleanText(row['summary']),
          isChapter: isChapter,
          externalRating: row['season'] is int
              ? EpisodeExternalRating.tvmaze(row)
              : null,
          date: cleanText(row['airdate']),
          minutes: row['runtime'] as int?,
          image: cleanText(
            (row['image'] as JsonMap?)?['medium'] ??
                (row['image'] as JsonMap?)?['original'],
          ),
        ),
      );
    }
  } else if (entry.id.startsWith('tmdb:tv:') && tmdb.isNotEmpty) {
    final show = await catalog.get(
      Uri.https('api.themoviedb.org', '/3/tv/$id', {
        'api_key': tmdb,
        'language': 'pt-BR',
      }),
    ) as JsonMap;
    isChapter =
        isChapter ||
        (entry.kind == MediaKind.series &&
            (show['genres'] as List? ?? const []).whereType<JsonMap>().any(
              (genre) => genre['id'] == 10766,
            ));
    final seasons = (show['seasons'] as List).cast<JsonMap>()
      ..sort(
        (a, b) =>
            (a['season_number'] as int).compareTo(b['season_number'] as int),
      );
    for (final season in seasons) {
      final number = season['season_number'] as int;
      if (number <= 0) continue;
      final path = '/3/tv/$id/season/$number';
      final data = await catalog.get(
        Uri.https('api.themoviedb.org', path, {
          'api_key': tmdb,
          'language': 'pt-BR',
        }),
      ) as JsonMap;
      final episodes = (data['episodes'] as List).cast<JsonMap>()
        ..sort(
          (a, b) => (a['episode_number'] as int).compareTo(
            b['episode_number'] as int,
          ),
        );
      Map<int, JsonMap> english = {};
      if (episodes.any((row) => cleanText(row['overview']).isEmpty)) {
        try {
          final fallback = await catalog.get(
            Uri.https('api.themoviedb.org', path, {
              'api_key': tmdb,
              'language': 'en-US',
            }),
          ) as JsonMap;
          english = {
            for (final row in (fallback['episodes'] as List).cast<JsonMap>())
              row['episode_number'] as int: row,
          };
        } catch (_) {
          // Keep available localized metadata.
        }
      }
      for (final row in episodes) {
        final episode = row['episode_number'] as int;
        rows.add(
          EpisodeRow(
            rows.length + 1,
            number,
            episode,
            title: preferredTitle(
              cleanEpisodeTitle(row['name']),
              cleanEpisodeTitle(english[episode]?['name']),
            ),
            synopsis: preferredTitle(
              row['overview'],
              english[episode]?['overview'],
            ),
            isChapter: isChapter,
            externalRating: row['season_number'] == number && episode > 0
                ? EpisodeExternalRating.tmdb(row)
                : null,
            date: cleanText(row['air_date']),
            minutes: row['runtime'] as int?,
            image: episodeStill(
              row['still_path'] ?? english[episode]?['still_path'],
            ),
          ),
        );
      }
    }
  } else if (mal) {
    if (knownTotal == 0) {
      try {
        final info =
            await catalog
                    .get(tenraiUri('/anime/$id'))
                    .timeout(const Duration(seconds: 5))
                as JsonMap;
        knownTotal = (info['data'] as JsonMap?)?['episodes'] as int? ?? 0;
      } catch (_) {
        // Keep the available episode list.
      }
    }
    // Keep any successful pages if Tenrai rate limits or fails later.
    for (var page = 1; page <= 20; page++) {
      try {
        final data =
            await catalog
                    .get(tenraiUri('/anime/$id/episodes', {'page': '$page'}))
                    .timeout(const Duration(seconds: 5))
                as JsonMap;
        final items = data['data'];
        if (items is! List) break;
        for (final value in items) {
          if (value is! Map<String, dynamic>) continue;
          final number = int.tryParse('${value['mal_id']}');
          if (number == null || number < 1) continue;
          rows.add(
            EpisodeRow(
              number,
              1,
              number,
              title: cleanEpisodeTitle(value['title']),
              date: cleanText(value['aired']).split('T').first,
            ),
          );
        }
        if ((data['pagination'] as JsonMap?)?['has_next_page'] != true ||
            items.isEmpty) {
          break;
        }
      } catch (_) {
        break;
      }
    }
  }
  if (entry.kind == MediaKind.anime) {
    // AniList-only and unavailable Jikan metadata still allow local tracking.
    final indexed = {for (final row in rows) row.absolute: row};
    final known = [
      knownTotal,
      entry.progress,
      ...entry.watchedEpisodes,
      ...indexed.keys,
    ].fold(0, (a, b) => a > b ? a : b);
    return [
      for (var number = 1; number <= known; number++)
        indexed[number] ?? EpisodeRow(number, 1, number),
    ];
  }
  if (rows.isEmpty && entry.total > 0) {
    return [
      for (var i = 1; i <= entry.total; i++)
        EpisodeRow(i, 1, i, isChapter: isChapter, hasChapterIdentity: false),
    ];
  }
  return rows;
}

bool supportsEpisodeRatingHeatmap(MediaEntry entry) =>
    entry.episodic &&
    (entry.id.startsWith('tmdb:tv:') || entry.id.startsWith('tvmaze:'));

/// Read-only drawer. Fetch the existing show/season list only when expanded,
/// never query one endpoint per cell and never change viewing progress.
class EpisodeRatingHeatmapPanel extends StatefulWidget {
  const EpisodeRatingHeatmapPanel({
    super.key,
    required this.entry,
    required this.prefs,
    this.loader,
  });

  final MediaEntry entry;
  final SharedPreferences prefs;
  final Future<List<EpisodeRow>> Function()? loader;

  @override
  State<EpisodeRatingHeatmapPanel> createState() =>
      _EpisodeRatingHeatmapPanelState();
}

class _EpisodeRatingHeatmapPanelState extends State<EpisodeRatingHeatmapPanel> {
  Future<List<EpisodeRow>>? pending;

  Future<List<EpisodeRow>> load() async {
    if (widget.loader != null) return widget.loader!();
    final client = ApiCacheClient(http.Client(), widget.prefs);
    try {
      final key = widget.entry.id.startsWith('tmdb:')
          ? await storage.read(key: 'tmdb') ?? ''
          : '';
      return await loadEpisodes(
        Catalog(client),
        widget.entry,
        tmdb: key,
      ).timeout(const Duration(seconds: 25));
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: const ValueKey('episode-rating-heatmap'),
    title: const Text('Notas dos episódios'),
    subtitle: const Text('Mapa de avaliações por temporada'),
    leading: const Icon(Icons.grid_view_rounded),
    maintainState: true,
    onExpansionChanged: (expanded) {
      if (expanded && pending == null) {
        setState(() {
          pending = load();
        });
      }
    },
    children: [
      if (pending != null)
        FutureBuilder<List<EpisodeRow>>(
          future: pending,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError) {
              return TextButton(
                onPressed: () => setState(() {
                  pending = load();
                }),
                child: const Text('Tentar novamente'),
              );
            }
            final rows = snapshot.data ?? const <EpisodeRow>[];
            final confirmed = rows.where(
              (row) =>
                  row.hasChapterIdentity && row.season > 0 && row.number > 0,
            );
            final groups = <int, List<EpisodeRow>>{};
            for (final row in confirmed) {
              (groups[row.season] ??= []).add(row);
            }
            if (groups.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Notas dos episódios indisponíveis no catálogo.'),
              );
            }
            final seasons = groups.keys.toList()..sort();
            final source = widget.entry.id.startsWith('tmdb:')
                ? 'TMDB'
                : 'TVmaze (CC BY-SA)';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Fonte: $source · escore de 0 a 10. Toque para ver a nota e o número de votos quando disponível.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.builder(
                    shrinkWrap: true,
                    primary: false,
                    padding: const EdgeInsets.all(12),
                    itemCount: seasons.length,
                    itemBuilder: (context, i) {
                      final season = seasons[i];
                      final group = groups[season]!
                        ..sort((a, b) => a.number.compareTo(b.number));
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text('Temporada $season'),
                          ),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final row in group)
                                _ratingCell(context, row),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
    ],
  );

  Widget _ratingCell(BuildContext context, EpisodeRow row) {
    final rating = row.externalRating;
    final colors = Theme.of(context).colorScheme;
    final background = episodeRatingColor(colors, rating);
    final foreground =
        ThemeData.estimateBrightnessForColor(background) == Brightness.dark
        ? Colors.white
        : Colors.black;
    final label =
        'Temporada ${row.season}, episódio ${row.number}: '
        '${rating?.description ?? 'Sem nota'}';
    void showRating() {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('T${row.season} · E${row.number}'),
          content: EpisodeExternalRatingLine(rating: rating),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fechar'),
            ),
          ],
        ),
      );
    }

    return Semantics(
      button: true,
      label: label,
      onTap: showRating,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            key: ValueKey('rating-episode-${row.season}-${row.number}'),
            borderRadius: BorderRadius.circular(8),
            onTap: showRating,
            child: SizedBox(
              width: 52,
              height: 48,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('E${row.number}', style: TextStyle(color: foreground)),
                  Text(
                    rating?.score == null ? '—' : rating!.shortLabel,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WorkDetailsHeader extends StatelessWidget {
  const WorkDetailsHeader({super.key, required this.entry});

  final MediaEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final poster = entry.poster;
    final synopsis = cleanText(entry.synopsis);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (poster.startsWith('https://')) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: CachedNetworkImage(
                imageUrl: poster,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                memCacheWidth:
                    (MediaQuery.sizeOf(context).width *
                            MediaQuery.devicePixelRatioOf(context))
                        .clamp(1, 1280)
                        .round(),
                placeholder: (_, _) => const SkeletonBlock(height: 180),
                errorWidget: (_, _, _) => ColoredBox(
                  color: colors.surfaceContainerHighest,
                  child: const Center(
                    child: Icon(Icons.movie_outlined, size: 48),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
        Text(entry.title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text('Sinopse', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          synopsis.isEmpty ? 'Sinopse indisponível.' : synopsis,
          style: theme.textTheme.bodyMedium,
        ),
        if (entry.source.isNotEmpty) WorkAvailabilityPanel(entry: entry),
        const SizedBox(height: 16),
      ],
    );
  }
}

class EpisodeListPage extends StatefulWidget {
  const EpisodeListPage({
    super.key,
    required this.entry,
    required this.prefs,
    this.onMissingCommunityWork,
  });
  final Future<bool> Function(String)? onMissingCommunityWork;

  final MediaEntry entry;
  final SharedPreferences prefs;

  @override
  State<EpisodeListPage> createState() => _EpisodeListPageState();
}

class _EpisodeListPageState extends State<EpisodeListPage> {
  late MediaEntry entry = MediaEntry.fromJson(widget.entry.toJson());
  late final client = ApiCacheClient(http.Client(), widget.prefs);
  late Future<List<EpisodeRow>> pending = load();

  Future<List<EpisodeRow>> load() async {
    final key = entry.id.startsWith('tmdb:')
        ? await storage.read(key: 'tmdb') ?? ''
        : '';
    return loadEpisodes(
      Catalog(client),
      entry,
      tmdb: key,
    ).timeout(const Duration(seconds: 25));
  }

  @override
  void dispose() {
    client.close();
    queue.clear();
    for (final revision in revisions.values) {
      revision.dispose();
    }
    super.dispose();
  }

  final cacheRows = <int, EpisodeRow>{};
  final fetching = <int, Future<EpisodeInfo?>>{};
  final expandedSeasons = <int>{};
  final warmedEpisodes = <int>{};
  final revisions = <int, ValueNotifier<int>>{};
  ValueNotifier<int> episodeRevision(int number) =>
      revisions.putIfAbsent(number, () => ValueNotifier<int>(0));
  void notifyEpisode(int number) {
    if (mounted) {
      final revision = revisions[number];
      if (revision != null) revision.value++;
    }
  }

  final episodeCache = <int, EpisodeInfo>{};
  bool warming = false;
  final queue = <EpisodeRow>[];

  EpisodeInfo chapterPreview(EpisodeRow row) => row.chapterPreview(
    row.hasChapterIdentity
        ? EpisodeCache(widget.prefs).read(entry, row.absolute, stale: true)
        : null,
    source: entry.id.startsWith('tvmaze:') ? 'TVmaze (CC BY-SA)' : 'TMDB',
  );

  EpisodeRow enriched(EpisodeRow row) {
    final info =
        EpisodeCache(widget.prefs).read(entry, row.absolute, stale: true) ??
        episodeCache[row.absolute];
    if (info == null) return row;
    return EpisodeRow(
      row.absolute,
      row.season,
      row.number,
      title: preferredTitle(
        cleanEpisodeTitle(info.title),
        cleanEpisodeTitle(row.title),
      ),
      synopsis: preferredTitle(info.synopsis, row.synopsis),
      date: row.date,
      minutes: info.minutes ?? row.minutes,
      image: preferredTitle(info.image, row.image),
      externalRating: row.externalRating,
    );
  }

  Future<EpisodeInfo?> episode(int number, {bool background = false}) {
    final confirmedRow = cacheRows[number];
    final row = confirmedRow ?? EpisodeRow(number, 1, number);
    EpisodeInfo checked(EpisodeInfo info) =>
        confirmedRow?.checkExternalRating(info) ?? info;
    final cache = EpisodeCache(widget.prefs);
    final cached = cache.read(entry, number);
    if (cached != null) return Future.value(checked(cached));
    final generation = ApiCacheClient.episodeGeneration;
    return fetching.putIfAbsent(number, () async {
      try {
        if (row.synopsis.isNotEmpty && row.image.isNotEmpty) {
          final info = EpisodeInfo(
            entry.kind == MediaKind.anime
                ? 'Episódio $number'
                : 'T${row.season} · E${row.number}',
            row.title,
            row.synopsis,
            minutes: row.minutes,
            image: row.image,
            externalRating: row.externalRating,
          );
          await cache.store(entry, number, info);
          if (generation != ApiCacheClient.episodeGeneration) return null;
          if (mounted) episodeCache[number] = info;
          return info;
        }
        final key = entry.kind == MediaKind.series
            ? await storage.read(key: 'tmdb') ?? ''
            : '';
        final backgroundClient = background
            ? ApiCacheClient(http.Client(), widget.prefs, background: true)
            : null;
        EpisodeInfo? info;
        try {
          info = await nextEpisode(
            Catalog(backgroundClient ?? client),
            entry,
            tmdb: key,
            episodeNumber: number,
          );
        } finally {
          backgroundClient?.close();
        }
        if (generation != ApiCacheClient.episodeGeneration) return null;
        final merged = checked(
          EpisodeInfo(
            info?.label ??
                (entry.kind == MediaKind.anime
                    ? 'Episódio $number'
                    : 'T${row.season} · E${row.number}'),
            preferredTitle(
              cleanEpisodeTitle(info?.title),
              cleanEpisodeTitle(row.title),
            ),
            preferredTitle(info?.synopsis, row.synopsis),
            minutes: info?.minutes ?? row.minutes,
            image: preferredTitle(info?.image, row.image),
            synopsisSource: info?.synopsisSource ?? '',
            externalRating: info?.externalRating,
          ),
        );
        final mismatchedLabel =
            confirmedRow != null &&
            supportsEpisodeRatingHeatmap(entry) &&
            (!confirmedRow.hasChapterIdentity ||
                merged.label != 'T${row.season} · E${row.number}');
        if (!mismatchedLabel && (info != null || row.synopsis.isNotEmpty)) {
          final existing = cache.read(entry, number);
          await cache.store(
            entry,
            number,
            existing == null || existing.label != merged.label
                ? merged
                : mergeEpisode(existing, merged),
          );
        }
        if (mounted) {
          episodeCache.remove(number);
          episodeCache[number] = merged;
          while (episodeCache.length > 256) {
            episodeCache.remove(episodeCache.keys.first);
          }
        }
        return merged;
      } catch (_) {
        final stale = cache.read(entry, number, stale: true);
        return stale == null ? null : checked(stale);
      } finally {
        fetching.remove(number);
        notifyEpisode(number);
      }
    });
  }

  void warmVisible(EpisodeRow row) {
    if (!mounted || !warmedEpisodes.add(row.absolute)) return;
    if (!entry.id.startsWith('mal:') &&
        !entry.id.startsWith('anilist:') &&
        !entry.id.startsWith('tmdb:') &&
        !entry.id.startsWith('tvmaze:')) {
      return;
    }
    if (row.synopsis.isNotEmpty && row.image.isNotEmpty) return;
    if (queue.length >= 24) {
      final dropped = queue.removeAt(0);
      warmedEpisodes.remove(dropped.absolute);
      notifyEpisode(dropped.absolute);
    }
    queue.add(row);
    notifyEpisode(row.absolute);
    if (warming) return;
    warming = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        while (mounted && queue.isNotEmpty) {
          final next = queue.removeAt(0);
          final result = episode(next.absolute, background: true);
          notifyEpisode(next.absolute);
          await result;
        }
      } finally {
        warming = false;
      }
    });
  }

  Future<void> details(EpisodeRow row) async {
    Future<EpisodeInfo?> loadDetail(int number) async {
      if (!row.isChapter) return episode(number);
      final chapter = cacheRows[number];
      return chapter == null ? null : chapterPreview(chapter);
    }

    await openEpisodeDetails(
      context,
      entry,
      loadDetail(row.absolute),
      initialEpisode: row.absolute,
      onMissingCommunityWork: widget.onMissingCommunityWork,
      prefs: widget.prefs,
      loadEpisode: loadDetail,
      // The list already checks the cache against its current season rows.
      // Do not let a second absolute-position lookup reintroduce a stale
      // rating while the verified detail future is being displayed.
      readEpisodeCache: !row.isChapter && !supportsEpisodeRatingHeatmap(entry),
      readCurrent: () => entry,
      restoreSnapshot: (previous) async {
        if (!mounted) return false;
        setState(() => entry = previous);
        return true;
      },
      onWatched: (number, minutes, value) async {
        if (!mounted) return false;
        if (entry.watchedEpisodes.contains(number) == value) return true;
        final target = cacheRows[number] ?? EpisodeRow(number, 1, number);
        await toggleEpisode(
          EpisodeRow(
            target.absolute,
            target.season,
            target.number,
            minutes: minutes ?? target.minutes,
          ),
        );
        return mounted && entry.watchedEpisodes.contains(number) == value;
      },
      onFavorite: (number, value) async {
        if (!mounted) return false;
        setState(() => entry.setEpisodeFavorite(number, value));
        await miauHaptic(widget.prefs);
        return entry.favoriteEpisodes.contains(number) == value;
      },
      onReaction: (number, rating, review, emotion, privateReview) async {
        if (!mounted) return false;
        final key = 'episode:$number';
        setState(() {
          if (privateReview) {
            entry.privateEpisodeReviews.add(number);
          } else {
            entry.privateEpisodeReviews.remove(number);
          }
          if (rating == 0) {
            entry.subRatings.remove(key);
          } else {
            entry.subRatings[key] = rating;
          }
          if (review.isEmpty) {
            entry.subReviews.remove(key);
          } else {
            entry.subReviews[key] = review;
          }
          if (emotion.isEmpty) {
            entry.subEmotions.remove(key);
          } else {
            entry.subEmotions[key] = emotion;
          }
        });
        await miauHaptic(widget.prefs);
        return true;
      },
    );
  }

  Widget episodeThumbnail(EpisodeRow row, {bool loading = false}) {
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.movie_outlined)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox.square(
        dimension: 56,
        child: row.image.startsWith('https://')
            ? CachedNetworkImage(
                imageUrl: row.image,
                memCacheWidth: (100 * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                fit: BoxFit.cover,
                placeholder: (_, _) => const SkeletonBlock(height: 56),
                errorWidget: (_, _, _) => fallback,
              )
            : loading
            ? const SkeletonBlock(height: 56)
            : fallback,
      ),
    );
  }

  Future<void> episodeActions(EpisodeRow row, List<EpisodeRow> rows) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: Duration(milliseconds: 220)),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('Episódio ${row.number}')),
            ListTile(
              leading: const Icon(Icons.star_outline_rounded),
              title: const Text('Avaliar episódio'),
              onTap: () => Navigator.pop(context, 'rate'),
            ),
            ListTile(
              leading: const Icon(Icons.done_all_rounded),
              title: const Text('Marcar até este episódio'),
              onTap: () => Navigator.pop(context, 'previous'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'rate') {
      if (entry.watchedEpisodes.contains(row.absolute)) {
        await details(row);
      } else {
        await rate('episode:${row.absolute}', 'Avaliar episódio ${row.number}');
      }
    } else {
      mark(rows.where((item) => item.absolute <= row.absolute).toList());
    }
  }

  Future<void> rate(String key, String title) async {
    final number = key.startsWith('episode:')
        ? int.tryParse(key.substring(8))
        : null;
    final result =
        await showDialog<
          ({double rating, String review, String emotion, bool privateReview})
        >(
          context: context,
          builder: (_) => EpisodeRatingDialog(
            title: title,
            rating: entry.subRatings[key] ?? 0,
            review: entry.subReviews[key] ?? '',
            emotion: entry.subEmotions[key] ?? '',
            allowEmotion: key.startsWith('episode:'),
            privateReview:
                number != null && entry.privateEpisodeReviews.contains(number),
          ),
        );
    if (!mounted || result == null) return;
    final previous = MediaEntry.fromJson(entry.toJson());
    setState(() {
      if (number != null) {
        if (result.privateReview) {
          entry.privateEpisodeReviews.add(number);
        } else {
          entry.privateEpisodeReviews.remove(number);
        }
      }
      if (result.emotion.isEmpty) {
        entry.subEmotions.remove(key);
      } else {
        entry.subEmotions[key] = result.emotion;
      }
      if (result.rating == 0) {
        entry.subRatings.remove(key);
      } else {
        entry.subRatings[key] = result.rating;
      }
      if (result.review.isEmpty) {
        entry.subReviews.remove(key);
      } else {
        entry.subReviews[key] = result.review;
      }
    });
    miauHaptic(widget.prefs);
    offerProgressUndo(previous);
  }

  Future<void> rewatch() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Começar a reassistir?'),
        content: const Text(
          'O progresso atual será reiniciado, mas o histórico e as datas serão preservados.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reassistir'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final previous = MediaEntry.fromJson(entry.toJson());
      setState(entry.startRewatch);
      miauHaptic(widget.prefs);
      offerProgressUndo(previous);
    }
  }

  void offerProgressUndo(MediaEntry previous) {
    final after = encodeLibrary([entry]);
    if (after == encodeLibrary([previous])) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        miauActionSnackBar(
          context,
          message: 'Progresso atualizado',
          onUndo: () {
            if (!mounted || encodeLibrary([entry]) != after) return;
            setState(() => entry = previous);
          },
        ),
      );
  }

  Future<void> toggleEpisode(EpisodeRow row) async {
    final watched = entry.watchedEpisodes.contains(row.absolute);
    final missing = watched
        ? <int>[]
        : [
            for (var number = 1; number < row.absolute; number++)
              if (!entry.watchedEpisodes.contains(number)) number,
          ];
    var includePrevious = false;
    if (missing.isNotEmpty) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Marcar episódios anteriores?'),
          content: Text(
            'Você tem ${missing.length} episódio(s) anterior(es) não marcado(s). Quer marcar todos até o episódio ${row.absolute} como assistidos?',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Só este'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Marcar todos'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      includePrevious = choice;
    }
    if (!mounted) return;
    final previous = MediaEntry.fromJson(entry.toJson());
    setState(() {
      if (entry.total > 0 && row.absolute > entry.total) {
        entry.total = row.absolute;
      }
      if (includePrevious) {
        entry.markEpisodes(missing);
      }
      entry.setEpisodeWatched(
        row.absolute,
        !watched,
        at: DateTime.now(),
        minutes: row.minutes,
      );
    });
    await miauHaptic(widget.prefs);
    if (mounted) offerProgressUndo(previous);
  }

  void mark(List<EpisodeRow> rows) {
    final previous = MediaEntry.fromJson(entry.toJson());
    setState(() {
      if (rows.isNotEmpty &&
          rows.last.absolute > entry.total &&
          entry.total > 0) {
        entry.total = rows.last.absolute;
      }
      entry.markEpisodes(rows.map((row) => row.absolute));
    });
    miauHaptic(widget.prefs);
    offerProgressUndo(previous);
  }

  Future<void> unmarkSeason(int season, List<EpisodeRow> rows) async {
    final numbers = rows
        .where((row) => row.season == season)
        .map((row) => row.absolute)
        .where(entry.watchedEpisodes.contains)
        .toSet();
    if (numbers.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Desmarcar temporada inteira?'),
        content: Text(
          '${numbers.length} episódio(s) serão desmarcados. O histórico, as avaliações e as outras temporadas serão preservados.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Desmarcar'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      final previous = MediaEntry.fromJson(entry.toJson());
      setState(() => entry.unmarkEpisodes(numbers));
      miauHaptic(widget.prefs);
      offerProgressUndo(previous);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Temporadas e episódios'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, entry),
          child: const Text('Salvar'),
        ),
      ],
    ),
    body: FutureBuilder<List<EpisodeRow>>(
      future: pending,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          if (entry.kind != MediaKind.anime || entry.total <= 0) {
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                WorkDetailsHeader(entry: entry),
                const SizedBox(height: 12),
                const EpisodeListSkeleton(),
              ],
            );
          }
        }
        if (snapshot.hasError &&
            (entry.kind != MediaKind.anime || entry.total <= 0)) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              WorkDetailsHeader(entry: entry),
              FilledButton(
                onPressed: () => setState(() => pending = load()),
                child: const Text('Tentar novamente'),
              ),
            ],
          );
        }
        final rawRows =
            snapshot.data ??
            [
              if (entry.kind == MediaKind.anime)
                for (var n = 1; n <= entry.total; n++) EpisodeRow(n, 1, n),
            ];
        for (final row in rawRows) {
          cacheRows[row.absolute] = row;
        }
        final rows = rawRows;
        final done = snapshot.connectionState == ConnectionState.done;
        final groups = <int, List<EpisodeRow>>{};
        for (final row in rows) {
          (groups[row.season] ??= []).add(row);
        }
        final seasons = groups.keys.toList()..sort();
        final builders = <Widget Function()>[
          () => WorkDetailsHeader(entry: entry),
          () => Text('${entry.progress} episódios assistidos'),
          () => OutlinedButton.icon(
            onPressed: rewatch,
            icon: const Icon(Icons.replay),
            label: const Text('Reassistir'),
          ),
          if (entry.kind == MediaKind.anime &&
              rows.isNotEmpty &&
              !warming &&
              done &&
              rows.every((row) => row.title.isEmpty) &&
              episodeCache.isEmpty)
            () => const Text(
              'Detalhes online indisponíveis por enquanto. Você pode marcar os episódios normalmente.',
            ),
          if (rows.isEmpty)
            () => const Text('Não há episódios disponíveis no catálogo.'),
          if (rows.isEmpty && entry.kind == MediaKind.anime)
            () => OutlinedButton(
              onPressed: () => setState(() => pending = load()),
              child: const Text('Tentar novamente'),
            ),
        ];
        for (final season in seasons) {
          final group = groups[season]!;
          final watched = group
              .where((row) => entry.watchedEpisodes.contains(row.absolute))
              .length;
          final remaining = group
              .where((row) => !entry.watchedEpisodes.contains(row.absolute))
              .toList();
          final knownMinutes = remaining
              .where((row) => row.minutes != null && row.minutes! > 0)
              .fold<int>(0, (sum, row) => sum + row.minutes!);
          final unknown = remaining
              .where((row) => row.minutes == null || row.minutes! <= 0)
              .length;
          final expanded = expandedSeasons.contains(season);
          builders.add(
            () => Card(
              child: ListTile(
                key: ValueKey('season-$season'),
                title: Text(
                  entry.kind == MediaKind.anime
                      ? 'Episódios'
                      : 'Temporada $season',
                ),
                subtitle: Text(
                  '$watched/${group.length} assistidos · ${remaining.length} restantes'
                  '${knownMinutes > 0 ? ' · ${knownMinutes ~/ 60}h ${knownMinutes % 60}min' : ''}'
                  '${unknown > 0 ? ' · $unknown sem duração' : ''}',
                ),
                trailing: Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
                onTap: () => setState(() {
                  if (!expandedSeasons.remove(season)) {
                    expandedSeasons.add(season);
                  }
                }),
              ),
            ),
          );
          if (!expanded) continue;
          builders.add(
            () => TextButton.icon(
              onPressed: () =>
                  rate('season:$season', 'Avaliar temporada $season'),
              icon: const Icon(Icons.star_outline_rounded),
              label: Text(
                entry.subRatings.containsKey('season:$season')
                    ? 'Temporada: ${entry.subRatings['season:$season']} ★'
                    : 'Avaliar temporada',
              ),
            ),
          );
          if (watched < group.length) {
            builders.add(
              () => TextButton(
                onPressed: () => mark(group),
                child: const Text('Marcar temporada inteira'),
              ),
            );
          }
          if (done && watched > 0) {
            builders.add(
              () => TextButton.icon(
                onPressed: () => unmarkSeason(season, rows),
                icon: const Icon(Icons.remove_done_rounded),
                label: const Text('Desmarcar temporada inteira'),
              ),
            );
          }
          for (final raw in group) {
            builders.add(
              () => _VisibleEpisode(
                key: ValueKey('episode-${raw.absolute}'),
                onVisible: done && !raw.isChapter
                    ? () => warmVisible(raw)
                    : null,
                child: ValueListenableBuilder<int>(
                  valueListenable: episodeRevision(raw.absolute),
                  builder: (context, _, child) {
                    final row = raw.isChapter ? raw : enriched(raw);
                    final loading =
                        !done ||
                        fetching.containsKey(row.absolute) ||
                        queue.any((queued) => queued.absolute == row.absolute);
                    final watched = entry.watchedEpisodes.contains(
                      row.absolute,
                    );
                    final hidden = hideEpisodeSpoilers(widget.prefs, watched);
                    final chapterSynopsis = raw.isChapter && !hidden
                        ? chapterPreview(raw).synopsis
                        : null;
                    final metadata = [
                      if (row.date.isNotEmpty) row.date,
                      if (entry.subRatings.containsKey(
                        'episode:${row.absolute}',
                      ))
                        '${entry.subRatings['episode:${row.absolute}']} ★',
                    ].join(' · ');
                    return ListTile(
                      leading: hidden
                          ? const SizedBox.square(
                              dimension: 56,
                              child: Icon(Icons.visibility_off_outlined),
                            )
                          : episodeThumbnail(row, loading: loading),
                      title: Text(
                        'E${row.number} · ${hidden || row.title.isEmpty ? 'Episódio ${row.number}' : row.title}',
                      ),
                      subtitle: chapterSynopsis != null
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (metadata.isNotEmpty) Text(metadata),
                                Text(
                                  chapterSynopsis.isEmpty
                                      ? 'Sinopse do capítulo indisponível.'
                                      : chapterSynopsis,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            )
                          : !hidden && row.title.isEmpty && loading
                          ? const SynopsisSkeleton(compact: true)
                          : Text(metadata),
                      onTap: () => details(row),
                      onLongPress: () => episodeActions(row, rows),
                      trailing: IconButton(
                        tooltip: watched
                            ? 'Marcar como não assistido'
                            : 'Marcar como assistido',
                        icon: AnimatedSwitcher(
                          duration: Duration(
                            milliseconds:
                                MediaQuery.disableAnimationsOf(context)
                                ? 0
                                : 180,
                          ),
                          child: Icon(
                            watched
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            key: ValueKey(watched),
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        onPressed: () => toggleEpisode(row),
                      ),
                    );
                  },
                ),
              ),
            );
          }
        }
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: builders.length,
          itemBuilder: (context, index) => builders[index](),
        );
      },
    ),
  );
}

/// Only instantiated for rows built by the viewport (including its cache extent).
class _VisibleEpisode extends StatefulWidget {
  const _VisibleEpisode({
    super.key,
    required this.onVisible,
    required this.child,
  });
  final VoidCallback? onVisible;
  final Widget child;

  @override
  State<_VisibleEpisode> createState() => _VisibleEpisodeState();
}

class _VisibleEpisodeState extends State<_VisibleEpisode> {
  void schedule() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onVisible?.call();
    });
  }

  @override
  void initState() {
    super.initState();
    schedule();
  }

  @override
  void didUpdateWidget(covariant _VisibleEpisode oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onVisible == null && widget.onVisible != null) schedule();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class EpisodeRatingDialog extends StatefulWidget {
  const EpisodeRatingDialog({
    super.key,
    required this.title,
    required this.rating,
    required this.review,
    this.emotion = '',
    this.allowEmotion = false,
    this.privateReview = false,
  });
  final String title;
  final double rating;
  final String review;
  final String emotion;
  final bool allowEmotion;
  final bool privateReview;

  @override
  State<EpisodeRatingDialog> createState() => _EpisodeRatingDialogState();
}

class _EpisodeRatingDialogState extends State<EpisodeRatingDialog> {
  late double rating = widget.rating;
  late bool privateReview = widget.privateReview;
  late String emotion = widget.emotion;
  late final review = TextEditingController(text: widget.review);

  @override
  void dispose() {
    review.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RatingStars(
              rating: rating,
              onChanged: (value) => setState(() => rating = value),
            ),
            TextButton(
              onPressed: () => setState(() => rating = 0),
              child: const Text('Remover nota'),
            ),
            if (widget.allowEmotion) ...[
              const Text('Como você se sentiu?'),
              EmotionPicker(
                selected: emotion,
                onChanged: (value) => setState(() => emotion = value),
              ),
              const SizedBox(height: 12),
            ],
            if (review.text.trim().isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Resenha anterior'),
                subtitle: Text(
                  privateReview ? 'Privada' : 'Registro preservado',
                ),
                children: [SelectableText(review.text)],
              ),
          ],
        ),
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      if (widget.allowEmotion)
        ReviewVisibilityButton(
          isPrivate: privateReview,
          onChanged: (value) async {
            if (await confirmLegacyReviewVisibility(
                  context,
                  wasPrivate: privateReview,
                  nextPrivate: value,
                  legacyText: review.text,
                ) &&
                mounted) {
              setState(() => privateReview = value);
            }
          },
        ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (
          rating: rating,
          review: review.text.trim(),
          emotion: emotion,
          privateReview: privateReview,
        )),
        child: const Text('Salvar'),
      ),
    ],
  );
}

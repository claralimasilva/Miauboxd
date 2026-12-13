// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'catalog_screen.dart';
import 'library.dart';

class EpisodeInfo {
  const EpisodeInfo(
    this.label,
    this.title,
    this.synopsis, {
    this.minutes,
    this.image = '',
  });

  final String label;
  final String title;
  final String synopsis;
  final int? minutes;
  final String image;
}

Future<EpisodeInfo?> nextEpisode(
  Catalog catalog,
  MediaEntry entry, {
  String tmdb = '',
}) async {
  if (!entry.episodic || entry.status == MediaStatus.completed) return null;
  final id = entry.id.split(':').last;
  final number = entry.nextUnwatched;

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
      cleanText(row['name']),
      cleanText(row['summary']),
      minutes: row['runtime'] as int?,
      image: cleanText(
        (row['image'] as JsonMap?)?['original'] ??
            (row['image'] as JsonMap?)?['medium'],
      ),
    );
  }

  Future<EpisodeInfo?> tmdbEpisode(String show) async {
    final data =
        await catalog.get(
              Uri.https('api.themoviedb.org', '/3/tv/$show', {
                'api_key': tmdb,
                'language': 'pt-BR',
              }),
            )
            as JsonMap;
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
      Future<JsonMap> localized(String language) async =>
          await catalog.get(
                Uri.https('api.themoviedb.org', path, {
                  'api_key': tmdb,
                  'language': language,
                }),
              )
              as JsonMap;
      final row = await localized('pt-BR');
      var title = cleanText(row['name']);
      var synopsis = cleanText(row['overview']);
      var minutes = row['runtime'] as int?;
      var still = cleanText(row['still_path']);
      var image = still.isEmpty ? '' : 'https://image.tmdb.org/t/p/w780$still';
      if (synopsis.isEmpty) {
        try {
          final english = await localized('en-US');
          if (title.isEmpty) title = cleanText(english['name']);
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
          final external =
              await catalog.get(
                    Uri.https(
                      'api.themoviedb.org',
                      '/3/tv/$show/external_ids',
                      {'api_key': tmdb},
                    ),
                  )
                  as JsonMap;
          final imdb = cleanText(external['imdb_id']);
          if (imdb.isEmpty) return null;
          final maze =
              await catalog.get(
                    Uri.https('api.tvmaze.com', '/lookup/shows', {
                      'imdb': imdb,
                    }),
                  )
                  as JsonMap;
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
      final show =
          await catalog.get(Uri.https('api.tvmaze.com', '/shows/$id'))
              as JsonMap;
      final imdb = cleanText((show['externals'] as JsonMap?)?['imdb']);
      if (imdb.isEmpty) return null;
      final matches =
          await catalog.get(
                Uri.https('api.themoviedb.org', '/3/find/$imdb', {
                  'api_key': tmdb,
                  'external_source': 'imdb_id',
                  'language': 'pt-BR',
                }),
              )
              as JsonMap;
      final rows = matches['tv_results'] as List? ?? [];
      if (rows.length != 1) return null;
      final result = await tmdbEpisode('${(rows.single as JsonMap)['id']}');
      if (primary != null && result?.label != primary.label) return null;
      return result;
    });
    return alternate ?? primary;
  }

  if (entry.id.startsWith('mal:')) {
    return attempt(() async {
      final data =
          await catalog.get(
                Uri.https('api.jikan.moe', '/v4/anime/$id/episodes/$number'),
              )
              as JsonMap;
      final row = data['data'] as JsonMap;
      return EpisodeInfo(
        'Episódio $number',
        cleanText(row['title']),
        cleanText(row['synopsis']),
        minutes: row['duration'] is int && (row['duration'] as int) > 0
            ? ((row['duration'] as int) / 60).round()
            : null,
      );
    });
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
  });

  final MediaEntry entry;
  final SharedPreferences prefs;
  final void Function(int number, int minutes)? onRuntime;
  final VoidCallback? onOpenDetails;
  final VoidCallback? onWatched;

  @override
  State<EpisodePreview> createState() => _EpisodePreviewState();
}

class _EpisodePreviewState extends State<EpisodePreview> {
  late final client = ApiCacheClient(http.Client(), widget.prefs);
  late Future<EpisodeInfo?> pending = load();

  Future<EpisodeInfo?> load() async {
    final entry = widget.entry;
    try {
      final key = entry.kind == MediaKind.series
          ? await storage.read(key: 'tmdb') ?? ''
          : '';
      final result = await nextEpisode(Catalog(client), entry, tmdb: key);
      final minutes = result?.minutes;
      if (mounted &&
          minutes != null &&
          minutes > 0 &&
          widget.entry.id == entry.id &&
          widget.entry.nextUnwatched == entry.nextUnwatched) {
        widget.onRuntime?.call(entry.nextUnwatched, minutes);
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(covariant EpisodePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        oldWidget.entry.nextUnwatched != widget.entry.nextUnwatched) {
      pending = load();
    }
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  void showEpisode() {
    openEpisodeDetails(
      context,
      widget.entry,
      pending,
      onOpenDetails: widget.onOpenDetails,
      onWatched: widget.onWatched,
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<EpisodeInfo?>(
    future: pending,
    builder: (context, snapshot) {
      final episode = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: showEpisode,
        child: AnimatedSwitcher(
          duration: Duration(
            milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220,
          ),
          transitionBuilder: (child, animation) => ClipRect(
            child: SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(.12, 0),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeOutCubic,
                    ),
                  ),
              child: FadeTransition(opacity: animation, child: child),
            ),
          ),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.centerLeft,
            children: [...previous, ?current],
          ),
          child: Column(
            key: ValueKey(
              '${widget.entry.nextUnwatched}:${episode?.label}:${episode?.title}',
            ),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Próximo: ${episode?.label ?? 'Episódio ${widget.entry.nextUnwatched}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                episode?.title ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> openEpisodeDetails(
  BuildContext context,
  MediaEntry entry,
  Future<EpisodeInfo?> future, {
  VoidCallback? onOpenDetails,
  VoidCallback? onWatched,
}) async {
  final details = await showDialog<String>(
    context: context,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: Duration(milliseconds: 230),
            reverseDuration: Duration(milliseconds: 170),
            curve: Curves.easeOutCubic,
          ),
    builder: (context) => AlertDialog(
      title: Text(entry.title),
      content: SizedBox(
        width: 420,
        child: FutureBuilder<EpisodeInfo?>(
          future: future,
          builder: (context, snapshot) {
            final episode = snapshot.connectionState == ConnectionState.done
                ? snapshot.data
                : null;
            final loading = snapshot.connectionState != ConnectionState.done;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (episode != null &&
                      episode.image.startsWith('https://')) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: Image.network(
                          episode.image,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Center(
                            child: Icon(Icons.image_not_supported_outlined),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          episode?.label ?? 'Episódio ${entry.nextUnwatched}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      if (onWatched != null)
                        IconButton.filledTonal(
                          tooltip: 'Marcar assistido',
                          onPressed: () => Navigator.pop(context, 'watched'),
                          icon: const Icon(Icons.circle_outlined),
                        ),
                    ],
                  ),
                  if (episode != null && episode.title.isNotEmpty)
                    Text(
                      episode.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  if (episode?.minutes != null)
                    Text('Duração: ${episode!.minutes} min'),
                  const SizedBox(height: 12),
                  Text(
                    'Sinopse do episódio',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  if (loading)
                    const LinearProgressIndicator()
                  else
                    Text(
                      episode != null && episode.synopsis.isNotEmpty
                          ? episode.synopsis
                          : 'Sinopse deste episódio indisponível.',
                    ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        if (onOpenDetails != null)
          TextButton(
            onPressed: () => Navigator.pop(context, 'details'),
            child: const Text('Detalhes da obra'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  if (details == 'details') onOpenDetails?.call();
  if (details == 'watched') onWatched?.call();
}

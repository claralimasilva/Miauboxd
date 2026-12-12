// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'catalog_screen.dart';
import 'library.dart';

class EpisodeInfo {
  const EpisodeInfo(this.label, this.title, this.synopsis, {this.minutes});

  final String label;
  final String title;
  final String synopsis;
  final int? minutes;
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
      if (synopsis.isEmpty) {
        try {
          final english = await localized('en-US');
          if (title.isEmpty) title = cleanText(english['name']);
          synopsis = cleanText(english['overview']);
          minutes ??= english['runtime'] as int?;
        } catch (_) {
          // Continue with independently matched metadata.
        }
      }
      if (synopsis.isEmpty) {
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
          synopsis = fallback.synopsis;
          minutes ??= fallback.minutes;
        }
      }
      return EpisodeInfo(
        'T$index · E$remaining',
        title,
        synopsis,
        minutes: minutes,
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
  });

  final MediaEntry entry;
  final SharedPreferences prefs;
  final void Function(int number, int minutes)? onRuntime;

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
    final entry = widget.entry;
    final episodeFuture = pending;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry.title),
        content: SizedBox(
          width: 420,
          child: FutureBuilder<EpisodeInfo?>(
            future: episodeFuture,
            builder: (context, snapshot) {
              final episode = snapshot.connectionState == ConnectionState.done
                  ? snapshot.data
                  : null;
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episode?.label ?? 'Episódio ${entry.nextUnwatched}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (episode != null && episode.title.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        episode.title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                    if (episode?.minutes != null)
                      Text('Duração: ${episode!.minutes} min'),
                    const SizedBox(height: 16),
                    Text(
                      'Sinopse do episódio',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    if (snapshot.connectionState != ConnectionState.done)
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
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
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
        borderRadius: BorderRadius.circular(12),
        onTap: showEpisode,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Próximo: ${episode?.label ?? 'Episódio ${widget.entry.nextUnwatched}'}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              if (episode != null && episode.title.isNotEmpty)
                Text(episode.title),
              if (episode != null && episode.synopsis.isNotEmpty)
                Text(
                  episode.synopsis,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ver sinopse do episódio',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

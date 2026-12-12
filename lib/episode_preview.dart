// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'catalog_screen.dart';
import 'library.dart';

class EpisodeInfo {
  const EpisodeInfo(this.label, this.title, this.synopsis);

  final String label;
  final String title;
  final String synopsis;
}

Future<EpisodeInfo?> nextEpisode(
  Catalog catalog,
  MediaEntry entry, {
  String tmdb = '',
}) async {
  if (!entry.episodic || entry.status == MediaStatus.completed) return null;
  final id = entry.id.split(':').last;
  final number = entry.progress + 1;
  if (entry.id.startsWith('tvmaze:')) {
    final rows =
        await catalog.get(Uri.https('api.tvmaze.com', '/shows/$id/episodes'))
            as List;
    if (number > rows.length) return null;
    final row = rows[number - 1] as JsonMap;
    return EpisodeInfo(
      'T${row['season']} · E${row['number']}',
      cleanText(row['name']),
      cleanText(row['summary']),
    );
  }
  if (entry.id.startsWith('mal:')) {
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
    );
  }
  if (entry.id.startsWith('tmdb:tv:') && tmdb.isNotEmpty) {
    final data =
        await catalog.get(
              Uri.https('api.themoviedb.org', '/3/tv/$id', {
                'api_key': tmdb,
                'language': 'pt-BR',
              }),
            )
            as JsonMap;
    var remaining = number;
    for (final season in (data['seasons'] as List).cast<JsonMap>()) {
      final index = season['season_number'] as int;
      final count = season['episode_count'] as int;
      if (index == 0) continue;
      if (remaining > count) {
        remaining -= count;
        continue;
      }
      final row =
          await catalog.get(
                Uri.https(
                  'api.themoviedb.org',
                  '/3/tv/$id/season/$index/episode/$remaining',
                  {'api_key': tmdb, 'language': 'pt-BR'},
                ),
              )
              as JsonMap;
      return EpisodeInfo(
        'T$index · E$remaining',
        cleanText(row['name']),
        cleanText(row['overview']),
      );
    }
  }
  return null;
}

class EpisodePreview extends StatefulWidget {
  const EpisodePreview({super.key, required this.entry, required this.prefs});

  final MediaEntry entry;
  final SharedPreferences prefs;

  @override
  State<EpisodePreview> createState() => _EpisodePreviewState();
}

class _EpisodePreviewState extends State<EpisodePreview> {
  late final client = ApiCacheClient(http.Client(), widget.prefs);
  late Future<EpisodeInfo?> pending = load();

  Future<EpisodeInfo?> load() async {
    final entry = widget.entry;
    try {
      final key = entry.id.startsWith('tmdb:tv:')
          ? await storage.read(key: 'tmdb') ?? ''
          : '';
      return await nextEpisode(Catalog(client), entry, tmdb: key);
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(covariant EpisodePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        oldWidget.entry.progress != widget.entry.progress) {
      pending = load();
    }
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<EpisodeInfo?>(
    future: pending,
    builder: (context, snapshot) {
      final episode = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      return AnimatedSwitcher(
        duration: Duration(
          milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220,
        ),
        child: Column(
          key: ValueKey('${widget.entry.progress}:${episode?.label}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Próximo: ${episode?.label ?? 'Episódio ${widget.entry.progress + 1}'}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (episode != null && episode.title.isNotEmpty)
              Text(episode.title),
            if (episode != null && episode.synopsis.isNotEmpty)
              Text(
                episode.synopsis,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              )
            else if (snapshot.connectionState == ConnectionState.done)
              const Text('Sinopse do episódio indisponível.'),
          ],
        ),
      );
    },
  );
}

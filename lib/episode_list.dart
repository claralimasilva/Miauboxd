// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'catalog_screen.dart';
import 'library.dart';

class EpisodeRow {
  const EpisodeRow(
    this.absolute,
    this.season,
    this.number, {
    this.title = '',
    this.synopsis = '',
    this.date = '',
    this.minutes,
  });

  final int absolute;
  final int season;
  final int number;
  final String title;
  final String synopsis;
  final String date;
  final int? minutes;
}

Future<List<EpisodeRow>> loadEpisodes(
  Catalog catalog,
  MediaEntry entry, {
  String tmdb = '',
}) async {
  final id = entry.id.split(':').last;
  final rows = <EpisodeRow>[];
  if (entry.id.startsWith('tvmaze:')) {
    final data =
        await catalog.get(Uri.https('api.tvmaze.com', '/shows/$id/episodes'))
            as List;
    for (final row in data.cast<JsonMap>()) {
      final season = row['season'] as int? ?? 1;
      final number = row['number'] as int?;
      if (season <= 0 || number == null || number <= 0) continue;
      rows.add(
        EpisodeRow(
          rows.length + 1,
          season,
          number,
          title: cleanText(row['name']),
          synopsis: cleanText(row['summary']),
          date: cleanText(row['airdate']),
          minutes: row['runtime'] as int?,
        ),
      );
    }
  } else if (entry.id.startsWith('tmdb:tv:') && tmdb.isNotEmpty) {
    final show =
        await catalog.get(
              Uri.https('api.themoviedb.org', '/3/tv/$id', {
                'api_key': tmdb,
                'language': 'pt-BR',
              }),
            )
            as JsonMap;
    final seasons = (show['seasons'] as List).cast<JsonMap>()
      ..sort(
        (a, b) =>
            (a['season_number'] as int).compareTo(b['season_number'] as int),
      );
    for (final season in seasons) {
      final number = season['season_number'] as int;
      if (number <= 0) continue;
      final path = '/3/tv/$id/season/$number';
      final data =
          await catalog.get(
                Uri.https('api.themoviedb.org', path, {
                  'api_key': tmdb,
                  'language': 'pt-BR',
                }),
              )
              as JsonMap;
      final episodes = (data['episodes'] as List).cast<JsonMap>()
        ..sort(
          (a, b) => (a['episode_number'] as int).compareTo(
            b['episode_number'] as int,
          ),
        );
      Map<int, JsonMap> english = {};
      if (episodes.any((row) => cleanText(row['overview']).isEmpty)) {
        try {
          final fallback =
              await catalog.get(
                    Uri.https('api.themoviedb.org', path, {
                      'api_key': tmdb,
                      'language': 'en-US',
                    }),
                  )
                  as JsonMap;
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
            title: preferredTitle(row['name'], english[episode]?['name']),
            synopsis: preferredTitle(
              row['overview'],
              english[episode]?['overview'],
            ),
            date: cleanText(row['air_date']),
            minutes: row['runtime'] as int?,
          ),
        );
      }
    }
  } else if (entry.id.startsWith('mal:')) {
    var page = 1;
    while (page <= 20) {
      final data =
          await catalog.get(
                Uri.https('api.jikan.moe', '/v4/anime/$id/episodes', {
                  'page': '$page',
                }),
              )
              as JsonMap;
      for (final row in (data['data'] as List).cast<JsonMap>()) {
        final number = row['mal_id'] as int?;
        if (number == null || number < 1) continue;
        rows.add(
          EpisodeRow(
            number,
            1,
            number,
            title: cleanText(row['title']),
            date: cleanText(row['aired']).split('T').first,
          ),
        );
      }
      if ((data['pagination'] as JsonMap?)?['has_next_page'] != true) break;
      page++;
    }
  }
  if (rows.isEmpty && entry.total > 0) {
    return [for (var i = 1; i <= entry.total; i++) EpisodeRow(i, 1, i)];
  }
  return rows;
}

class EpisodeListPage extends StatefulWidget {
  const EpisodeListPage({super.key, required this.entry, required this.prefs});

  final MediaEntry entry;
  final SharedPreferences prefs;

  @override
  State<EpisodeListPage> createState() => _EpisodeListPageState();
}

class _EpisodeListPageState extends State<EpisodeListPage> {
  late final entry = MediaEntry.fromJson(widget.entry.toJson());
  late final client = ApiCacheClient(http.Client(), widget.prefs);
  late Future<List<EpisodeRow>> pending = load();

  Future<List<EpisodeRow>> load() async {
    final key = entry.id.startsWith('tmdb:')
        ? await storage.read(key: 'tmdb') ?? ''
        : '';
    return loadEpisodes(Catalog(client), entry, tmdb: key);
  }

  @override
  void dispose() {
    client.close();
    super.dispose();
  }

  Future<void> details(EpisodeRow row) async {
    var synopsis = row.synopsis;
    var minutes = row.minutes;
    if (entry.id.startsWith('mal:') && synopsis.isEmpty) {
      try {
        final id = entry.id.split(':').last;
        final data =
            await Catalog(client).get(
                  Uri.https(
                    'api.jikan.moe',
                    '/v4/anime/$id/episodes/${row.number}',
                  ),
                )
                as JsonMap;
        final episode = data['data'] as JsonMap;
        synopsis = cleanText(episode['synopsis']);
        minutes = episode['duration'] is int
            ? ((episode['duration'] as int) / 60).round()
            : minutes;
      } catch (_) {
        // No description is invented.
      }
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(row.title.isEmpty ? 'Episódio ${row.number}' : row.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (row.date.isNotEmpty) Text('Lançamento: ${row.date}'),
              if (minutes != null) Text('Duração: $minutes min'),
              Text(synopsis.isEmpty ? 'Sinopse indisponível.' : synopsis),
            ],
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

  Future<void> rewatch() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Começar a reassistir?'),
        content: const Text(
          'O progresso atual será reiniciado, mas o histórico e as datas serão preservados.',
        ),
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
    if (confirmed == true && mounted) setState(entry.startRewatch);
  }

  void mark(List<EpisodeRow> rows) {
    setState(() {
      if (rows.isNotEmpty &&
          rows.last.absolute > entry.total &&
          entry.total > 0) {
        entry.total = rows.last.absolute;
      }
      entry.markEpisodes(rows.map((row) => row.absolute));
    });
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
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: FilledButton(
              onPressed: () => setState(() => pending = load()),
              child: const Text('Tentar novamente'),
            ),
          );
        }
        final rows = snapshot.data ?? [];
        final seasons = rows.map((row) => row.season).toSet().toList()..sort();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(entry.title, style: Theme.of(context).textTheme.headlineSmall),
            Text('${entry.progress} episódios assistidos'),
            OutlinedButton.icon(
              onPressed: rewatch,
              icon: const Icon(Icons.replay),
              label: const Text('Reassistir'),
            ),
            if (rows.isEmpty)
              const Text('Não há episódios disponíveis no catálogo.'),
            for (final season in seasons)
              Card(
                child: ExpansionTile(
                  key: PageStorageKey('season-$season'),
                  title: Text('Temporada $season'),
                  subtitle: Text(
                    '${rows.where((row) => row.season == season && entry.watchedEpisodes.contains(row.absolute)).length}/${rows.where((row) => row.season == season).length} assistidos',
                  ),
                  children: [
                    TextButton(
                      onPressed: () => mark(
                        rows.where((row) => row.season == season).toList(),
                      ),
                      child: const Text('Marcar temporada inteira'),
                    ),
                    for (final row in rows.where((row) => row.season == season))
                      ListTile(
                        leading: Checkbox(
                          value: entry.watchedEpisodes.contains(row.absolute),
                          onChanged: (checked) => setState(() {
                            if (entry.total > 0 && row.absolute > entry.total) {
                              entry.total = row.absolute;
                            }
                            entry.setEpisodeWatched(
                              row.absolute,
                              checked == true,
                              at: DateTime.now(),
                            );
                          }),
                        ),
                        title: Text(
                          'E${row.number} · ${row.title.isEmpty ? 'Episódio ${row.number}' : row.title}',
                        ),
                        subtitle: row.date.isEmpty ? null : Text(row.date),
                        onTap: () => details(row),
                        trailing: PopupMenuButton<String>(
                          onSelected: (_) => mark(
                            rows
                                .where((item) => item.absolute <= row.absolute)
                                .toList(),
                          ),
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'previous',
                              child: Text('Marcar até este episódio'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}

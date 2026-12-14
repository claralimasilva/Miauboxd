import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'catalog_screen.dart';
import 'library.dart';

class AvailabilityOffer {
  const AvailabilityOffer(this.name, this.group, this.url);
  final String name;
  final String group;
  final String url;
}

class WorkAvailability {
  WorkAvailability(this.client);
  final http.Client client;

  static bool validLink(String value) {
    final uri = Uri.tryParse(value);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }

  Future<List<AvailabilityOffer>> load(
    MediaEntry entry, {
    String tmdb = '',
    String rawg = '',
    String country = 'BR',
  }) async {
    final catalog = Catalog(client);
    final ids = [entry.id, ...entry.externalIds];
    if (entry.kind == MediaKind.game) {
      final offers = <AvailabilityOffer>[];
      if (entry.steamAppId != null) {
        offers.add(
          AvailabilityOffer(
            'Steam',
            'Loja',
            'https://store.steampowered.com/app/${entry.steamAppId}/',
          ),
        );
      }
      final raw = ids.where((id) => id.startsWith('rawg:')).firstOrNull;
      if (raw != null && rawg.isNotEmpty) {
        final data =
            await catalog.get(
                  Uri.https(
                    'api.rawg.io',
                    '/api/games/${raw.split(':').last}/stores',
                    {'key': rawg},
                  ),
                )
                as JsonMap;
        for (final row
            in (data['results'] as List? ?? []).whereType<JsonMap>()) {
          final url = cleanText(row['url']);
          if (!validLink(url)) continue;
          final host = Uri.parse(url).host;
          if (offers.any((offer) => Uri.parse(offer.url).host == host))
            continue;
          offers.add(AvailabilityOffer(host, 'Loja', url));
        }
      }
      return offers;
    }
    if (entry.kind == MediaKind.anime) {
      final ani = ids.where((id) => id.startsWith('anilist:')).firstOrNull;
      final mal = ids.where((id) => id.startsWith('mal:')).firstOrNull;
      final id = int.tryParse((ani ?? mal ?? '').split(':').last);
      if (id == null) return [];
      final field = ani != null ? 'id' : 'idMal';
      final response = await client.post(
        Uri.https('graphql.anilist.co', '/'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'query':
              'query(\$id:Int){Media($field:\$id,type:ANIME){streamingEpisodes{site url}}}',
          'variables': {'id': id},
        }),
      );
      if (response.statusCode != 200)
        throw const CatalogException('Indisponível');
      final data = jsonDecode(response.body) as JsonMap;
      if (data['errors'] != null) throw const CatalogException('Indisponível');
      final rows =
          ((data['data'] as JsonMap?)?['Media']
                  as JsonMap?)?['streamingEpisodes']
              as List? ??
          [];
      final offers = <String, AvailabilityOffer>{};
      for (final row in rows.whereType<JsonMap>()) {
        final name = cleanText(row['site']);
        final url = cleanText(row['url']);
        if (name.isNotEmpty && validLink(url)) {
          offers.putIfAbsent(
            name,
            () => AvailabilityOffer(name, 'Streaming', url),
          );
        }
      }
      return offers.values.toList();
    }
    if (tmdb.isEmpty) return [];
    final type = entry.kind == MediaKind.film ? 'movie' : 'tv';
    final exact = ids.where((id) => id.startsWith('tmdb:$type:')).firstOrNull;
    String? id = exact?.split(':').last;
    if (id == null) {
      final imdb = ids.where((id) => id.startsWith('imdb:')).firstOrNull;
      if (imdb == null) return [];
      final data =
          await catalog.get(
                Uri.https(
                  'api.themoviedb.org',
                  '/3/find/${imdb.split(':').last}',
                  {'api_key': tmdb, 'external_source': 'imdb_id'},
                ),
              )
              as JsonMap;
      final rows = data['${type}_results'] as List? ?? [];
      if (rows.length != 1) return [];
      id = '${(rows.single as JsonMap)['id']}';
    }
    final data =
        await catalog.get(
              Uri.https('api.themoviedb.org', '/3/$type/$id/watch/providers', {
                'api_key': tmdb,
              }),
            )
            as JsonMap;
    final region = (data['results'] as JsonMap?)?[country] as JsonMap?;
    if (region == null) return [];
    final link = cleanText(region['link']);
    const groups = {
      'flatrate': 'Assinatura',
      'free': 'Grátis',
      'ads': 'Com anúncios',
      'rent': 'Aluguel',
      'buy': 'Compra',
    };
    return [
      for (final group in groups.entries)
        for (final row
            in (region[group.key] as List? ?? []).whereType<JsonMap>())
          if (cleanText(row['provider_name']).isNotEmpty)
            AvailabilityOffer(
              cleanText(row['provider_name']),
              group.value,
              validLink(link) ? link : '',
            ),
    ];
  }
}

class WorkAvailabilityPanel extends StatefulWidget {
  const WorkAvailabilityPanel({super.key, required this.entry});
  final MediaEntry entry;

  @override
  State<WorkAvailabilityPanel> createState() => _WorkAvailabilityPanelState();
}

class _WorkAvailabilityPanelState extends State<WorkAvailabilityPanel> {
  ApiCacheClient? client;
  late final Future<List<AvailabilityOffer>> pending = load();

  Future<List<AvailabilityOffer>> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return [];
    final transport = ApiCacheClient(http.Client(), prefs);
    client = transport;
    return WorkAvailability(transport).load(
      widget.entry,
      tmdb: await storage.read(key: 'tmdb') ?? '',
      rawg: await storage.read(key: 'rawg') ?? '',
      country: prefs.getString('availability_country') ?? 'BR',
    );
  }

  @override
  void dispose() {
    client?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<AvailabilityOffer>>(
    future: pending,
    builder: (context, snapshot) {
      final game = widget.entry.kind == MediaKind.game;
      final anime = widget.entry.kind == MediaKind.anime;
      final offers = snapshot.data ?? const <AvailabilityOffer>[];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Text(
            game ? 'Onde comprar ou jogar' : 'Onde assistir',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (snapshot.connectionState != ConnectionState.done)
            const LinearProgressIndicator()
          else if (snapshot.hasError)
            const Text('Disponibilidade temporariamente indisponível.')
          else if (offers.isEmpty)
            const Text('Nenhuma oferta confirmada pela fonte.')
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final offer in offers)
                  ActionChip(
                    label: Text('${offer.name} · ${offer.group}'),
                    onPressed: offer.url.isEmpty
                        ? null
                        : () {
                            launchUrl(
                              Uri.parse(offer.url),
                              mode: LaunchMode.externalApplication,
                            );
                          },
                  ),
              ],
            ),
          Text(
            game
                ? 'Lojas: RAWG e Steam. Não indica inclusão em assinaturas.'
                : anime
                ? 'AniList · disponibilidade regional não confirmada.'
                : 'Disponibilidade regional via TMDB / JustWatch.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
      );
    },
  );
}

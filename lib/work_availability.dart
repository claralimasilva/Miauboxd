import 'app_failure.dart';

import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'shared_catalog.dart';
import 'catalog_screen.dart';
import 'discover_preferences.dart';
import 'library.dart';
import 'loading_skeleton.dart';
import 'game_prices.dart';

class AvailabilityOffer {
  const AvailabilityOffer(
    this.name,
    this.group,
    this.url, {
    this.logo = '',
    this.fallbackUrl = '',
  });
  final String name;
  final String group;
  final String url;
  final String logo;
  final String fallbackUrl;
}

class WorkAvailability {
  WorkAvailability(this.client);
  final http.Client client;

  static String providerLogo(Object? path) =>
      path is String && path.startsWith('/') && !path.startsWith('//')
      ? 'https://image.tmdb.org/t/p/w92$path'
      : '';

  static String storeName(String host) => switch (host) {
    'store.steampowered.com' => 'Steam',
    'store.playstation.com' => 'PlayStation Store',
    'www.epicgames.com' || 'store.epicgames.com' => 'Epic Games',
    'marketplace.xbox.com' || 'www.xbox.com' => 'Xbox',
    'www.gog.com' || 'gog.com' => 'GOG',
    'www.nintendo.com' || 'www.nintendo.co.uk' => 'Nintendo',
    _ => host,
  };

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
    if (entry.kind == MediaKind.book) return const [];
    tmdb = catalogAccessKey(tmdb);
    rawg = catalogAccessKey(rawg);
    final catalog = Catalog(client);
    final ids = [entry.id, ...entry.externalIds];
    if (entry.kind == MediaKind.game) {
      final offers = <AvailabilityOffer>[];
      final steamId = steamPriceAppId(entry);
      if (steamId != null) {
        offers.add(
          AvailabilityOffer(
            'Steam',
            'Loja',
            'https://store.steampowered.com/app/$steamId/',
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
                    {'key': rawg, 'page_size': '20'},
                  ),
                )
                as JsonMap;
        for (final row
            in (data['results'] as List? ?? []).whereType<JsonMap>()) {
          // Prefer product links over generic store links. Preserve distinct
          // Steam product IDs so an ambiguous edition is never priced.
          final rawUrl = cleanText(row['url']);
          final appId = steamAppIdFromStoreUrl(rawUrl);
          final url = appId == null
              ? rawUrl
              : 'https://store.steampowered.com/app/$appId/';
          if (!validLink(url)) continue;
          final host = Uri.parse(url).host;
          if (host == 'store.steampowered.com' && appId != null) {
            offers.removeWhere(
              (offer) =>
                  Uri.parse(offer.url).host == host &&
                  steamAppIdFromStoreUrl(offer.url) == null,
            );
            if (offers.any(
              (offer) => steamAppIdFromStoreUrl(offer.url) == appId,
            )) {
              continue;
            }
          } else if (offers.any((offer) => Uri.parse(offer.url).host == host)) {
            continue;
          }
          offers.add(AvailabilityOffer(storeName(host), 'Loja', url));
        }
      }
      return offers;
    }
    if (entry.kind == MediaKind.anime) {
      final regional = <AvailabilityOffer>[];
      if (tmdb.isNotEmpty) {
        try {
          for (final type in ['tv', 'movie']) {
            final exact = ids
                .where((id) => id.startsWith('tmdb:$type:'))
                .firstOrNull;
            String? matchId = exact?.split(':').last;
            if (matchId == null) {
              final search =
                  await catalog.get(
                        Uri.https('api.themoviedb.org', '/3/search/$type', {
                          'api_key': tmdb,
                          'query': entry.title,
                          'language': 'en-US',
                          'include_adult': 'false',
                        }),
                      )
                      as JsonMap;
              final matches = (search['results'] as List? ?? [])
                  .whereType<JsonMap>()
                  .where((row) => animeAvailabilityMatch(entry, row))
                  .toList();
              if (matches.length == 1) {
                matchId = matches.single['id']?.toString();
              }
            }
            if (matchId == null) continue;
            final linked = MediaEntry(
              id: 'tmdb:$type:$matchId',
              title: entry.title,
              kind: type == 'tv' ? MediaKind.series : MediaKind.film,
            );
            regional.addAll(await load(linked, tmdb: tmdb, country: country));
            break;
          }
        } catch (_) {
          /* AniList can still provide non-regional offers. */
        }
      }
      final ani = ids.where((id) => id.startsWith('anilist:')).firstOrNull;
      final mal = ids.where((id) => id.startsWith('mal:')).firstOrNull;
      final id = int.tryParse((ani ?? mal ?? '').split(':').last);
      if (id == null) return regional;
      final field = ani != null ? 'id' : 'idMal';
      try {
        final response = await client.post(
          Uri.https('graphql.anilist.co', '/'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'query':
                'query(\$id:Int){Media($field:\$id,type:ANIME){externalLinks{site url type} streamingEpisodes{site url}}}',
            'variables': {'id': id},
          }),
        );
        if (response.statusCode != 200) {
          throw const CatalogException('Indisponível');
        }
        final data = jsonDecode(response.body) as JsonMap;
        if (data['errors'] != null) {
          throw const CatalogException('Indisponível');
        }
        final media = (data['data'] as JsonMap?)?['Media'] as JsonMap?;
        final offers = <String, AvailabilityOffer>{};
        String providerKey(String name) =>
            name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        void addLink(JsonMap row) {
          final name = cleanText(row['site']);
          final url = cleanText(row['url']);
          if (name.isNotEmpty && validLink(url)) {
            offers.putIfAbsent(
              providerKey(name),
              () => AvailabilityOffer(name, 'Streaming', url),
            );
          }
        }

        // Prefer title-level legal streaming links, then individual episodes.
        for (final row
            in (media?['externalLinks'] as List? ?? []).whereType<JsonMap>()) {
          if (row['type'] == 'STREAMING') addLink(row);
        }
        for (final row
            in (media?['streamingEpisodes'] as List? ?? [])
                .whereType<JsonMap>()) {
          addLink(row);
        }
        if (regional.isNotEmpty) {
          return [
            for (final offer in regional)
              if (offer.group == 'Assinatura' &&
                  offers.containsKey(providerKey(offer.name)))
                AvailabilityOffer(
                  offer.name,
                  offer.group,
                  offers[providerKey(offer.name)]!.url,
                  logo: offer.logo,
                  fallbackUrl: offer.url,
                )
              else
                offer,
          ];
        }
        return offers.values.toList();
      } catch (_) {
        if (regional.isNotEmpty) return regional;
        rethrow;
      }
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
              logo: providerLogo(row['logo_path']),
            ),
    ];
  }
}

/// Reuse only fresh regional subscription evidence from the local catalog
/// cache. AniList's unconfirmed regional links and rental/purchase offers
/// cannot qualify a work for this filter. No network or key is needed.
Future<Map<String, DateTime>> cachedWishlistSubscriptions(
  Iterable<MediaEntry> entries,
  SharedPreferences prefs,
  Set<String> subscriptions, {
  required String country,
  bool Function()? isCancelled,
}) async {
  if (subscriptions.isEmpty) return {};
  final candidates = entries
      .where(
        (entry) =>
            entry.kind != MediaKind.game && entry.status == MediaStatus.planned,
      )
      .toList();
  final matches = <String, DateTime>{};
  final inner = http.Client();
  var cursor = 0;
  Future<void> worker() async {
    while (cursor < candidates.length && isCancelled?.call() != true) {
      final entry = candidates[cursor++];
      final transport = ApiCacheClient(
        inner,
        prefs,
        cacheOnly: true,
        closeInner: false,
        isCancelled: isCancelled,
      );
      try {
        final offers = await WorkAvailability(
          transport,
        ).load(entry, tmdb: 'local-cache-only', country: country);
        final expiry = transport.earliestCacheExpiry;
        if (expiry != null &&
            expiry.isAfter(DateTime.now()) &&
            offers.any(
              (offer) =>
                  offer.group == 'Assinatura' &&
                  isPreferredStreamingOffer(offer, subscriptions),
            )) {
          matches[entry.id] = expiry;
        }
      } catch (_) {
        // A miss is unknown, never treated as confirmed availability.
      } finally {
        transport.close();
      }
    }
  }

  try {
    await Future.wait(List.generate(4, (_) => worker()));
  } finally {
    inner.close();
  }
  return matches;
}

class WorkAvailabilityPanel extends StatefulWidget {
  const WorkAvailabilityPanel({
    super.key,
    required this.entry,
    this.showGamePrices = true,
  });
  final MediaEntry entry;
  final bool showGamePrices;

  @override
  State<WorkAvailabilityPanel> createState() => _WorkAvailabilityPanelState();
}

class _WorkAvailabilityPanelState extends State<WorkAvailabilityPanel> {
  ApiCacheClient? client;
  late Future<List<AvailabilityOffer>> pending = load();
  String country = 'BR';
  Set<String> subscriptions = {};

  @override
  void didUpdateWidget(covariant WorkAvailabilityPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id) {
      client?.close();
      pending = load();
    }
  }

  Future<List<AvailabilityOffer>> load() async {
    final entry = widget.entry;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || entry.id != widget.entry.id) return [];
    country = prefs.getString('availability_country') ?? 'BR';
    subscriptions = (prefs.getStringList(discoverSubscriptionsKey) ?? [])
        .toSet();
    final transport = ApiCacheClient(http.Client(), prefs);
    client = transport;
    return WorkAvailability(transport).load(
      entry,
      tmdb: await storage.read(key: 'tmdb') ?? '',
      rawg: await storage.read(key: 'rawg') ?? '',
      country: country,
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
      final canShowPrices =
          sharedCatalogEnabled &&
          widget.showGamePrices &&
          supportsSteamPrices(widget.entry);
      final steamId = canShowPrices
          ? steamPriceAppIdForOffers(widget.entry, offers.map((o) => o.url))
          : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),
          Text(
            game ? 'Onde comprar ou jogar' : 'Onde assistir',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (snapshot.connectionState != ConnectionState.done)
            const AvailabilitySkeleton()
          else if (snapshot.hasError) ...[
            Text(
              snapshot.error is CatalogException
                  ? (snapshot.error as CatalogException).message
                  : AppFailure.describe(
                      snapshot.error!,
                      fallback: FailureKind.unavailable,
                    ),
            ),
            TextButton.icon(
              onPressed: () => setState(() {
                client?.close();
                pending = load();
              }),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Tentar novamente'),
            ),
          ] else if (offers.isEmpty)
            const Text('Nenhuma oferta confirmada pela fonte.')
          else
            CompactAvailabilityOffers(
              offers: offers,
              game: game,
              subscriptions: subscriptions,
            ),
          if (steamId != null)
            GamePricesPanel(key: ValueKey(steamId), appId: steamId)
          else if (canShowPrices &&
              snapshot.connectionState == ConnectionState.done &&
              !snapshot.hasError)
            Text(
              'Preço não confirmado: a edição da Steam não foi identificada.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          Text(
            game
                ? 'Lojas: RAWG e Steam. Não indica inclusão em assinaturas.'
                : anime
                ? 'TMDB / JustWatch quando identificado; AniList sem confirmação regional.'
                : 'Disponibilidade em $country · TMDB / JustWatch.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
      );
    },
  );
}

/// Compact provider logos grouped by offer type; game stores retain names.
class CompactAvailabilityOffers extends StatefulWidget {
  const CompactAvailabilityOffers({
    super.key,
    required this.offers,
    this.game = false,
    this.subscriptions = const {},
  });

  final List<AvailabilityOffer> offers;
  final bool game;
  final Set<String> subscriptions;

  @override
  State<CompactAvailabilityOffers> createState() =>
      _CompactAvailabilityOffersState();
}

class _CompactAvailabilityOffersState extends State<CompactAvailabilityOffers> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    // All watchable offers stay visible. Subscribed providers appear first.
    final immediate = widget.game
        ? widget.offers.take(4).toList()
        : widget.offers
              .where(
                (offer) => offer.group != 'Compra' && offer.group != 'Aluguel',
              )
              .toList();
    if (!widget.game && widget.subscriptions.isNotEmpty) {
      final preferred = immediate
          .where(
            (offer) => isPreferredStreamingOffer(offer, widget.subscriptions),
          )
          .toList();
      immediate.removeWhere(preferred.contains);
      immediate.insertAll(0, preferred);
    }
    final other = widget.offers
        .where((offer) => !immediate.contains(offer))
        .toList();
    Widget tiles(List<AvailabilityOffer> offers, {bool names = false}) => Wrap(
      spacing: 6,
      runSpacing: 8,
      children: [
        for (final offer in offers)
          _AvailabilityTile(offer: offer, game: names),
      ],
    );

    Widget group(String title, List<AvailabilityOffer> offers) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 4),
          tiles(offers),
        ],
      ),
    );

    final sections = <String, List<AvailabilityOffer>>{};
    for (final offer in immediate) {
      final title = switch (offer.group) {
        'Assinatura' => 'Por assinatura',
        _ => offer.group,
      };
      sections.putIfAbsent(title, () => []).add(offer);
    }
    final purchases = other.where((o) => o.group == 'Compra').toList();
    final rentals = other.where((o) => o.group == 'Aluguel').toList();
    final moreLabel = widget.game
        ? 'Ver mais (${other.length})'
        : purchases.isEmpty
        ? 'Aluguel (${rentals.length})'
        : rentals.isEmpty
        ? 'Compra (${purchases.length})'
        : 'Compra e aluguel (${other.length})';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.game)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: tiles(immediate, names: true),
          )
        else
          for (final section in sections.entries)
            group(section.key, section.value),
        if (other.isNotEmpty)
          TextButton.icon(
            onPressed: () => setState(() => expanded = !expanded),
            icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            label: Text(expanded ? 'Ver menos' : moreLabel),
          ),
        if (expanded && other.isNotEmpty)
          if (widget.game)
            tiles(other, names: true)
          else ...[
            if (rentals.isNotEmpty) group('Aluguel', rentals),
            if (purchases.isNotEmpty) group('Compra', purchases),
          ],
      ],
    );
  }
}

/// Let the OS open supported app links, or the browser. Never guess provider IDs.
Future<bool> openAvailabilityOffer(
  AvailabilityOffer offer, {
  Future<bool> Function(Uri)? open,
}) async {
  final launcher =
      open ?? (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
  for (final url in {offer.url, offer.fallbackUrl}) {
    if (!WorkAvailability.validLink(url)) continue;
    try {
      if (await launcher(Uri.parse(url))) return true;
    } catch (_) {
      // Try the source's regional watch page if the direct link cannot open.
    }
  }
  return false;
}

class _AvailabilityTile extends StatelessWidget {
  const _AvailabilityTile({required this.offer, required this.game});

  final AvailabilityOffer offer;
  final bool game;

  String get initials {
    final words = offer.name.trim().split(RegExp(r'\s+'));
    return words
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => String.fromCharCode(word.runes.first).toUpperCase())
        .join();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final linkAvailable =
        WorkAvailability.validLink(offer.url) ||
        WorkAvailability.validLink(offer.fallbackUrl);
    final fallback = Center(
      child: Text(
        initials,
        style: theme.textTheme.titleMedium?.copyWith(
          color: colors.onSecondaryContainer,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    final radius = BorderRadius.circular(12);
    return Tooltip(
      message: '${offer.name} · ${offer.group}',
      child: Semantics(
        button: true,
        enabled: linkAvailable,
        label: '${offer.name}, ${offer.group}',
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: !linkAvailable
                ? null
                : () async {
                    final opened = await openAvailabilityOffer(offer);
                    if (!opened && context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                          content: Text('Não foi possível abrir o serviço.'),
                        ),
                      );
                    }
                  },
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: SizedBox(
                width: game ? 68 : 48,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: radius,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: offer.logo.isEmpty
                          ? fallback
                          : CachedNetworkImage(
                              imageUrl: offer.logo,
                              fit: BoxFit.cover,
                              memCacheWidth: 92,
                              placeholder: (_, _) => fallback,
                              errorWidget: (_, _, _) => fallback,
                            ),
                    ),
                    if (game) ...[
                      const SizedBox(height: 4),
                      Text(
                        offer.name,
                        style: theme.textTheme.labelSmall,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AvailabilitySkeleton extends StatelessWidget {
  const AvailabilitySkeleton({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Carregando disponibilidade',
    child: const Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        SkeletonBlock(width: 46, height: 46, radius: 12),
        SkeletonBlock(width: 46, height: 46, radius: 12),
        SkeletonBlock(width: 46, height: 46, radius: 12),
      ],
    ),
  );
}

class AvailabilityCountryTile extends StatefulWidget {
  const AvailabilityCountryTile({super.key, required this.prefs});
  final SharedPreferences prefs;

  @override
  State<AvailabilityCountryTile> createState() =>
      _AvailabilityCountryTileState();
}

class _AvailabilityCountryTileState extends State<AvailabilityCountryTile> {
  static const countries = {
    'BR': 'Brasil',
    'PT': 'Portugal',
    'US': 'Estados Unidos',
    'EE': 'Estônia',
    'GB': 'Reino Unido',
    'ES': 'Espanha',
    'FR': 'França',
    'DE': 'Alemanha',
    'CA': 'Canadá',
    'JP': 'Japão',
    'AR': 'Argentina',
    'MX': 'México',
  };

  @override
  Widget build(BuildContext context) {
    final stored = widget.prefs.getString('availability_country') ?? 'BR';
    final country = countries.containsKey(stored) ? stored : 'BR';
    return Card(
      child: ListTile(
        leading: const Icon(Icons.public_rounded),
        title: const Text('País de disponibilidade'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Catálogo regional de filmes e séries'),
            DropdownButton<String>(
              isExpanded: true,
              value: country,
              items: [
                for (final item in countries.entries)
                  DropdownMenuItem(value: item.key, child: Text(item.value)),
              ],
              onChanged: (value) async {
                if (value == null) return;
                await widget.prefs.setString('availability_country', value);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
      ),
    );
  }
}

bool animeAvailabilityMatch(MediaEntry entry, JsonMap row) {
  String normalize(Object? value) =>
      cleanText(value).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final title = normalize(entry.title);
  if (title.isEmpty || row['adult'] == true) return false;
  if (![
    row['name'],
    row['title'],
    row['original_name'],
    row['original_title'],
  ].any((value) => normalize(value) == title)) {
    return false;
  }
  if (!(row['genre_ids'] as List? ?? []).contains(16)) return false;
  final year = cleanText(
    row['first_air_date'] ?? row['release_date'],
  ).split('-').first;
  return entry.releaseYear.isNotEmpty && year == entry.releaseYear;
}

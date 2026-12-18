// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'shared_catalog.dart';

const gamePriceTtl = Duration(hours: 24);

/// Accept a verified product URL, never a search URL or a lookalike host.
int? steamAppIdFromStoreUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'store.steampowered.com' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443) {
    return null;
  }
  final match = RegExp(r'^/app/([1-9][0-9]*)(?:/|$)').firstMatch(uri.path);
  final id = int.tryParse(match?.group(1) ?? '');
  return id != null && id <= 4294967295 ? id : null;
}

int? steamPriceAppIdForOffers(MediaEntry entry, Iterable<String> urls) {
  if (entry.kind != MediaKind.game || entry.isSoftware) return null;
  final ids = {
    ...catalogIdentifiers(entry)
        .where((id) => id.startsWith('steam:'))
        .map((id) => int.tryParse(id.substring(6)))
        .whereType<int>(),
    for (final url in urls)
      if (steamAppIdFromStoreUrl(url) case final id?) id,
  };
  return ids.length == 1 && ids.single > 0 && ids.single <= 4294967295
      ? ids.single
      : null;
}

/// Only exact Steam identities, never a title guess or a console instance.
int? steamPriceAppId(MediaEntry entry) {
  if (entry.kind != MediaKind.game ||
      entry.isSoftware ||
      entry.playStation.isNotEmpty ||
      entry.id.startsWith('psn:') ||
      entry.source.toLowerCase() == 'playstation') {
    return null;
  }
  final ids = catalogIdentifiers(entry)
      .where((id) => id.startsWith('steam:'))
      .map((id) => int.tryParse(id.substring(6)))
      .whereType<int>()
      .where((id) => id > 0 && id <= 4294967295)
      .toSet();
  final fromUrl = steamAppIdFromStoreUrl(entry.sourceUrl);
  if (fromUrl != null) ids.add(fromUrl);
  return ids.length == 1 ? ids.single : null;
}

class GamePriceQuote {
  const GamePriceQuote({
    required this.checkedAt,
    this.link,
    this.dealLink,
    this.retail,
    this.keyshops,
    this.historicalRetail,
    this.historicalKeyshops,
    this.regularRetail,
    this.discount,
    this.expiry,
  });

  final DateTime checkedAt;
  final Uri? link, dealLink;
  final int? retail, keyshops, historicalRetail, historicalKeyshops;
  final int? regularRetail, discount;
  final DateTime? expiry;
  bool get expired => expiry != null && !expiry!.isAfter(DateTime.now());
  bool freshAt(DateTime now, {required bool steam}) {
    final validUntil = checkedAt.add(
      steam && (discount ?? 0) > 0 && expiry != null
          ? const Duration(days: 7)
          : gamePriceTtl,
    );
    return now.isBefore(validUntil) &&
        (!steam || expiry == null || now.isBefore(expiry!));
  }

  bool get discounted =>
      !expired &&
      retail != null &&
      regularRetail != null &&
      regularRetail! > retail! &&
      (discount ?? 0) > 0;

  bool get hasPrices =>
      retail != null ||
      keyshops != null ||
      historicalRetail != null ||
      historicalKeyshops != null;

  factory GamePriceQuote.fromJson(
    Object? value,
    int appId, {
    bool steam = false,
  }) {
    if (value is! Map ||
        value['appId'] != '$appId' ||
        value['region'] != 'br' ||
        (steam ? value['source'] != 'itad' : value['source'] == 'itad') ||
        value['checkedAt'] is! String) {
      throw const FormatException('Preço inválido.');
    }
    final at = DateTime.parse(value['checkedAt'] as String).toLocal();
    if (at.isAfter(DateTime.now().add(const Duration(minutes: 5)))) {
      throw const FormatException('Data inválida.');
    }
    final offer = value['offer'];
    if (offer == null) return GamePriceQuote(checkedAt: at);
    if (offer is! Map ||
        offer['currency'] != 'BRL' ||
        offer['url'] is! String) {
      throw const FormatException('Oferta inválida.');
    }
    final uri = Uri.parse(offer['url'] as String);
    final validHost = steam
        ? const {
            'isthereanydeal.com',
            'www.isthereanydeal.com',
            'next.isthereanydeal.com',
          }.contains(uri.host)
        : uri.host == 'gg.deals' &&
              !uri.hasQuery &&
              !uri.hasFragment &&
              RegExp(r'^/game/[a-zA-Z0-9-]+/$').hasMatch(uri.path);
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        !validHost) {
      throw const FormatException('Link inválido.');
    }
    int? amount(String key) {
      final v = offer[key];
      if (v == null) return null;
      if (v is! int || v < 0 || v > 999999999) {
        throw const FormatException('Valor inválido.');
      }
      return v;
    }

    final cut = steam ? amount('discount') : null;
    if (cut != null && cut > 100) {
      throw const FormatException('Desconto inválido.');
    }
    final expiry = steam && offer['expiry'] != null
        ? DateTime.parse(offer['expiry'] as String)
        : null;
    final dealLink = steam && offer['dealUrl'] is String
        ? Uri.tryParse(offer['dealUrl'] as String)
        : null;
    if (dealLink != null &&
        (dealLink.scheme != 'https' ||
            dealLink.port != 443 ||
            dealLink.userInfo.isNotEmpty ||
            !const {
              'itad.link',
              'isthereanydeal.com',
              'www.isthereanydeal.com',
              'next.isthereanydeal.com',
            }.contains(dealLink.host))) {
      throw const FormatException('Link de oferta inválido.');
    }
    return GamePriceQuote(
      checkedAt: at,
      link: uri,
      dealLink: dealLink,
      regularRetail: steam ? amount('regularRetail') : null,
      discount: cut,
      expiry: expiry,
      retail: amount('currentRetail'),
      keyshops: amount('currentKeyshops'),
      historicalRetail: amount('historicalRetail'),
      historicalKeyshops: amount('historicalKeyshops'),
    );
  }
}

String formatGamePrice(int cents) {
  if (cents == 0) return 'Gratuito';
  final whole = (cents ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return 'R\$ $whole,${(cents % 100).toString().padLeft(2, '0')}';
}

typedef PriceRequest = Future<http.Response> Function(Map<String, Object>);

/// Public regional prices only. No account-specific data is cached.
class GamePriceService {
  GamePriceService({
    this.request = requestSharedCatalog,
    this.persist = false,
    this.steam = false,
  });
  final bool steam;
  final bool persist;
  String get _diskPrefix => steam ? 'steam_price_br_v1:' : 'game_price_br_v1:';
  Future<void> _diskQueue = Future<void>.value();
  final PriceRequest request;
  final _cache = <int, GamePriceQuote>{};
  final _pending = <int, Future<GamePriceQuote>>{};
  final _retryAfter = <int, DateTime>{};
  DateTime? _globalBackoff;

  GamePriceQuote? cached(int id) => _cache[id];

  Future<GamePriceQuote> read(int id) async {
    if (id < 1 || id > 4294967295) {
      throw const FormatException('Jogo inválido.');
    }
    final now = DateTime.now();
    final existing = cached(id);
    if (existing != null && existing.freshAt(now, steam: steam)) {
      return existing;
    }
    final active = _pending[id];
    if (active != null) return active;
    if ((_retryAfter[id]?.isAfter(now) ?? false) ||
        (_globalBackoff?.isAfter(now) ?? false)) {
      throw const FormatException('Tente novamente mais tarde.');
    }
    _retryAfter.removeWhere((_, until) => !until.isAfter(now));
    if (_pending.length >= 5 || _retryAfter.length >= 128) {
      throw const FormatException('Tente novamente mais tarde.');
    }
    final task = _restoreOrFetch(id);
    _pending[id] = task;
    try {
      return await task;
    } finally {
      _pending.remove(id);
    }
  }

  void _remember(int id, GamePriceQuote quote) {
    _cache.remove(id);
    _cache[id] = quote;
    if (_cache.length > 64) _cache.remove(_cache.keys.first);
  }

  Future<GamePriceQuote> _restoreOrFetch(int id) async {
    if (persist && cached(id) == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString('$_diskPrefix$id');
        if (raw != null) {
          final quote = GamePriceQuote.fromJson(
            jsonDecode(raw),
            id,
            steam: steam,
          );
          _remember(id, quote);
          if (quote.freshAt(DateTime.now(), steam: steam)) {
            return quote;
          }
        }
      } catch (_) {
        // A disposable cache failure must not block the catalog.
      }
    }
    return _fetch(id);
  }

  Future<void> _saveDisk(int id, String body) async {
    if (!persist || body.length > 4096) return;
    final task = _diskQueue.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_diskPrefix$id', body);
      final keys = prefs
          .getKeys()
          .where((k) => k.startsWith(_diskPrefix))
          .toList();
      String stamp(String k) {
        try {
          return (jsonDecode(prefs.getString(k)!) as Map)['checkedAt']
              as String;
        } catch (_) {
          return '';
        }
      }

      keys.sort((a, b) => stamp(a).compareTo(stamp(b)));
      while (keys.length > 128) {
        await prefs.remove(keys.removeAt(0));
      }
    });
    _diskQueue = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    try {
      await task;
    } catch (_) {
      /* cache is optional */
    }
  }

  Future<GamePriceQuote> _fetch(int id) async {
    try {
      final response = await request(
        steam
            ? {
                'provider': 'itad',
                'path': '/games/lookup/v1',
                'params': {'appid': '$id', 'country': 'BR'},
              }
            : {
                'provider': 'ggdeals',
                'path': '/v1/prices/by-steam-app-id/',
                'params': {'ids': '$id', 'region': 'br'},
              },
      );
      if (response.statusCode != 200) {
        if (steam && const {401, 403, 503}.contains(response.statusCode)) {
          _globalBackoff = DateTime.now().add(const Duration(minutes: 15));
        }
        if (response.statusCode == 429) {
          final seconds =
              int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
          _globalBackoff = DateTime.now().add(
            Duration(seconds: seconds.clamp(60, 86400).toInt()),
          );
        }
        throw const FormatException('Preços temporariamente indisponíveis.');
      }
      final quote = GamePriceQuote.fromJson(
        jsonDecode(response.body),
        id,
        steam: steam,
      );
      _remember(id, quote);
      await _saveDisk(id, response.body);
      return quote;
    } catch (_) {
      _retryAfter[id] = DateTime.now().add(const Duration(minutes: 1));
      rethrow;
    }
  }
}

final gamePriceService = GamePriceService(persist: true);
final steamPriceService = GamePriceService(persist: true, steam: true);

class GamePricesPanel extends StatefulWidget {
  const GamePricesPanel({
    super.key,
    required this.appId,
    this.service,
    this.steamService,
  });
  final int appId;
  final GamePriceService? service;
  final GamePriceService? steamService;

  @override
  State<GamePricesPanel> createState() => _GamePricesPanelState();
}

class _GamePricesPanelState extends State<GamePricesPanel> {
  GamePriceService get service => widget.service ?? gamePriceService;
  GamePriceService get steam => widget.steamService ?? steamPriceService;
  bool _busy = false;
  bool _error = false;
  bool _steamBusy = false;
  bool _steamError = false;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _loadSteam();
  }

  Future<void> _loadSteam() async {
    if (_steamBusy) return;
    setState(() {
      _steamBusy = true;
      _steamError = false;
    });
    try {
      await steam.read(widget.appId);
    } catch (_) {
      if (mounted) setState(() => _steamError = true);
    } finally {
      if (mounted) setState(() => _steamBusy = false);
    }
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = false;
    });
    try {
      await service.read(widget.appId);
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (_expanded) _load();
  }

  Widget _linkedName(String label, Uri? url, {TextStyle? style}) {
    if (url == null) return Text(label, style: style);
    return Semantics(
      link: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () async {
          try {
            if (await launchUrl(url, mode: LaunchMode.externalApplication)) {
              return;
            }
          } catch (_) {
            /* Optional external link. */
          }
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Não foi possível abrir o link.')),
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            label,
            style: (style ?? Theme.of(context).textTheme.bodyMedium)?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              decoration: TextDecoration.underline,
            ),
          ),
        ),
      ),
    );
  }

  String _dateLabel(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  String _stamp(GamePriceQuote quote) {
    final date = quote.checkedAt;
    final stale = !quote.freshAt(DateTime.now(), steam: quote.discount != null);
    return '${stale ? 'Desatualizado • ' : ''}Consultado em ${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} às ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final quote = service.cached(widget.appId);
    final price = steam.cached(widget.appId);
    final theme = Theme.of(context);
    final link = quote?.link;
    final steamLink = price?.link;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Onde comprar • PC (Brasil)',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            _linkedName(
              'Steam',
              price != null && !price.expired
                  ? price.dealLink ??
                        steamLink ??
                        Uri.https(
                          'store.steampowered.com',
                          '/app/${widget.appId}/',
                        )
                  : Uri.https(
                      'store.steampowered.com',
                      '/app/${widget.appId}/',
                    ),
            ),
            if (_steamBusy && price == null) const LinearProgressIndicator(),
            if (price != null && price.retail != null && !price.expired) ...[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (price.discounted)
                    Text(
                      formatGamePrice(price.regularRetail!),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        decoration: TextDecoration.lineThrough,
                      ),
                    ),
                  Text(
                    formatGamePrice(price.retail!),
                    style: theme.textTheme.titleMedium,
                  ),
                  if (price.discounted)
                    Text(
                      '(-${price.discount}%)',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                ],
              ),
            ] else if (!_steamBusy)
              const Text('Preço da Steam indisponível.'),
            if (price != null && price.discounted && price.expiry != null)
              Text(
                'Oferta até ${_dateLabel(price.expiry!.toLocal())}',
                style: theme.textTheme.bodySmall,
              ),
            if (price != null)
              Text(_stamp(price), style: theme.textTheme.bodySmall),
            if (_steamError ||
                (price != null && !price.freshAt(DateTime.now(), steam: true)))
              TextButton(
                onPressed: _steamBusy ? null : _loadSteam,
                child: const Text('Tentar atualizar'),
              ),
            if (steamLink != null)
              _linkedName(
                'Fonte: IsThereAnyDeal',
                steamLink,
                style: theme.textTheme.bodySmall,
              ),
            TextButton.icon(
              onPressed: _toggle,
              icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
              label: Text(_expanded ? 'Ver menos' : 'Ver mais'),
            ),
            if (_expanded) ...[
              const Divider(),
              if (_busy) const LinearProgressIndicator(),
              if (_error)
                TextButton(
                  onPressed: _busy ? null : _load,
                  child: const Text('Tentar consultar outras ofertas'),
                ),
              if (quote != null) ...[
                if (!quote.hasPrices)
                  const Text('Sem outros preços disponíveis nesta região.'),
                if (quote.retail != null)
                  _linkedName(
                    'Lojas oficiais: ${formatGamePrice(quote.retail!)}',
                    link,
                  ),
                if (quote.historicalRetail != null)
                  _linkedName(
                    'Menor histórico (oficiais): ${formatGamePrice(quote.historicalRetail!)}',
                    link,
                  ),
                if (quote.keyshops != null)
                  _linkedName(
                    'Revendedores de chaves: ${formatGamePrice(quote.keyshops!)}',
                    link,
                  ),
                if (quote.historicalKeyshops != null)
                  _linkedName(
                    'Menor histórico (chaves): ${formatGamePrice(quote.historicalKeyshops!)}',
                    link,
                  ),
                Text(_stamp(quote), style: theme.textTheme.bodySmall),
                if (link != null)
                  _linkedName(
                    'Fonte: GG.deals',
                    link,
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'shared_catalog.dart';

const gamePriceTtl = Duration(hours: 24);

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
  return ids.length == 1 ? ids.single : null;
}

class GamePriceQuote {
  const GamePriceQuote({
    required this.checkedAt,
    this.link,
    this.retail,
    this.keyshops,
    this.historicalRetail,
    this.historicalKeyshops,
  });

  final DateTime checkedAt;
  final Uri? link;
  final int? retail, keyshops, historicalRetail, historicalKeyshops;

  bool get hasPrices =>
      retail != null ||
      keyshops != null ||
      historicalRetail != null ||
      historicalKeyshops != null;

  factory GamePriceQuote.fromJson(Object? value, int appId) {
    if (value is! Map ||
        value['appId'] != '$appId' ||
        value['region'] != 'br' ||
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
    if (uri.scheme != 'https' ||
        uri.host != 'gg.deals' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !RegExp(r'^/game/[a-zA-Z0-9-]+/$').hasMatch(uri.path)) {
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

    return GamePriceQuote(
      checkedAt: at,
      link: uri,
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
  GamePriceService({this.request = requestSharedCatalog, this.persist = false});
  final bool persist;
  static const _diskPrefix = 'game_price_br_v1:';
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
    if (existing != null && now.difference(existing.checkedAt) < gamePriceTtl) {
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
          final quote = GamePriceQuote.fromJson(jsonDecode(raw), id);
          _remember(id, quote);
          if (DateTime.now().difference(quote.checkedAt) < gamePriceTtl) {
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
      final response = await request({
        'provider': 'ggdeals',
        'path': '/v1/prices/by-steam-app-id/',
        'params': {'ids': '$id', 'region': 'br'},
      });
      if (response.statusCode != 200) {
        if (response.statusCode == 429) {
          final seconds =
              int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
          _globalBackoff = DateTime.now().add(
            Duration(seconds: seconds.clamp(60, 86400).toInt()),
          );
        }
        throw const FormatException('Preços temporariamente indisponíveis.');
      }
      final quote = GamePriceQuote.fromJson(jsonDecode(response.body), id);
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

class GamePricesPanel extends StatefulWidget {
  const GamePricesPanel({super.key, required this.appId, this.service});
  final int appId;
  final GamePriceService? service;

  @override
  State<GamePricesPanel> createState() => _GamePricesPanelState();
}

class _GamePricesPanelState extends State<GamePricesPanel> {
  GamePriceService get service => widget.service ?? gamePriceService;
  bool _busy = false;
  bool _error = false;
  bool _showKeyshops = false;

  @override
  void initState() {
    super.initState();
    final quote = service.cached(widget.appId);
    if (quote == null ||
        DateTime.now().difference(quote.checkedAt) >= gamePriceTtl) {
      _load();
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

  @override
  Widget build(BuildContext context) {
    final quote = service.cached(widget.appId);
    final stale =
        quote != null &&
        DateTime.now().difference(quote.checkedAt) >= gamePriceTtl;
    final theme = Theme.of(context);
    final link = quote?.link;
    final date = quote?.checkedAt;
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
            if (!_busy && (quote == null || stale || _error))
              TextButton.icon(
                onPressed: _busy ? null : _load,
                icon: const Icon(Icons.sell_outlined),
                label: Text(
                  quote == null ? 'Consultar preços' : 'Atualizar preços',
                ),
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_error) const Text('Preços temporariamente indisponíveis.'),
            if (quote != null) ...[
              if (!quote.hasPrices)
                const Text('Sem preços disponíveis nesta região.'),
              if (quote.retail != null)
                Text('Lojas oficiais: ${formatGamePrice(quote.retail!)}'),
              if (quote.historicalRetail != null)
                Text(
                  'Menor histórico (oficiais): ${formatGamePrice(quote.historicalRetail!)}',
                ),
              if (quote.keyshops != null ||
                  quote.historicalKeyshops != null) ...[
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _showKeyshops = !_showKeyshops),
                  icon: Icon(
                    _showKeyshops ? Icons.expand_less : Icons.expand_more,
                  ),
                  label: Text(_showKeyshops ? 'Ver menos' : 'Ver mais'),
                ),
                if (_showKeyshops) ...[
                  if (quote.keyshops != null)
                    Text(
                      'Revendedores de chaves: ${formatGamePrice(quote.keyshops!)}',
                    ),
                  if (quote.historicalKeyshops != null)
                    Text(
                      'Menor histórico (chaves): ${formatGamePrice(quote.historicalKeyshops!)}',
                    ),
                ],
              ],
              if (date != null)
                Text(
                  '${stale ? 'Desatualizado • ' : ''}Consultado em ${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} às ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
                  style: theme.textTheme.bodySmall,
                ),
              if (link != null)
                TextButton(
                  onPressed: () =>
                      launchUrl(link, mode: LaunchMode.externalApplication),
                  child: const Text('Comparar preços • GG.deals'),
                )
              else
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.https('gg.deals', '/'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: const Text('Fonte: GG.deals'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

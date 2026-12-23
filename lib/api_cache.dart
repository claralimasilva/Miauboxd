import 'dart:convert';

import 'http_date.dart';
import 'api_diagnostics.dart';
import 'shared_catalog.dart';
import 'cache_rules.dart';
import 'cache_store.dart';
import 'request_queue.dart';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// JSON payloads from catalog APIs are UTF-8, including vendor +json types.
/// Fall back to the transport's decoding only for genuinely non-UTF-8 bodies.
String catalogJsonBody(http.Response response) {
  try {
    return utf8.decode(response.bodyBytes);
  } on FormatException {
    return response.body;
  }
}

class ApiCacheClient extends http.BaseClient {
  ApiCacheClient(
    this.inner,
    this.prefs, {
    DateTime Function()? clock,
    this.background = false,
    this.isCancelled,
    this.closeInner = true,
    this.sharedTransport = requestSharedCatalog,
    this.allowSharedFallback = sharedCatalogEnabled,
    this.revalidateFreshCache = false,
    this.cacheOnly = false,
  }) : clock = clock ?? DateTime.now;
  final http.Client inner;
  final Future<http.Response> Function(Map<String, Object>) sharedTransport;
  final bool allowSharedFallback;
  final bool revalidateFreshCache;

  /// Strict local read: never forwards requests or consumes provider credits.
  final bool cacheOnly;
  DateTime? earliestCacheExpiry;
  final bool background;
  final bool Function()? isCancelled;
  final bool closeInner;
  bool _closed = false;
  bool get cancelled => _closed || (isCancelled?.call() ?? false);
  void _checkCancelled() {
    if (cancelled) throw http.ClientException('Consulta cancelada');
  }

  final SharedPreferences prefs;
  final DateTime Function() clock;
  bool usedStaleData = false;
  final _pending = <String, Future<http.Response>>{};
  DateTime? oldestStaleData;
  static final _queues = <String, RequestQueue>{};
  static final _failures = <String, int>{};
  static final _pausedUntil = <String, DateTime>{};
  static final _inFlight = CallSharing<http.Response>();
  static int episodeGeneration = 0;

  bool _paused(String host) {
    final until = _pausedUntil[host];
    if (until == null) return false;
    if (clock().isBefore(until)) return true;
    _pausedUntil.remove(host);
    _failures.remove(host);
    return false;
  }

  void _recordFailure(String host) {
    if (_paused(host)) return;
    final count = (_failures[host] ?? 0) + 1;
    _failures[host] = count;
    if (count >= 3) {
      _pausedUntil[host] = clock().add(const Duration(minutes: 2));
    }
  }

  void _recordSuccess(String host) {
    _failures.remove(host);
    _pausedUntil.remove(host);
  }

  static Duration intervalFor(String host) => switch (host) {
    'api.jikan.moe' => const Duration(milliseconds: 1000),
    'graphql.anilist.co' => const Duration(milliseconds: 1500),
    'api.themoviedb.org' => const Duration(milliseconds: 500),
    'api.tvmaze.com' => const Duration(milliseconds: 500),
    // Mesmo intervalo que a descoberta de livros já respeitava.
    'openlibrary.org' => const Duration(milliseconds: 1100),
    _ => const Duration(seconds: 1),
  };
  static const _prefix = 'api_cache_v1:';
  static const episodePrefix = 'api_episode_v1:';

  bool _episodeRequest(http.Request request) {
    final path = request.url.path;
    return path.contains('/episodes') ||
        path.contains('/episode/') ||
        path.contains('/episodebynumber') ||
        path.contains('/season/') ||
        (request.url.host == 'kitsu.io' && path.endsWith('/mappings'));
  }

  String _key(http.Request request) {
    final query = Map<String, List<String>>.from(request.url.queryParametersAll)
      ..removeWhere(
        (name, _) =>
            const {'api_key', 'apikey', 'key'}.contains(name.toLowerCase()),
      );
    final sorted = <String, List<String>>{};
    for (final name in query.keys.toList()..sort()) {
      sorted[name] = query[name]!;
    }
    return '${_episodeRequest(request) ? episodePrefix : _prefix}${request.method}:${request.url.replace(queryParameters: sorted)}:${request.method == 'POST' ? request.body : ''}';
  }

  Duration _ttl(http.Request request) {
    final path = request.url.path;
    final query = request.url.queryParameters;
    if (path.endsWith('/watch/providers') ||
        path.endsWith('/stores') ||
        request.body.contains('streamingEpisodes')) {
      return const Duration(hours: 24);
    }
    if (_episodeRequest(request)) return const Duration(hours: 6);
    if (path.contains('search') ||
        query.keys.any(['q', 's', 'search', 'query'].contains) ||
        request.body.contains('"search"')) {
      return const Duration(hours: 6);
    }
    if (path.contains('/trending/') ||
        path.contains('now_playing') ||
        path.contains('on_the_air') ||
        path.contains('seasons/now') ||
        query.containsKey('dates') ||
        request.body.contains('seasonYear')) {
      return const Duration(hours: 12);
    }
    if (path.contains('/popular') ||
        path.contains('/top/') ||
        path == '/api/games' ||
        request.method == 'POST') {
      return const Duration(hours: 24);
    }
    return const Duration(days: 7);
  }

  Map<String, dynamic>? _decode(String? value) {
    try {
      if (value == null) return null;
      final decoded = jsonDecode(value);
      if (decoded is! Map<String, dynamic> ||
          decoded['time'] is! int ||
          decoded['body'] is! String) {
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _read(String key) => _decode(prefs.getString(key));

  Future<Map<String, dynamic>?> _readCache(String key) async {
    final store = await CacheStore.ready();
    if (store != null) {
      try {
        return _decode(await store.read(key, now: clock()));
      } catch (_) {
        // A temporary database failure should not hide legacy offline data.
        return _read(key);
      }
    }
    return _read(key);
  }

  // "Não encontrado" fica em um registro à parte, para nunca apagar a última
  // ficha válida, que continua servindo quando o provedor falha.
  static const _missingTtl = Duration(hours: 6);
  static String _missingKey(String key) {
    final prefix = key.startsWith(episodePrefix) ? episodePrefix : _prefix;
    return '${prefix}missing:${key.substring(prefix.length)}';
  }

  /// Resposta local ainda válida e quando ela vence.
  Future<(http.Response, DateTime)?> _fresh(
    http.Request request,
    String key,
    Map<String, dynamic>? cached,
  ) async {
    final now = clock().millisecondsSinceEpoch;
    bool valid(Map<String, dynamic> row, Duration ttl) {
      final time = row['time'] as int;
      return now >= time && now - time < ttl.inMilliseconds;
    }

    (http.Response, DateTime) result(Map<String, dynamic> row, Duration ttl) =>
        (
          _cached(row),
          DateTime.fromMillisecondsSinceEpoch(row['time'] as int).add(ttl),
        );

    final ttl = _ttl(request);
    if (cached != null && valid(cached, ttl)) return result(cached, ttl);
    final missing = await _readCache(_missingKey(key));
    if (missing != null &&
        missing['outcome'] == CatalogOutcome.notFound.name &&
        valid(missing, _missingTtl)) {
      return result(missing, _missingTtl);
    }
    return null;
  }

  static CatalogOutcome _outcome(
    http.Response response, {
    required bool shared,
  }) {
    Object? json;
    if (response.statusCode == 200 || response.statusCode == 404) {
      try {
        json = jsonDecode(catalogJsonBody(response));
      } on FormatException {
        // Uma página de erro não prova que a obra não existe.
      }
    }
    return classifyCatalogResponse(response.statusCode, json, shared: shared);
  }

  static bool isNotFound(http.Response response, {required bool shared}) =>
      _outcome(response, shared: shared) == CatalogOutcome.notFound;

  http.Response _cached(Map<String, dynamic> value, {bool stale = false}) =>
      http.Response(
        value['body'] as String,
        value['status'] is int ? value['status'] as int : 200,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          if (stale) 'x-miau-stale': 'true',
          'x-miau-cache-time': '${value['time']}',
        },
      );

  Future<void> _store(
    String key,
    http.Response response,
    int generation, {
    CatalogOutcome outcome = CatalogOutcome.success,
  }) async {
    if (response.bodyBytes.length > 256 * 1024) return;
    final prefix = key.startsWith(episodePrefix) ? episodePrefix : _prefix;
    final payload = jsonEncode({
      'time': clock().millisecondsSinceEpoch,
      // O corpo de um 404 varia por provedor e não é usado: guarda só o fato.
      'body': response.statusCode == 404
          ? '{"error":"not_found"}'
          : catalogJsonBody(response),
      'outcome': outcome.name,
      if (response.statusCode != 200) 'status': response.statusCode,
    });
    final store = await CacheStore.ready();
    if (prefix == episodePrefix && generation != episodeGeneration) return;
    if (store != null) {
      try {
        await store.write(key, payload);
      } catch (_) {
        /* Cache failures are non-fatal. */
      }
      return;
    }
    // Sem SQLite, as preferências são carregadas inteiras: poucos registros.
    final limit = prefix == episodePrefix ? 5000 : 120;
    final keys = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
    if (!keys.contains(key) && keys.length >= limit) {
      final timestamps = {
        for (final k in keys) k: (_read(k)?['time'] as int?) ?? 0,
      };
      keys.sort((a, b) => timestamps[a]!.compareTo(timestamps[b]!));
      while (keys.length >= limit) {
        await prefs.remove(keys.removeAt(0));
      }
    }
    if (prefix == episodePrefix && generation != episodeGeneration) return;
    try {
      await prefs.setString(key, payload);
    } catch (_) {
      // O navegador pode recusar por falta de espaço; a resposta segue válida.
    }
  }

  int _budget(String host) {
    final provider = host.replaceFirst('miau-catalog:', '');
    final limit = switch (provider) {
      'www.omdbapi.com' => 800,
      'api.rawg.io' => 500,
      'api.themoviedb.org' => 800,
      _ => 500,
    };
    final configured = prefs.getInt('api_budget_limit:$provider');
    return configured == null ? limit : configured.clamp(0, limit).toInt();
  }

  /// Honor both Retry-After forms without shortening a server's cooldown.
  static int retryAt(DateTime now, Map<String, String> headers) {
    final minimum = now.add(const Duration(minutes: 1));
    final retry = headers['retry-after'];
    var until = minimum;
    if (retry != null) {
      final seconds = int.tryParse(retry);
      if (seconds != null && seconds >= 0) {
        final proposed = now.add(Duration(seconds: seconds));
        if (proposed.isAfter(until)) until = proposed;
      } else {
        try {
          final proposed = parseMiauHttpDate(retry);
          if (proposed.isAfter(until)) until = proposed;
        } on FormatException {
          // Malformed header: use the conservative minimum.
        }
      }
    }
    return until.millisecondsSinceEpoch;
  }

  // Conta só o tempo de rede, nunca a espera na fila.
  static Duration _networkTimeout(String host) => switch (host) {
    'api.jikan.moe' => const Duration(seconds: 4),
    'openlibrary.org' ||
    'www.googleapis.com' ||
    'itunes.apple.com' ||
    'brasilapi.com.br' ||
    'meta.kafka.com.br' ||
    'api.mangadex.org' ||
    'api.mangaupdates.com' => const Duration(seconds: 6),
    _ => const Duration(seconds: 15),
  };

  bool _storable(Uri url, http.Response response, {required bool shared}) {
    if (response.headers.containsKey('set-cookie')) return false;
    if (shared && response.headers['x-miau-public-catalog'] == '1') return true;
    final policy = (response.headers['cache-control'] ?? '')
        .toLowerCase()
        .split(',')
        .map((value) => value.trim());
    if (policy.contains('no-store')) return false;
    // O Google marca como `private` até a consulta anônima de volumes, que só
    // traz metadados públicos. Aqui não há conta, cookie nem autorização.
    final publicVolumes =
        url.host == 'www.googleapis.com' &&
        url.path.startsWith('/books/v1/volumes');
    return publicVolumes ||
        !policy.any(
          (value) => value == 'private' || value.startsWith('private='),
        );
  }

  static bool _shareable(http.Response response) =>
      response.headers['x-miau-stale'] != 'true' &&
      const {
        CatalogOutcome.success,
        CatalogOutcome.notFound,
      }.contains(_outcome(response, shared: false));

  bool _blocked(String host) {
    final now = clock();
    final day = now.toUtc().toIso8601String().split('T').first;
    final count = prefs.getString('api_budget_day_v1:$host') == day
        ? prefs.getInt('api_budget_v1:$host') ?? 0
        : 0;
    final cooldown = prefs.getInt('api_cooldown_v1:$host') ?? 0;
    return count >= _budget(host) || cooldown > now.millisecondsSinceEpoch;
  }

  Future<http.Response> _fetch(
    http.Request request,
    String key,
    Map<String, dynamic>? stale,
    int generation,
  ) async {
    final shared = request.method == 'GET'
        ? sharedCatalogRequest(request.url)
        : null;
    final host = request.url.host;
    // A shared quota must not block a user's own API key, or vice versa.
    final budgetHost = shared == null ? host : 'miau-catalog:$host';
    Future<http.Response> fallback(http.Response original) async {
      final uri = request.method == 'GET' && shared == null && _budget(host) > 0
          ? personalCatalogFallback(request.url, enabled: allowSharedFallback)
          : null;
      if (uri != null) {
        _checkCancelled();
        try {
          final result = await _fetch(
            http.Request('GET', uri),
            key,
            stale,
            generation,
          );
          if ((result.statusCode == 200 && !catalogQuotaExceeded(result)) ||
              isNotFound(result, shared: true)) {
            return result;
          }
        } catch (_) {
          _checkCancelled();
        }
      }
      return stale != null ? _cached(stale, stale: true) : original;
    }

    _checkCancelled();
    if (_paused(budgetHost)) {
      return stale != null
          ? _cached(stale, stale: true)
          : http.Response('', 503);
    }
    if (_blocked(budgetHost)) {
      return fallback(http.Response('', 429));
    }
    await _queues
        .putIfAbsent(host, () => RequestQueue(interval: intervalFor(host)))
        .acquire(background: background, cancelled: () => cancelled);
    _checkCancelled();
    // Another screen may have filled the cache while we waited in the queue.
    final recent = revalidateFreshCache
        ? null
        : await _fresh(request, key, await _readCache(key));
    _checkCancelled();
    if (recent != null) {
      ApiDiagnostics.cache(host);
      return recent.$1;
    }
    final callKey = key.startsWith(episodePrefix) ? '$key:$generation' : key;
    final joined = await _inFlight.join(callKey, this, usable: _shareable);
    _checkCancelled();
    if (joined != null) {
      ApiDiagnostics.cache(host);
      return joined;
    }
    if (_paused(budgetHost)) {
      return stale != null
          ? _cached(stale, stale: true)
          : http.Response('', 503);
    }
    final now = clock();
    final day = now.toUtc().toIso8601String().split('T').first;
    final countKey = 'api_budget_v1:$budgetHost';
    final dayKey = 'api_budget_day_v1:$budgetHost';
    final cooldownKey = 'api_cooldown_v1:$budgetHost';
    final count = prefs.getString(dayKey) == day
        ? prefs.getInt(countKey) ?? 0
        : 0;
    final cooldown = prefs.getInt(cooldownKey) ?? 0;
    if (count >= _budget(budgetHost) || cooldown > now.millisecondsSinceEpoch) {
      return fallback(http.Response('', 429));
    }
    final dayWrite = prefs.setString(dayKey, day);
    final countWrite = prefs.setInt(countKey, count + 1);
    await dayWrite;
    await countWrite;
    _checkCancelled();
    return _inFlight.run(callKey, this, () async {
      final timer = Stopwatch()..start();
      var failed = true;
      try {
        final response = shared == null
            ? await http.Response.fromStream(
                await inner.send(request).timeout(_networkTimeout(host)),
              ).timeout(_networkTimeout(host))
            : await sharedTransport(shared)
                  .timeout(const Duration(seconds: 40));
        failed = response.statusCode >= 400;
        if (response.statusCode >= 500) {
          _recordFailure(budgetHost);
        } else if (!failed && response.statusCode != 200) {
          _recordSuccess(budgetHost);
        }
        if (response.statusCode == 429 &&
            response.headers['x-miau-local-quota'] != '1' &&
            !isGuestCatalogQuota(response)) {
          final next = retryAt(clock(), response.headers);
          final previous = prefs.getInt(cooldownKey) ?? 0;
          if (next > previous) {
            await prefs.setInt(cooldownKey, next);
          }
        }
        if (response.statusCode == 429 && shared == null) {
          return await fallback(response);
        }
        final outcome = _outcome(response, shared: shared != null);
        if (outcome == CatalogOutcome.notFound) {
          failed = false;
          _recordSuccess(budgetHost);
          if (!key.startsWith(episodePrefix) ||
              generation == episodeGeneration) {
            await _store(
              _missingKey(key),
              response,
              generation,
              outcome: outcome,
            );
          }
          return response;
        }
        if (response.statusCode == 200) {
          final decoded = jsonDecode(catalogJsonBody(response));
          if (decoded is Map &&
              (decoded['Response'] == 'False' || decoded['errors'] != null)) {
            failed = true;
            if (outcome == CatalogOutcome.rateLimited) {
              final next = retryAt(clock(), response.headers);
              if (next > (prefs.getInt(cooldownKey) ?? 0)) {
                await prefs.setInt(cooldownKey, next);
              }
              return await fallback(response);
            }
            return response;
          }
          _recordSuccess(budgetHost);
          if (_storable(request.url, response, shared: shared != null) &&
              (!key.startsWith(episodePrefix) ||
                  generation == episodeGeneration)) {
            await _store(key, response, generation);
          }
        } else if (stale != null &&
            (response.statusCode == 429 || response.statusCode >= 500)) {
          return _cached(stale, stale: true);
        }
        return response;
      } catch (_) {
        _checkCancelled();
        failed = true;
        _recordFailure(budgetHost);
        if (stale != null) return _cached(stale, stale: true);
        rethrow;
      } finally {
        ApiDiagnostics.network(host, timer.elapsed, failed: failed);
      }
    });
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    _checkCancelled();
    // Authenticated or cookie-bound responses must never enter the shared catalog cache.
    final privateRequest =
        request.url.userInfo.isNotEmpty ||
        request.headers.keys.any(
          (name) => const {
            'authorization',
            'cookie',
            'proxy-authorization',
            'x-api-key',
          }.contains(name.toLowerCase()),
        ) ||
        request.url.queryParameters.keys.any(
          (name) => const {
            'access_token',
            'token',
            'session',
            'session_id',
            'refresh_token',
            'password',
            'client_secret',
            'id_token',
            'signature',
          }.contains(name.toLowerCase()),
        );
    if (privateRequest ||
        request is! http.Request ||
        (request.method != 'GET' &&
            !(request.method == 'POST' &&
                (request.url.host == 'graphql.anilist.co' ||
                    (request.url.host == 'api.mangaupdates.com' &&
                        request.url.path == '/v1/series/search'))))) {
      if (cacheOnly) throw http.ClientException('Consulta fora do cache');
      return inner.send(request);
    }
    final key = _key(request);
    final generation = episodeGeneration;
    final cached = await _readCache(key);
    _checkCancelled();
    http.Response response;
    final fresh = cacheOnly || !revalidateFreshCache
        ? await _fresh(request, key, cached)
        : null;
    _checkCancelled();
    if (fresh != null) {
      final (local, expiry) = fresh;
      response = local;
      if (cacheOnly &&
          (earliestCacheExpiry == null ||
              expiry.isBefore(earliestCacheExpiry!))) {
        earliestCacheExpiry = expiry;
      }
      ApiDiagnostics.cache(request.url.host);
    } else {
      if (cacheOnly) throw http.ClientException('Sem dados recentes no cache');
      // Share only within a client; closing another client's transport
      // must not cancel this client's request.
      final pendingKey = key.startsWith(episodePrefix)
          ? '$key:$generation'
          : key;
      final pending = _pending.putIfAbsent(
        pendingKey,
        () => _fetch(request, key, cached, generation),
      );
      try {
        response = await pending;
      } finally {
        if (identical(_pending[pendingKey], pending)) {
          _pending.remove(pendingKey);
        }
      }
    }
    _checkCancelled();
    if (response.headers['x-miau-stale'] == 'true') {
      usedStaleData = true;
      final stamp = int.tryParse(response.headers['x-miau-cache-time'] ?? '');
      if (stamp != null) {
        final date = DateTime.fromMillisecondsSinceEpoch(stamp);
        if (oldestStaleData == null || date.isBefore(oldestStaleData!)) {
          oldestStaleData = date;
        }
      }
      ApiDiagnostics.cache(request.url.host, stale: true);
    }
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      headers: response.headers,
      request: request,
    );
  }

  @override
  void close() {
    _closed = true;
    if (closeInner) inner.close();
  }
}

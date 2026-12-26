import 'dart:async' show TimeoutException;
import 'dart:convert';

import 'http_date.dart';
import 'api_diagnostics.dart';
import 'shared_catalog.dart';
import 'cache_rules.dart';
import 'cache_store.dart';
import 'request_queue.dart';

import 'package:http/http.dart' as http;
import 'package:miau_core/miau_core.dart';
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
    this.wait = Future<void>.delayed,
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
  final Future<void> Function(Duration) wait;
  final DateTime Function() clock;
  bool usedStaleData = false;
  final _pending = InFlight<http.Response>();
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

  /// Latest active cooldown/pause deadline (UTC) across [hosts], or null when
  /// none of [hosts] is currently cooling down. Read-only; never changes quotas.
  static DateTime? nextAvailableAt(
    SharedPreferences prefs,
    Iterable<String> hosts, {
    DateTime Function()? clock,
  }) {
    final now = (clock ?? DateTime.now)().toUtc();
    DateTime? latest;
    void consider(DateTime? candidate) {
      if (candidate == null) return;
      final utc = candidate.toUtc();
      if (!utc.isAfter(now)) return;
      if (latest == null || utc.isAfter(latest!)) latest = utc;
    }

    for (final host in hosts) {
      consider(_pausedUntil[host]);
      final cooldownMs = prefs.getInt('api_cooldown_v1:$host') ?? 0;
      if (cooldownMs > now.millisecondsSinceEpoch) {
        consider(DateTime.fromMillisecondsSinceEpoch(cooldownMs, isUtc: true));
      }
    }
    return latest;
  }

  static Duration intervalFor(String host) => switch (host) {
    'api.jikan.moe' => const Duration(milliseconds: 1000),
    // Tenrai public tier allows 4 req/s & 120 req/min; 500 ms caps at 2 req/s.
    'api.tenrai.org' => const Duration(milliseconds: 500),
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
    (http.Response, DateTime)? valid(Map<String, dynamic>? row) {
      if (row == null) return null;
      final time = row['time'] as int;
      final ttl = cacheTtl(
        // Registros antigos não têm a classificação e são todos válidos.
        ResponseOutcome.values.asNameMap()[row['outcome']] ??
            ResponseOutcome.success,
        success: _ttl(request),
      );
      if (ttl == null || !isFresh(storedAt: time, now: now, ttl: ttl)) {
        return null;
      }
      return (_cached(row), DateTime.fromMillisecondsSinceEpoch(time).add(ttl));
    }

    return valid(cached) ?? valid(await _readCache(_missingKey(key)));
  }

  static ResponseOutcome _outcome(
    http.Response response, {
    required bool shared,
  }) {
    Object? json;
    var invalidJson = false;
    if (const {200, 404, 410}.contains(response.statusCode)) {
      try {
        json = jsonDecode(catalogJsonBody(response));
      } on FormatException {
        invalidJson = true;
      }
    }
    return catalogOutcome(
      response.statusCode,
      json,
      invalidJson: invalidJson,
      shared: shared,
    );
  }

  static bool isNotFound(http.Response response, {required bool shared}) =>
      _outcome(response, shared: shared) == ResponseOutcome.notFound;

  http.Response _cached(
    Map<String, dynamic> value, {
    bool stale = false,
    String? staleReason,
  }) => http.Response(
    value['body'] as String,
    value['status'] is int ? value['status'] as int : 200,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      if (stale) 'x-miau-stale': 'true',
      if (stale && staleReason != null) 'x-miau-stale-reason': staleReason,
      'x-miau-cache-time': '${value['time']}',
    },
  );

  Future<void> _store(
    String key,
    http.Response response,
    int generation, {
    ResponseOutcome outcome = ResponseOutcome.success,
  }) async {
    if (response.bodyBytes.length > 256 * 1024) return;
    final prefix = key.startsWith(episodePrefix) ? episodePrefix : _prefix;
    final payload = jsonEncode({
      'time': clock().millisecondsSinceEpoch,
      // O corpo de um 404 varia por provedor e não é usado: guarda só o fato.
      'body': response.statusCode != 200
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
    'api.tenrai.org' ||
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
    // O Google pode marcar como `private` a consulta anônima de volumes, que só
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
      _outcome(response, shared: false).resetsFailures;

  /// O BAU calcula buscas novas em segundo plano e responde 503 com o tempo de
  /// espera até terminar. A fonte está no ar: é para pedir de novo, não pausar.
  static bool _stillComputing(String host, http.Response response) =>
      host == 'meta.kafka.com.br' &&
      response.statusCode == 503 &&
      response.headers.containsKey('retry-after') &&
      (response.body.contains('SearchPending') ||
          response.body.contains('SearchBusy'));

  static const _computingAttempts = 3;

  Future<http.Response> _sendUntilReady(http.Request request) async {
    final host = request.url.host;
    var next = request;
    for (var attempt = 1; ; attempt++) {
      final response = await http.Response.fromStream(
        await inner.send(next).timeout(_networkTimeout(host)),
      ).timeout(_networkTimeout(host));
      if (attempt == _computingAttempts || !_stillComputing(host, response)) {
        return response;
      }
      final seconds = int.tryParse(response.headers['retry-after']!) ?? 2;
      // Uma espera longa não segura a tela; a próxima busca tenta de novo.
      if (seconds > 5) return response;
      await wait(Duration(seconds: seconds < 1 ? 1 : seconds));
      _checkCancelled();
      // Um pedido só pode ser enviado uma vez.
      next = http.Request(request.method, request.url)
        ..followRedirects = request.followRedirects
        ..headers.addAll(request.headers);
    }
  }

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
    String? staleReasonForResponse(http.Response response) {
      if (response.headers['x-miau-local-quota'] == '1') {
        return 'local_quota';
      }
      if (response.statusCode == 429 && shared == null) {
        return 'rate_limited';
      }
      if (_outcome(response, shared: shared != null) ==
          ResponseOutcome.rateLimited) {
        return 'quota_limited';
      }
      if (response.statusCode >= 500 && response.statusCode <= 599) {
        return 'server_error';
      }
      return null;
    }

    // Preserve the existing 429 control flow, but mark a response that
    // originated from our budget/cooldown rather than a provider HTTP reply.
    http.Response localQuotaResponse() =>
        http.Response('', 429, headers: {'x-miau-local-quota': '1'});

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
      return stale != null
          ? _cached(
              stale,
              stale: true,
              staleReason: staleReasonForResponse(original),
            )
          : original;
    }

    _checkCancelled();
    if (_paused(budgetHost)) {
      return stale != null
          ? _cached(stale, stale: true)
          : http.Response('', 503, headers: {'x-miau-circuit-paused': '1'});
    }
    if (_blocked(budgetHost)) {
      return fallback(localQuotaResponse());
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
          : http.Response('', 503, headers: {'x-miau-circuit-paused': '1'});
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
      return fallback(localQuotaResponse());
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
            ? await _sendUntilReady(request)
            : await sharedTransport(shared)
                  .timeout(const Duration(seconds: 40));
        final outcome = _outcome(response, shared: shared != null);
        failed = !outcome.resetsFailures;
        if (response.statusCode == 200 && outcome.countsAsFailure) {
          throw const FormatException('Resposta inválida do catálogo');
        }
        if (outcome.countsAsFailure && !_stillComputing(host, response)) {
          _recordFailure(budgetHost);
        }
        if (outcome.resetsFailures) _recordSuccess(budgetHost);
        if (outcome == ResponseOutcome.rateLimited) {
          if (response.headers['x-miau-local-quota'] != '1' &&
              !isGuestCatalogQuota(response)) {
            final next = retryAt(clock(), response.headers);
            if (next > (prefs.getInt(cooldownKey) ?? 0)) {
              await prefs.setInt(cooldownKey, next);
            }
          }
          return await fallback(response);
        }
        final current =
            !key.startsWith(episodePrefix) || generation == episodeGeneration;
        if (outcome == ResponseOutcome.notFound) {
          if (current) {
            await _store(
              _missingKey(key),
              response,
              generation,
              outcome: outcome,
            );
          }
        } else if (response.statusCode == 200 &&
            outcome == ResponseOutcome.success) {
          if (current &&
              _storable(request.url, response, shared: shared != null)) {
            await _store(key, response, generation);
          }
        } else if (stale != null && outcome.canUseStale) {
          return _cached(
            stale,
            stale: true,
            staleReason: staleReasonForResponse(response),
          );
        }
        return response;
      } catch (error) {
        _checkCancelled();
        failed = true;
        _recordFailure(budgetHost);
        if (stale != null) {
          return _cached(
            stale,
            stale: true,
            staleReason: error is TimeoutException ? 'timeout' : null,
          );
        }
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
            'x-server-key',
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
      response = await _pending.run(
        pendingKey,
        () => _fetch(request, key, cached, generation),
      );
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

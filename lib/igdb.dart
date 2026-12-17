import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'integration_http.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'library.dart';
import 'shared_catalog.dart';

String formatGameSeconds(int? seconds) {
  if (seconds == null || seconds <= 0) return 'Não disponível';
  final minutes = (seconds / 60).ceil();
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return hours == 0
      ? '${rest}min'
      : rest == 0
      ? '${hours}h'
      : '${hours}h ${rest}min';
}

class GameEstimate {
  const GameEstimate({
    required this.gameId,
    this.main,
    this.extras,
    this.complete,
    this.count,
  });
  final int gameId;
  final int? main, extras, complete, count;
  factory GameEstimate.fromJson(Map<String, dynamic> json) => GameEstimate(
    gameId: json['game_id'] as int,
    main: json['hastily'] as int?,
    extras: json['normally'] as int?,
    complete: json['completely'] as int?,
    count: json['count'] as int?,
  );
  Map<String, dynamic> toJson() => {
    'game_id': gameId,
    'hastily': main,
    'normally': extras,
    'completely': complete,
    'count': count,
  };
}

String normalizeGameTitle(String title) => title
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9\u00c0-\u024f]+'), ' ')
    .trim();

int? matchIgdbGame(MediaEntry entry, List<dynamic> candidates) {
  final title = normalizeGameTitle(entry.title);
  final year = int.tryParse(entry.releaseYear);
  final matches = candidates.whereType<Map<String, dynamic>>().where((game) {
    if (normalizeGameTitle(game['name']?.toString() ?? '') != title) {
      return false;
    }
    final released = game['first_release_date'];
    if (year != null &&
        released is int &&
        DateTime.fromMillisecondsSinceEpoch(
              released * 1000,
              isUtc: true,
            ).year !=
            year) {
      return false;
    }
    return game['id'] is int;
  }).toList();
  return matches.length == 1 ? matches.single['id'] as int : null;
}

/// Converts only structured provider data; an invalid image ID is ignored.
MediaEntry? igdbMetadataEntry(Map<String, dynamic> row) {
  final id = row['id'];
  final title = row['name'];
  if (id is! int || id <= 0 || title is! String || title.trim().isEmpty) {
    return null;
  }
  final cover = row['cover'];
  final image = cover is Map ? cover['image_id'] : null;
  final poster = image is String && RegExp(r'^[a-zA-Z0-9_]+
  const IgdbQuotaExceeded();
}

class IgdbClient {
  IgdbClient(
    this.client,
    this.prefs, {
    this.storage = const FlutterSecureStorage(),
  });
  final http.Client client;
  final SharedPreferences prefs;
  final FlutterSecureStorage storage;
  static const clientIdKey = 'igdb_client_id';
  static const secretKey = 'igdb_client_secret';
  static const tokenKey = 'igdb_access_token';
  static const expiryKey = 'igdb_token_expiry';
  static Future<String>? _pendingToken;

  Future<bool> personalConfigured() async =>
      (await storage.read(key: clientIdKey) ?? '').isNotEmpty &&
      (await storage.read(key: secretKey) ?? '').isNotEmpty;

  Future<bool> configured() async =>
      sharedCatalogEnabled || (!kIsWeb && await personalConfigured());

  Future<List<dynamic>> _sharedQuery(
    String endpoint,
    Map<String, String> params,
  ) async {
    final response = await requestSharedCatalog({
      'provider': 'igdb',
      'path': '/v4/$endpoint',
      'params': params,
    });
    if (response.statusCode != 200) {
      throw StateError('IGDB temporariamente indisponível.');
    }
    return jsonDecode(response.body) as List<dynamic>;
  }

  Future<List<dynamic>> _estimateQuery(
    String endpoint,
    String body,
    Map<String, String> params,
  ) async {
    // IGDB does not support direct cross-origin browser calls. Never send
    // personal client secrets to the shared proxy.
    if (kIsWeb && sharedCatalogEnabled) return _sharedQuery(endpoint, params);
    if (!await personalConfigured() && sharedCatalogEnabled) {
      return _sharedQuery(endpoint, params);
    }
    try {
      return await query(endpoint, body);
    } on IgdbQuotaExceeded {
      if (!sharedCatalogEnabled) rethrow;
      return _sharedQuery(endpoint, params);
    }
  }

  static const _metadataFields =
      'id,name,first_release_date,cover.image_id,summary,platforms.name,genres.name,url';
  static final _metadataPending = <String, Future<List<MediaEntry>>>{};
  static final _metadataCache = <String, (DateTime, List<MediaEntry>)>{};

  /// Only invoked from explicit matching, not library startup or card builds.
  Future<List<MediaEntry>> metadata(String title, {int? id}) async {
    final term = title.trim().replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
    if ((id == null && (term.length < 2 || term.length > 120)) ||
        (id != null && id <= 0)) return [];
    final key = id != null ? 'id:$id' : 'title:${term.toLowerCase()}';
    final cached = _metadataCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 15)) {
      return cached.$2;
    }
    final pending = _metadataPending[key];
    if (pending != null) return pending;
    final work = _queue.then((_) async {
      if (!await configured()) return <MediaEntry>[];
      final escaped = term.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
      final rows = await _estimateQuery(
        'games',
        id == null
            ? 'search "$escaped"; fields $_metadataFields; limit 15;'
            : 'fields $_metadataFields; where id = $id; limit 1;',
        id == null ? {'title': term, 'metadata': '1'} : {'id': '$id'},
      );
      final result = rows.whereType<Map<String, dynamic>>()
          .map(igdbMetadataEntry)
          .whereType<MediaEntry>()
          .where((entry) => id == null || entry.id == 'igdb:$id')
          .toList();
      _metadataCache[key] = (DateTime.now(), result);
      if (_metadataCache.length > 32) {
        _metadataCache.remove(_metadataCache.keys.first);
      }
      return result;
    });
    _metadataPending[key] = work;
    _queue = work.then<void>((_) => Future<void>.delayed(
      const Duration(milliseconds: 550),
    ), onError: (Object _, StackTrace _) {});
    try {
      return await work;
    } finally {
      _metadataPending.remove(key);
    }
  }

  Future<String> _token({bool renew = false}) async {
    if (!renew) {
      final token = await storage.read(key: tokenKey);
      final expiry =
          int.tryParse(await storage.read(key: expiryKey) ?? '') ?? 0;
      if (token != null &&
          expiry > DateTime.now().millisecondsSinceEpoch + 60000) {
        return token;
      }
    }
    final existing = _pendingToken;
    if (existing != null) return existing;
    final pending = _authenticate();
    _pendingToken = pending;
    try {
      return await pending;
    } finally {
      if (identical(_pendingToken, pending)) _pendingToken = null;
    }
  }

  Future<String> _authenticate() async {
    final id = await storage.read(key: clientIdKey) ?? '';
    final secret = await storage.read(key: secretKey) ?? '';
    if (id.isEmpty || secret.isEmpty) {
      throw StateError('Configure a IGDB nos Ajustes.');
    }
    final response = await IntegrationHttp(client, const Duration(seconds: 15))
        .post(
          Uri.https('id.twitch.tv', '/oauth2/token'),
          body: {
            'client_id': id,
            'client_secret': secret,
            'grant_type': 'client_credentials',
          },
        );
    if (response.statusCode != 200) {
      throw StateError('Credenciais IGDB inválidas ou serviço indisponível.');
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final token = json['access_token'] as String;
    final expires = json['expires_in'] as int;
    await storage.write(key: tokenKey, value: token);
    await storage.write(
      key: expiryKey,
      value: '${DateTime.now().millisecondsSinceEpoch + expires * 1000}',
    );
    return token;
  }

  Future<List<dynamic>> query(
    String endpoint,
    String body, {
    bool retry = true,
  }) async {
    final cooldown = prefs.getInt('igdb_personal_cooldown_v1') ?? 0;
    if (DateTime.now().millisecondsSinceEpoch < cooldown) {
      throw const IgdbQuotaExceeded();
    }
    final id = await storage.read(key: clientIdKey) ?? '';
    final token = await _token();
    final response = await IntegrationHttp(client, const Duration(seconds: 15))
        .post(
          Uri.https('api.igdb.com', '/v4/$endpoint'),
          headers: {
            'Client-ID': id,
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
            'Content-Type': 'text/plain',
          },
          body: body,
        );
    if (response.statusCode == 429) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      await prefs.setInt(
        'igdb_personal_cooldown_v1',
        DateTime.now()
            .add(Duration(seconds: seconds < 60 ? 60 : seconds))
            .millisecondsSinceEpoch,
      );
      throw const IgdbQuotaExceeded();
    }
    if (response.statusCode == 401 && retry) {
      await _token(renew: true);
      return query(endpoint, body, retry: false);
    }
    if (response.statusCode != 200) {
      throw StateError('IGDB temporariamente indisponível.');
    }
    return jsonDecode(response.body) as List<dynamic>;
  }

  Future<void> testConnection() async {
    if (kIsWeb) throw StateError('Use o catálogo IGDB compartilhado na web.');
    await query('games', 'fields id; limit 1;');
  }

  static final _pending = <String, Future<GameEstimate?>>{};
  static Future<void> _queue = Future<void>.value();

  Future<GameEstimate?> estimate(
    MediaEntry entry, {
    bool cacheOnly = false,
  }) async {
    final key =
        'igdb_estimate_v1:${entry.id}:${entry.title}:${entry.releaseYear}';
    final raw = prefs.getString(key);
    GameEstimate? stale;
    if (raw != null) {
      try {
        final cache = jsonDecode(raw) as Map<String, dynamic>;
        final data = cache['data'];
        stale = data is Map<String, dynamic>
            ? GameEstimate.fromJson(data)
            : null;
        if (DateTime.now().millisecondsSinceEpoch - (cache['at'] as int) <
            Duration(days: stale == null ? 1 : 30).inMilliseconds) {
          return stale;
        }
      } catch (_) {
        /* Ignore corrupt cache. */
      }
    }
    if (cacheOnly || !await configured()) return stale;
    final existing = _pending[key];
    if (existing != null) return existing;
    final pending = _queue.then((_) async {
      try {
        final escaped = entry.title
            .replaceAll('\\', '\\\\')
            .replaceAll('"', '\\"')
            .replaceAll(RegExp(r'[\r\n]'), ' ');
        final games = await _estimateQuery(
          'games',
          'search "$escaped"; fields id,name,first_release_date; limit 50;',
          {'title': entry.title.trim().replaceAll(RegExp(r'[\r\n]'), ' ')},
        );
        final id = matchIgdbGame(entry, games);
        GameEstimate? result;
        if (id != null) {
          final times = await _estimateQuery(
            'game_time_to_beats',
            'fields game_id,hastily,normally,completely,count; where game_id = $id; limit 1;',
            {'id': '$id'},
          );
          if (times.isNotEmpty) {
            result = GameEstimate.fromJson(times.first as Map<String, dynamic>);
          }
        }
        await prefs.setString(
          key,
          jsonEncode({
            'at': DateTime.now().millisecondsSinceEpoch,
            'data': result?.toJson(),
          }),
        );
        return result;
      } catch (_) {
        return stale;
      }
    });
    _pending[key] = pending;
    _queue = pending.then(
      (_) => Future<void>.delayed(const Duration(milliseconds: 550)),
    );
    try {
      return await pending;
    } finally {
      _pending.remove(key);
    }
  }
}
).hasMatch(image)
      ? 'https://images.igdb.com/igdb/image/upload/t_cover_big/$image.jpg'
      : '';
  final released = row['first_release_date'];
  final year = released is int && released.abs() < 100000000000
      ? DateTime.fromMillisecondsSinceEpoch(released * 1000, isUtc: true).year.toString()
      : '';
  List<String> names(Object? raw) => raw is List
      ? raw.whereType<Map>().map((v) => v['name']).whereType<String>().toList()
      : [];
  return MediaEntry(
    id: 'igdb:$id',
    title: title,
    kind: MediaKind.game,
    poster: poster,
    synopsis: row['summary'] is String ? row['summary'] as String : '',
    releaseYear: year,
    source: 'IGDB',
    sourceUrl: row['url'] is String &&
        Uri.tryParse(row['url'] as String)?.host == 'www.igdb.com' &&
        Uri.tryParse(row['url'] as String)?.scheme == 'https'
        ? row['url'] as String : '',
    platforms: names(row['platforms']),
    genres: names(row['genres']),
  );
}

class IgdbQuotaExceeded implements Exception {
  const IgdbQuotaExceeded();
}

class IgdbClient {
  IgdbClient(
    this.client,
    this.prefs, {
    this.storage = const FlutterSecureStorage(),
  });
  final http.Client client;
  final SharedPreferences prefs;
  final FlutterSecureStorage storage;
  static const clientIdKey = 'igdb_client_id';
  static const secretKey = 'igdb_client_secret';
  static const tokenKey = 'igdb_access_token';
  static const expiryKey = 'igdb_token_expiry';
  static Future<String>? _pendingToken;

  Future<bool> personalConfigured() async =>
      (await storage.read(key: clientIdKey) ?? '').isNotEmpty &&
      (await storage.read(key: secretKey) ?? '').isNotEmpty;

  Future<bool> configured() async =>
      sharedCatalogEnabled || (!kIsWeb && await personalConfigured());

  Future<List<dynamic>> _sharedQuery(
    String endpoint,
    Map<String, String> params,
  ) async {
    final response = await requestSharedCatalog({
      'provider': 'igdb',
      'path': '/v4/$endpoint',
      'params': params,
    });
    if (response.statusCode != 200) {
      throw StateError('IGDB temporariamente indisponível.');
    }
    return jsonDecode(response.body) as List<dynamic>;
  }

  Future<List<dynamic>> _estimateQuery(
    String endpoint,
    String body,
    Map<String, String> params,
  ) async {
    // IGDB does not support direct cross-origin browser calls. Never send
    // personal client secrets to the shared proxy.
    if (kIsWeb && sharedCatalogEnabled) return _sharedQuery(endpoint, params);
    if (!await personalConfigured() && sharedCatalogEnabled) {
      return _sharedQuery(endpoint, params);
    }
    try {
      return await query(endpoint, body);
    } on IgdbQuotaExceeded {
      if (!sharedCatalogEnabled) rethrow;
      return _sharedQuery(endpoint, params);
    }
  }

  static const _metadataFields =
      'id,name,first_release_date,cover.image_id,summary,platforms.name,genres.name,url';
  static final _metadataPending = <String, Future<List<MediaEntry>>>{};
  static final _metadataCache = <String, (DateTime, List<MediaEntry>)>{};

  /// Only invoked from explicit matching, not library startup or card builds.
  Future<List<MediaEntry>> metadata(String title, {int? id}) async {
    final term = title.trim().replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ');
    if ((id == null && (term.length < 2 || term.length > 120)) ||
        (id != null && id <= 0)) return [];
    final key = id != null ? 'id:$id' : 'title:${term.toLowerCase()}';
    final cached = _metadataCache[key];
    if (cached != null &&
        DateTime.now().difference(cached.$1) < const Duration(minutes: 15)) {
      return cached.$2;
    }
    final pending = _metadataPending[key];
    if (pending != null) return pending;
    final work = _queue.then((_) async {
      if (!await configured()) return <MediaEntry>[];
      final escaped = term.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
      final rows = await _estimateQuery(
        'games',
        id == null
            ? 'search "$escaped"; fields $_metadataFields; limit 15;'
            : 'fields $_metadataFields; where id = $id; limit 1;',
        id == null ? {'title': term, 'metadata': '1'} : {'id': '$id'},
      );
      final result = rows.whereType<Map<String, dynamic>>()
          .map(igdbMetadataEntry)
          .whereType<MediaEntry>()
          .where((entry) => id == null || entry.id == 'igdb:$id')
          .toList();
      _metadataCache[key] = (DateTime.now(), result);
      if (_metadataCache.length > 32) {
        _metadataCache.remove(_metadataCache.keys.first);
      }
      return result;
    });
    _metadataPending[key] = work;
    _queue = work.then<void>((_) => Future<void>.delayed(
      const Duration(milliseconds: 550),
    ), onError: (Object _, StackTrace _) {});
    try {
      return await work;
    } finally {
      _metadataPending.remove(key);
    }
  }

  Future<String> _token({bool renew = false}) async {
    if (!renew) {
      final token = await storage.read(key: tokenKey);
      final expiry =
          int.tryParse(await storage.read(key: expiryKey) ?? '') ?? 0;
      if (token != null &&
          expiry > DateTime.now().millisecondsSinceEpoch + 60000) {
        return token;
      }
    }
    final existing = _pendingToken;
    if (existing != null) return existing;
    final pending = _authenticate();
    _pendingToken = pending;
    try {
      return await pending;
    } finally {
      if (identical(_pendingToken, pending)) _pendingToken = null;
    }
  }

  Future<String> _authenticate() async {
    final id = await storage.read(key: clientIdKey) ?? '';
    final secret = await storage.read(key: secretKey) ?? '';
    if (id.isEmpty || secret.isEmpty) {
      throw StateError('Configure a IGDB nos Ajustes.');
    }
    final response = await IntegrationHttp(client, const Duration(seconds: 15))
        .post(
          Uri.https('id.twitch.tv', '/oauth2/token'),
          body: {
            'client_id': id,
            'client_secret': secret,
            'grant_type': 'client_credentials',
          },
        );
    if (response.statusCode != 200) {
      throw StateError('Credenciais IGDB inválidas ou serviço indisponível.');
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final token = json['access_token'] as String;
    final expires = json['expires_in'] as int;
    await storage.write(key: tokenKey, value: token);
    await storage.write(
      key: expiryKey,
      value: '${DateTime.now().millisecondsSinceEpoch + expires * 1000}',
    );
    return token;
  }

  Future<List<dynamic>> query(
    String endpoint,
    String body, {
    bool retry = true,
  }) async {
    final cooldown = prefs.getInt('igdb_personal_cooldown_v1') ?? 0;
    if (DateTime.now().millisecondsSinceEpoch < cooldown) {
      throw const IgdbQuotaExceeded();
    }
    final id = await storage.read(key: clientIdKey) ?? '';
    final token = await _token();
    final response = await IntegrationHttp(client, const Duration(seconds: 15))
        .post(
          Uri.https('api.igdb.com', '/v4/$endpoint'),
          headers: {
            'Client-ID': id,
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
            'Content-Type': 'text/plain',
          },
          body: body,
        );
    if (response.statusCode == 429) {
      final seconds = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
      await prefs.setInt(
        'igdb_personal_cooldown_v1',
        DateTime.now()
            .add(Duration(seconds: seconds < 60 ? 60 : seconds))
            .millisecondsSinceEpoch,
      );
      throw const IgdbQuotaExceeded();
    }
    if (response.statusCode == 401 && retry) {
      await _token(renew: true);
      return query(endpoint, body, retry: false);
    }
    if (response.statusCode != 200) {
      throw StateError('IGDB temporariamente indisponível.');
    }
    return jsonDecode(response.body) as List<dynamic>;
  }

  Future<void> testConnection() async {
    if (kIsWeb) throw StateError('Use o catálogo IGDB compartilhado na web.');
    await query('games', 'fields id; limit 1;');
  }

  static final _pending = <String, Future<GameEstimate?>>{};
  static Future<void> _queue = Future<void>.value();

  Future<GameEstimate?> estimate(
    MediaEntry entry, {
    bool cacheOnly = false,
  }) async {
    final key =
        'igdb_estimate_v1:${entry.id}:${entry.title}:${entry.releaseYear}';
    final raw = prefs.getString(key);
    GameEstimate? stale;
    if (raw != null) {
      try {
        final cache = jsonDecode(raw) as Map<String, dynamic>;
        final data = cache['data'];
        stale = data is Map<String, dynamic>
            ? GameEstimate.fromJson(data)
            : null;
        if (DateTime.now().millisecondsSinceEpoch - (cache['at'] as int) <
            Duration(days: stale == null ? 1 : 30).inMilliseconds) {
          return stale;
        }
      } catch (_) {
        /* Ignore corrupt cache. */
      }
    }
    if (cacheOnly || !await configured()) return stale;
    final existing = _pending[key];
    if (existing != null) return existing;
    final pending = _queue.then((_) async {
      try {
        final escaped = entry.title
            .replaceAll('\\', '\\\\')
            .replaceAll('"', '\\"')
            .replaceAll(RegExp(r'[\r\n]'), ' ');
        final games = await _estimateQuery(
          'games',
          'search "$escaped"; fields id,name,first_release_date; limit 50;',
          {'title': entry.title.trim().replaceAll(RegExp(r'[\r\n]'), ' ')},
        );
        final id = matchIgdbGame(entry, games);
        GameEstimate? result;
        if (id != null) {
          final times = await _estimateQuery(
            'game_time_to_beats',
            'fields game_id,hastily,normally,completely,count; where game_id = $id; limit 1;',
            {'id': '$id'},
          );
          if (times.isNotEmpty) {
            result = GameEstimate.fromJson(times.first as Map<String, dynamic>);
          }
        }
        await prefs.setString(
          key,
          jsonEncode({
            'at': DateTime.now().millisecondsSinceEpoch,
            'data': result?.toJson(),
          }),
        );
        return result;
      } catch (_) {
        return stale;
      }
    });
    _pending[key] = pending;
    _queue = pending.then(
      (_) => Future<void>.delayed(const Duration(milliseconds: 550)),
    );
    try {
      return await pending;
    } finally {
      _pending.remove(key);
    }
  }
}

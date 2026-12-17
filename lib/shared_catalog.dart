import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';

const sharedCatalogEnabled = bool.fromEnvironment(
  'MIAU_SHARED_CATALOG_ENABLED',
  defaultValue: kReleaseMode,
);
const _marker = 'miau-shared-catalog-v1';

String catalogAccessKey(
  String personal, {
  bool enabled = sharedCatalogEnabled,
}) => personal.trim().isEmpty && enabled ? _marker : personal.trim();

/// Only replace our own sentinel, never forward a personal API key.
Map<String, Object>? sharedCatalogRequest(Uri uri) {
  if (uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment) {
    return null;
  }
  final (provider, key) = switch (uri.host) {
    'api.themoviedb.org' => ('tmdb', 'api_key'),
    'www.omdbapi.com' => ('omdb', 'apikey'),
    'api.rawg.io' => ('rawg', 'key'),
    _ => ('', ''),
  };
  if (provider.isEmpty ||
      uri.queryParametersAll[key]?.length != 1 ||
      uri.queryParameters[key] != _marker ||
      uri.queryParametersAll.values.any((values) => values.length != 1)) {
    return null;
  }
  return {
    'provider': provider,
    'path': uri.path,
    'params': Map<String, String>.of(uri.queryParameters)..remove(key),
  };
}

/// Build a fresh public request for quota fallback. Never carry the user's
/// key or headers across to the server.
Uri? personalCatalogFallback(Uri uri, {bool enabled = sharedCatalogEnabled}) {
  if (!enabled ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      uri.queryParametersAll.values.any((v) => v.length != 1)) {
    return null;
  }
  final key = switch (uri.host) {
    'api.themoviedb.org' => 'api_key',
    'www.omdbapi.com' => 'apikey',
    'api.rawg.io' => 'key',
    _ => null,
  };
  if (key == null) return null;
  final personal = uri.queryParameters[key];
  if (personal == null || personal.trim().isEmpty || personal == _marker) {
    return null;
  }
  return uri.replace(queryParameters: {...uri.queryParameters, key: _marker});
}

/// OMDb may report exhaustion in a successful HTTP response.
bool catalogQuotaExceeded(http.Response response) {
  if (response.statusCode == 429) return true;
  if (response.statusCode != 200) return false;
  try {
    final data = jsonDecode(response.body);
    if (data is! Map || data['Response'] != 'False') return false;
    final error = data['Error']?.toString().toLowerCase() ?? '';
    return error.contains('request limit') ||
        error.contains('rate limit') ||
        error.contains('daily limit') ||
        error.contains('quota exceeded');
  } catch (_) {
    return false;
  }
}

/// Public catalog failures are not missing personal credentials.
String? sharedCatalogError(http.Response response) {
  if (response.statusCode == 200) return null;
  String? code;
  try {
    final data = jsonDecode(response.body);
    if (data is Map) code = data['error']?.toString();
  } catch (_) {
    // Gateway errors may not contain JSON.
  }
  if (response.statusCode == 429) {
    return 'Limite do Catálogo Miau atingido. Tente novamente mais tarde.';
  }
  if (code == 'sign_in_required') {
    return 'Catálogo Miau para visitantes indisponível. Entre na Conta Miau '
        'ou tente novamente mais tarde.';
  }
  if (code == 'invalid_session') {
    return 'Sessão da Conta Miau inválida. Entre novamente.';
  }
  if (response.statusCode >= 500 ||
      response.statusCode == 401 ||
      response.statusCode == 403) {
    return 'Catálogo Miau temporariamente indisponível. '
        'Tente novamente mais tarde.';
  }
  return null;
}

/// Local installation budget; the server enforces independent durable caps.
int sharedDailyLimit({required bool signedIn}) => signedIn ? 150 : 50;

/// Only the guest-specific limit is a reason to invite account creation.
/// Provider outages, authorization errors and the account's own quota are not.
bool isGuestCatalogQuota(http.Response response) {
  if (response.statusCode != 429) return false;
  try {
    final row = jsonDecode(response.body);
    return row is Map &&
        const {
          'guest_burst_quota',
          'guest_daily_quota',
          'guest_provider_quota',
          'guest_local_catalog_quota',
        }.contains(row['error']);
  } catch (_) {
    return false;
  }
}

final _guestQuotaEvents = StreamController<void>.broadcast();
Stream<void> get guestCatalogQuotaEvents => _guestQuotaEvents.stream;
final _guestBackoff = <String, (DateTime, http.Response)>{};

void _notifyGuestQuota() => _guestQuotaEvents.add(null);

Future<void> _budgetQueue = Future<void>.value();

Future<bool> reserveSharedLocal(
  SharedPreferences prefs, {
  required bool signedIn,
  DateTime? now,
}) {
  final result = _budgetQueue.then((_) async {
    final day = (now ?? DateTime.now())
        .toUtc()
        .toIso8601String()
        .split('T')
        .first;
    final key = 'miau_catalog_budget_v1:${signedIn ? 'account' : 'guest'}';
    final count = prefs.getString('$key:day') == day
        ? prefs.getInt(key) ?? 0
        : 0;
    if (count >= sharedDailyLimit(signedIn: signedIn)) return false;
    await prefs.setString('$key:day', day);
    return prefs.setInt(key, count + 1);
  });
  _budgetQueue = result.then<void>(
    (_) {},
    onError: (Object _, StackTrace _) {},
  );
  return result;
}

Future<http.Response> requestSharedCatalog(Map<String, Object> request) async {
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    // Public metadata must still work when an old installation cannot read
    // its optional account storage. Never send an unverified bearer token.
    try {
      await cloud.readSession();
    } catch (_) {
      // A guest request only accesses the public, quota-limited catalog.
    }
    final signedIn = cloud.userId != null;
    final prefs = await SharedPreferences.getInstance();
    if (!signedIn) {
      final now = DateTime.now();
      _guestBackoff.removeWhere((_, value) => !now.isBefore(value.$1));
      final blocked =
          _guestBackoff['all'] ?? _guestBackoff[request['provider']];
      if (blocked != null) {
        _notifyGuestQuota();
        return blocked.$2;
      }
    }
    if (!await reserveSharedLocal(prefs, signedIn: signedIn)) {
      final now = DateTime.now().toUtc();
      final tomorrow = DateTime.utc(now.year, now.month, now.day + 1);
      if (!signedIn) _notifyGuestQuota();
      return http.Response(
        signedIn
            ? '{"error":"local_catalog_quota"}'
            : '{"error":"guest_local_catalog_quota"}',
        429,
        headers: {
          'retry-after': '${tomorrow.difference(now).inSeconds}',
          'x-miau-local-quota': '1',
        },
      );
    }
    final headers = cloud.userId == null
        ? <String, String>{}
        : await cloud.headers();
    // Authenticated POST is intentionally excluded from the existing public
    // API cache. The server caches only metadata, never account headers.
    final response = await client
        .post(
          Uri.parse('$cloudUrl/functions/v1/miau-catalog'),
          headers: {
            if (headers['Authorization'] case final String token)
              'Authorization': token,
            'apikey': cloudKey,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(request),
        )
        .timeout(const Duration(seconds: 35));
    if (!signedIn && isGuestCatalogQuota(response)) {
      final code = (jsonDecode(response.body) as Map)['error'];
      final key = code == 'guest_provider_quota'
          ? request['provider']?.toString() ?? 'all'
          : 'all';
      // Brief guest-only backoff. Never persist a guest throttle that can
      // block an account immediately after signup; allow cached server hits later.
      _guestBackoff[key] = (
        DateTime.now().add(const Duration(minutes: 1)),
        response,
      );
      _notifyGuestQuota();
    }
    return response;
  } finally {
    client.close();
  }
}

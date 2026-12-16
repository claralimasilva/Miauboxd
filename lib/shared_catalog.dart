import 'dart:convert';

import 'package:http/http.dart' as http;

import 'cloud_backup.dart';

const sharedCatalogEnabled = bool.fromEnvironment(
  'MIAU_SHARED_CATALOG_ENABLED',
);
const _marker = 'miau-shared-catalog-v1';

String catalogAccessKey(
  String personal, {
  bool enabled = sharedCatalogEnabled,
}) => personal.isEmpty && enabled ? _marker : personal;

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

Future<http.Response> requestSharedCatalog(Map<String, Object> request) async {
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    final headers = cloud.userId == null
        ? <String, String>{}
        : await cloud.headers();
    // Authenticated POST is intentionally excluded from the existing public
    // API cache. The server caches only metadata, never account headers.
    return await client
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
  } finally {
    client.close();
  }
}

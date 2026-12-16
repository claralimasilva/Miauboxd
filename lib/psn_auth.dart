import 'dart:convert';
import 'integration_http.dart';
import 'app_failure.dart';

import 'package:http/http.dart' as http;

class PsnAuthorization {
  const PsnAuthorization(this.accessToken, this.refreshToken, this.expiresAt);
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  bool get expired =>
      !expiresAt.isAfter(DateTime.now().add(const Duration(minutes: 2)));

  Map<String, dynamic> toJson() => {
    'access': accessToken,
    'refresh': refreshToken,
    'expires': expiresAt.toUtc().toIso8601String(),
  };

  factory PsnAuthorization.fromJson(Map<String, dynamic> json) =>
      PsnAuthorization(
        json['access'] as String,
        json['refresh'] as String,
        DateTime.parse(json['expires'] as String),
      );
}

// Public client protocol documented by achievements-app/psn-api (MIT).
// Only the user's own authorization is used. No password is collected.
class PsnAuth {
  PsnAuth(this.client);
  final http.Client client;
  static const host = 'ca.account.sony.com';
  static const base = '/api/authz/v3/oauth';
  static const redirect = 'com.scee.psxandroid.scecompcall://redirect';
  static const clientId = '09515159-7237-4370-9b40-3806e67c0891';
  static const scope = 'psn:mobile.v2.core psn:clientapp';

  Future<PsnAuthorization> exchangeNpsso(String npsso) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{64}$').hasMatch(npsso)) {
      throw const FormatException('NPSSO inválido.');
    }
    final request = http.Request(
      'GET',
      Uri.https(host, '$base/authorize', {
        'access_type': 'offline',
        'client_id': clientId,
        'redirect_uri': redirect,
        'response_type': 'code',
        'scope': scope,
      }),
    )..followRedirects = false;
    request.headers['Cookie'] = 'npsso=$npsso';
    final response = await IntegrationHttp(
      client,
      const Duration(seconds: 15),
    ).send(request);
    await response.stream.drain<void>();
    final location = Uri.tryParse(response.headers['location'] ?? '');
    final code = location?.queryParameters['code'];
    if (location?.scheme != 'com.scee.psxandroid.scecompcall' ||
        location?.host != 'redirect' ||
        code == null ||
        code.isEmpty) {
      throw StateError('Não foi possível autorizar a conta PSN.');
    }
    return _exchange({
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': redirect,
    });
  }

  Future<PsnAuthorization> refresh(String token) => _exchange({
    'grant_type': 'refresh_token',
    'refresh_token': token,
    'scope': scope,
  }, fallbackRefresh: token);

  Future<PsnAuthorization> _exchange(
    Map<String, String> fields, {
    String fallbackRefresh = '',
  }) async {
    final request = http.Request('POST', Uri.https(host, '$base/token'))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
      ..headers['Authorization'] =
          'Basic MDk1MTUxNTktNzIzNy00MzcwLTliNDAtMzgwNmU2N2MwODkxOnVjUGprYTV0bnRCMktxc1A='
      ..bodyFields = {...fields, 'token_format': 'jwt'};
    final streamed = await IntegrationHttp(
      client,
      const Duration(seconds: 15),
    ).send(request);
    final response = await IntegrationHttp(
      client,
      const Duration(seconds: 15),
    ).read(streamed);
    if (response.statusCode != 200) {
      throw AppFailure(
        AppFailure.fromStatus(response.statusCode, account: true),
      );
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final access = data['access_token'];
    final expires = data['expires_in'];
    final refresh = data['refresh_token'];
    if (access is! String ||
        access.isEmpty ||
        expires is! num ||
        expires <= 0) {
      throw StateError('Resposta de autorização PSN inválida.');
    }
    return PsnAuthorization(
      access,
      refresh is String && refresh.isNotEmpty ? refresh : fallbackRefresh,
      DateTime.now().add(Duration(seconds: expires.toInt())),
    );
  }
}

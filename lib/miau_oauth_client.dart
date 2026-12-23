import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// An OAuth authorization attempt is single-use and belongs to one client.
/// The platform callback adapter must retain it only for the pending flow.
class MiauOAuthAttempt {
  MiauOAuthAttempt._(
    this.authorizationUri,
    this.redirectUri,
    this._state,
    this._verifier,
    this._startedAt,
    this._owner,
  );

  final Uri authorizationUri;
  final Uri redirectUri;
  final String _state;
  final String _verifier;
  final DateTime _startedAt;
  final MiauOAuthClient _owner;
  bool _consumed = false;
}

class MiauOAuthFailure implements Exception {
  const MiauOAuthFailure(this.message, {this.transient = false});
  final String message;
  final bool transient;

  @override
  String toString() => message;
}

/// Transport for the Supabase OAuth Server public-client protocol.
/// No client secret, no implicit flow and no use of unverified JWT claims.
class MiauOAuthClient {
  MiauOAuthClient(
    this._http, {
    required this.clientId,
    required this.redirectUri,
    required this.projectUrl,
    required this.publishableKey,
    DateTime Function()? now,
    Future<void> Function(Duration)? retryDelay,
  }) : _now = now ?? DateTime.now,
       _retryDelay = retryDelay ?? Future<void>.delayed {
    if (clientId.trim().isEmpty ||
        projectUrl.scheme != 'https' ||
        projectUrl.host.isEmpty ||
        projectUrl.hasQuery ||
        projectUrl.hasFragment ||
        projectUrl.userInfo.isNotEmpty ||
        (projectUrl.path.isNotEmpty && projectUrl.path != '/') ||
        !redirectUri.isAbsolute ||
        redirectUri.scheme == 'http' ||
        redirectUri.scheme == 'javascript' ||
        redirectUri.scheme == 'data' ||
        redirectUri.scheme == 'file' ||
        redirectUri.userInfo.isNotEmpty ||
        redirectUri.hasQuery ||
        redirectUri.hasFragment) {
      throw const MiauOAuthFailure('Configuração de acesso inválida.');
    }
  }

  final http.Client _http;
  final String clientId;
  final Uri redirectUri;
  final Uri projectUrl;
  final String publishableKey;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _retryDelay;

  Uri _endpoint(String path) =>
      projectUrl.replace(path: '/auth/v1/oauth/$path');

  static String _random() {
    final rng = Random.secure();
    return base64Url
        .encode(List<int>.generate(32, (_) => rng.nextInt(256)))
        .replaceAll('=', '');
  }

  MiauOAuthAttempt begin() => _attempt(_random(), _random(), _now());

  MiauOAuthAttempt _attempt(String verifier, String state, DateTime startedAt) {
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(verifier)).bytes)
        .replaceAll('=', '');
    final uri = _endpoint('authorize').replace(
      queryParameters: {
        'response_type': 'code',
        'client_id': clientId,
        'redirect_uri': redirectUri.toString(),
        'state': state,
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'scope': 'email',
      },
    );
    return MiauOAuthAttempt._(
      uri,
      redirectUri,
      state,
      verifier,
      startedAt,
      this,
    );
  }

  /// Sensitive transaction data. Store only in secure storage, never in logs.
  Map<String, dynamic> pendingRecord(MiauOAuthAttempt attempt) {
    if (!identical(attempt._owner, this) || attempt._consumed) {
      throw const MiauOAuthFailure('Solicitação inválida.');
    }
    return {
      'client_id': clientId,
      'redirect_uri': redirectUri.toString(),
      'state': attempt._state,
      'verifier': attempt._verifier,
      'started_at': attempt._startedAt.millisecondsSinceEpoch,
    };
  }

  MiauOAuthAttempt restorePending(Object? value) {
    if (value is! Map ||
        value['client_id'] != clientId ||
        value['redirect_uri'] != redirectUri.toString() ||
        value['state'] is! String ||
        value['verifier'] is! String ||
        value['started_at'] is! int) {
      throw const MiauOAuthFailure('Solicitação inválida.');
    }
    final state = value['state'] as String;
    final verifier = value['verifier'] as String;
    final valid = RegExp(r'^[A-Za-z0-9_-]{43}$');
    if (!valid.hasMatch(state) || !valid.hasMatch(verifier)) {
      throw const MiauOAuthFailure('Solicitação inválida.');
    }
    final started = DateTime.fromMillisecondsSinceEpoch(
      value['started_at'] as int,
    );
    final elapsed = _now().difference(started);
    if (elapsed.isNegative || elapsed > const Duration(minutes: 10)) {
      throw const MiauOAuthFailure('Solicitação expirada.');
    }
    return _attempt(verifier, state, started);
  }

  Future<Map<String, dynamic>> complete(
    MiauOAuthAttempt attempt,
    Uri callback,
  ) async {
    if (!identical(attempt._owner, this) || attempt._consumed) {
      throw const MiauOAuthFailure(
        'Solicitação de acesso já utilizada ou inválida.',
      );
    }
    attempt._consumed = true;
    final elapsed = _now().difference(attempt._startedAt);
    final params = callback.queryParametersAll;
    if (elapsed.isNegative ||
        elapsed > const Duration(minutes: 10) ||
        callback.hasFragment ||
        callback
                .replace(query: '')
                .toString()
                .replaceFirst(RegExp(r'\?$'), '') !=
            redirectUri.toString() ||
        params['state']?.length != 1 ||
        params['state']!.single != attempt._state) {
      throw const MiauOAuthFailure('Retorno de acesso inválido ou expirado.');
    }
    if (params.containsKey('error')) {
      throw const MiauOAuthFailure('A autorização não foi concluída.');
    }
    if (params['code']?.length != 1 || params['code']!.single.isEmpty) {
      throw const MiauOAuthFailure('Código de acesso ausente.');
    }
    return _exchange({
      'grant_type': 'authorization_code',
      'client_id': clientId,
      'redirect_uri': redirectUri.toString(),
      'code': params['code']!.single,
      'code_verifier': attempt._verifier,
    });
  }

  Future<Map<String, dynamic>> refresh(
    String refreshToken, {
    required String expectedUser,
  }) async {
    if (refreshToken.isEmpty || expectedUser.isEmpty) {
      throw const MiauOAuthFailure('Sessão inválida. Entre novamente.');
    }
    final data = await _exchange({
      'grant_type': 'refresh_token',
      'client_id': clientId,
      'refresh_token': refreshToken,
    }, previousRefresh: refreshToken);
    if ((data['user'] as Map)['id'] != expectedUser) {
      throw const MiauOAuthFailure('A conta mudou. Entre novamente.');
    }
    return data;
  }

  static const _userinfoRetryDelays = [
    Duration(milliseconds: 300),
    Duration(milliseconds: 800),
  ];

  Future<Map<String, dynamic>> _request(
    http.Request Function() buildRequest, {
    int transientRetries = 0,
  }) async {
    for (var attempt = 0; ; attempt++) {
      final request = buildRequest();
      request.followRedirects = false;
      request.headers['apikey'] = publishableKey;
      try {
        final response = await _http
            .send(request)
            .then(http.Response.fromStream)
            .timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          final isTransient =
              response.statusCode == 429 || response.statusCode >= 500;
          if (isTransient && attempt < transientRetries) {
            final delay =
                _userinfoRetryDelays[attempt.clamp(
                  0,
                  _userinfoRetryDelays.length - 1,
                )];
            await _retryDelay(delay);
            continue;
          }
          throw MiauOAuthFailure(
            'Não foi possível concluir a autenticação.',
            transient: isTransient,
          );
        }
        final data = jsonDecode(response.body);
        if (data is! Map<String, dynamic>) {
          throw const MiauOAuthFailure('Resposta de autenticação inválida.');
        }
        return data;
      } on MiauOAuthFailure {
        rethrow;
      } catch (_) {
        if (attempt < transientRetries) {
          final delay =
              _userinfoRetryDelays[attempt.clamp(
                0,
                _userinfoRetryDelays.length - 1,
              )];
          await _retryDelay(delay);
          continue;
        }
        throw const MiauOAuthFailure(
          'Não foi possível verificar o acesso.',
          transient: true,
        );
      }
    }
  }

  Future<Map<String, dynamic>> _exchange(
    Map<String, String> form, {
    String? previousRefresh,
  }) async {
    final tokens = await _request(
      () => http.Request('POST', _endpoint('token'))..bodyFields = form,
    );
    final access = tokens['access_token'];
    final refresh = tokens['refresh_token'] ?? previousRefresh;
    final expiry = tokens['expires_in'];
    if (access is! String ||
        access.isEmpty ||
        refresh is! String ||
        refresh.isEmpty ||
        expiry is! num ||
        !expiry.isFinite ||
        expiry <= 0 ||
        tokens['token_type']?.toString().toLowerCase() != 'bearer') {
      throw const MiauOAuthFailure('Sessão retornada inválida.');
    }
    // UserInfo validates the token at the issuing server over HTTPS.
    // Retry transient blips so a freshly rotated refresh token is not lost.
    final user = await _request(
      () =>
          http.Request('GET', _endpoint('userinfo'))
            ..headers['Authorization'] = 'Bearer $access',
      transientRetries: _userinfoRetryDelays.length,
    );
    final id = user['sub'];
    final email = user['email'];
    if (id is! String ||
        id.isEmpty ||
        email is! String ||
        email.isEmpty ||
        user['email_verified'] != true) {
      throw const MiauOAuthFailure('Não foi possível confirmar a identidade.');
    }
    return {
      'access_token': access,
      'refresh_token': refresh,
      'expires_in': expiry,
      'oauth_client_id': clientId,
      'user': {'id': id, 'email': email},
    };
  }
}

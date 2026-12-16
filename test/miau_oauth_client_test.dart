import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/miau_oauth_client.dart';

void main() {
  final callback = Uri.parse('https://conta.example.com/callback');
  final project = Uri.parse('https://project.example.com');

  MiauOAuthClient make(http.Client client, {DateTime Function()? now}) =>
      MiauOAuthClient(
        client,
        clientId: 'public-client',
        redirectUri: callback,
        projectUrl: project,
        publishableKey: 'public-key',
        now: now,
      );

  Uri returned(MiauOAuthAttempt attempt, {String? state}) => callback.replace(
    queryParameters: {
      'code': 'one-time-code',
      'state': state ?? attempt.authorizationUri.queryParameters['state']!,
    },
  );

  http.Response tokens({String? refresh = 'refresh'}) => http.Response(
    jsonEncode({
      'access_token': 'access',
      if (refresh != null) 'refresh_token': refresh,
      'expires_in': 3600,
      'token_type': 'bearer',
    }),
    200,
  );

  http.Response identity({bool verified = true, String id = 'user-1'}) =>
      http.Response(
        jsonEncode({
          'sub': id,
          'email': 'test@example.com',
          'email_verified': verified,
        }),
        200,
      );

  test(
    'PKCE exchange validates identity and does not reuse authorization',
    () async {
      late MiauOAuthAttempt attempt;
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        if (request.url.path.endsWith('/token')) {
          expect(request.method, 'POST');
          expect(request.bodyFields['grant_type'], 'authorization_code');
          expect(request.bodyFields['client_id'], 'public-client');
          expect(request.bodyFields['code'], 'one-time-code');
          expect(request.bodyFields['redirect_uri'], callback.toString());
          expect(request.bodyFields.containsKey('client_secret'), isFalse);
          final verifier = request.bodyFields['code_verifier']!;
          expect(verifier.length, 43);
          expect(
            base64Url
                .encode(sha256.convert(ascii.encode(verifier)).bytes)
                .replaceAll('=', ''),
            attempt.authorizationUri.queryParameters['code_challenge'],
          );
          return tokens();
        }
        expect(request.url.path, '/auth/v1/oauth/userinfo');
        expect(request.headers['authorization'], 'Bearer access');
        return identity();
      });
      addTearDown(client.close);
      final oauth = make(client);
      attempt = oauth.begin();
      expect(attempt.authorizationUri.path, '/auth/v1/oauth/authorize');
      expect(
        attempt.authorizationUri.queryParameters['code_challenge_method'],
        'S256',
      );
      expect(
        attempt.authorizationUri.queryParameters.containsKey('code_verifier'),
        isFalse,
      );
      final session = await oauth.complete(attempt, returned(attempt));
      expect(session['oauth_client_id'], 'public-client');
      expect(session['user'], {'id': 'user-1', 'email': 'test@example.com'});
      await expectLater(
        oauth.complete(attempt, returned(attempt)),
        throwsA(isA<MiauOAuthFailure>()),
      );
      expect(requests, 2);
    },
  );

  test(
    'rejects state mismatch, unexpected callback and repeated state',
    () async {
      final client = MockClient(
        (_) async => throw StateError('No request allowed'),
      );
      addTearDown(client.close);
      final oauth = make(client);
      final wrong = oauth.begin();
      await expectLater(
        oauth.complete(wrong, returned(wrong, state: 'wrong')),
        throwsA(isA<MiauOAuthFailure>()),
      );
      final other = oauth.begin();
      await expectLater(
        oauth.complete(
          other,
          returned(other).replace(host: 'evil.example.com'),
        ),
        throwsA(isA<MiauOAuthFailure>()),
      );
      final repeated = oauth.begin();
      final url = returned(repeated);
      await expectLater(
        oauth.complete(repeated, Uri.parse('$url&state=another')),
        throwsA(isA<MiauOAuthFailure>()),
      );
    },
  );

  test('rejects expired authorization before token exchange', () async {
    var now = DateTime.utc(2026);
    final client = MockClient(
      (_) async => throw StateError('No request allowed'),
    );
    addTearDown(client.close);
    final oauth = make(client, now: () => now);
    final attempt = oauth.begin();
    now = now.add(const Duration(minutes: 11));
    await expectLater(
      oauth.complete(attempt, returned(attempt)),
      throwsA(isA<MiauOAuthFailure>()),
    );
  });

  test('rejects identity without verified email', () async {
    final client = MockClient(
      (request) async =>
          request.method == 'POST' ? tokens() : identity(verified: false),
    );
    addTearDown(client.close);
    final oauth = make(client);
    final attempt = oauth.begin();
    await expectLater(
      oauth.complete(attempt, returned(attempt)),
      throwsA(isA<MiauOAuthFailure>()),
    );
  });

  test('refresh uses OAuth endpoint and rejects changed identity', () async {
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        expect(request.url.path, '/auth/v1/oauth/token');
        expect(request.bodyFields, {
          'grant_type': 'refresh_token',
          'client_id': 'public-client',
          'refresh_token': 'old',
        });
        return tokens(refresh: null);
      }
      return identity();
    });
    addTearDown(client.close);
    final oauth = make(client);
    final result = await oauth.refresh('old', expectedUser: 'user-1');
    expect(result['refresh_token'], 'old');
    await expectLater(
      oauth.refresh('old', expectedUser: 'another'),
      throwsA(isA<MiauOAuthFailure>()),
    );
  });
}

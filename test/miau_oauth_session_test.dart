import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/miau_oauth_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final callback = Uri.parse('https://conta.example.com/callback');
  const secure = FlutterSecureStorage();

  MiauCloud cloud(http.Client client) => MiauCloud(
    client,
    secure: secure,
    oauth: MiauOAuthClient(
      client,
      clientId: 'public-client',
      redirectUri: callback,
      projectUrl: Uri.parse(cloudUrl),
      publishableKey: cloudKey,
    ),
  );

  Uri returned(Uri start) => callback.replace(
    queryParameters: {
      'code': 'one-time-code',
      'state': start.queryParameters['state']!,
    },
  );

  http.Response tokens() => http.Response(
    jsonEncode({
      'access_token': 'access',
      'refresh_token': 'refresh',
      'expires_in': 3600,
      'token_type': 'bearer',
    }),
    200,
  );

  http.Response identity() => http.Response(
    jsonEncode({
      'sub': 'user-1',
      'email': 'test@example.com',
      'email_verified': true,
    }),
    200,
  );

  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('restores pending transaction and persists verified session', () async {
    final client = MockClient(
      (request) async => request.method == 'POST' ? tokens() : identity(),
    );
    addTearDown(client.close);
    final start = await cloud(client).beginOAuth();
    final reopened = cloud(client);
    await reopened.completeOAuth(returned(start));
    expect(await secure.read(key: MiauCloud.oauthPendingKey), isNull);
    final afterRestart = cloud(client);
    await afterRestart.readSession();
    expect(afterRestart.userId, 'user-1');
    expect(afterRestart.session?['oauth_client_id'], 'public-client');
    expect((await afterRestart.headers())['Authorization'], 'Bearer access');
    await expectLater(
      reopened.completeOAuth(returned(start)),
      throwsA(isA<CloudFailure>()),
    );
  });

  test('cancelled callback cannot restore a session', () async {
    final client = MockClient(
      (_) async => throw StateError('Unexpected request'),
    );
    addTearDown(client.close);
    final first = cloud(client);
    final start = await first.beginOAuth();
    await first.signOut();
    await expectLater(
      cloud(client).completeOAuth(returned(start)),
      throwsA(isA<CloudFailure>()),
    );
    expect(await secure.read(key: MiauCloud.sessionKey), isNull);
  });

  test('sign out during exchange discards callback session', () async {
    late MiauCloud first;
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        await first.signOut();
        return tokens();
      }
      return identity();
    });
    addTearDown(client.close);
    first = cloud(client);
    final start = await first.beginOAuth();
    await expectLater(
      first.completeOAuth(returned(start)),
      throwsA(isA<CloudFailure>()),
    );
    expect(await secure.read(key: MiauCloud.sessionKey), isNull);
  });

  test('OAuth session refresh never uses password session endpoint', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        expect(request.url.path, '/auth/v1/oauth/token');
        expect(request.bodyFields['grant_type'], 'refresh_token');
        expect(request.bodyFields['refresh_token'], 'old');
        return tokens();
      }
      return identity();
    });
    addTearDown(client.close);
    final authenticated = cloud(client);
    expect((await authenticated.headers())['Authorization'], 'Bearer access');
    expect(authenticated.session?['oauth_client_id'], 'public-client');
    final legacy = MiauCloud(client, secure: secure);
    await expectLater(legacy.headers(), throwsA(isA<CloudFailure>()));
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/friends_work.dart';
import 'package:miauboxd/miau_oauth_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final callback = Uri.parse('https://conta.example.com/callback');
  const secure = FlutterSecureStorage();
  Future<void> noDelay(Duration _) async {}

  MiauCloud cloud(http.Client client) => MiauCloud(
    client,
    secure: secure,
    retryDelay: noDelay,
    oauth: MiauOAuthClient(
      client,
      clientId: 'public-client',
      redirectUri: callback,
      projectUrl: Uri.parse(cloudUrl),
      publishableKey: cloudKey,
      retryDelay: noDelay,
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

  Future<String> seedLegacy({bool expired = false}) async {
    final raw = jsonEncode({
      'user': {'id': 'user-1', 'email': 'test@example.com'},
      'access_token': 'legacy-access',
      'refresh_token': 'legacy-refresh',
      'local_expiry': expired
          ? 0
          : DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    await secure.write(key: MiauCloud.sessionKey, value: raw);
    return raw;
  }

  test(
    'explicit reconnect survives restart and only replaces the same account',
    () async {
      final before = await seedLegacy();
      final client = MockClient((request) async {
        expect(request.url.path, startsWith('/auth/v1/oauth/'));
        return request.method == 'POST' ? tokens() : identity();
      });
      addTearDown(client.close);
      final connected = cloud(client);
      await connected.readSession();
      expect(connected.canReconnectOAuth, isTrue);
      await expectLater(connected.beginOAuth(), throwsA(isA<CloudFailure>()));
      final start = await connected.beginOAuth(reconnectUser: 'user-1');
      expect(await secure.read(key: MiauCloud.sessionKey), before);
      final reopened = cloud(client);
      expect(await reopened.hasPendingReconnection(), isTrue);
      final revision = MiauCloud.localAccountRevision.value;
      expect(await reopened.completeOAuth(returned(start)), isTrue);
      expect(reopened.userId, 'user-1');
      expect(reopened.session?['oauth_client_id'], 'public-client');
      expect(reopened.canReconnectOAuth, isFalse);
      expect(MiauCloud.localAccountRevision.value, revision + 1);
      expect(await secure.read(key: MiauCloud.oauthPendingKey), isNull);
      await expectLater(
        reopened.completeOAuth(returned(start)),
        throwsA(isA<CloudFailure>()),
      );
    },
  );

  test(
    'reconnect refuses a different verified user and keeps legacy access',
    () async {
      final before = await seedLegacy();
      final client = MockClient(
        (request) async => request.method == 'POST'
            ? tokens()
            : http.Response(
                jsonEncode({
                  'sub': 'user-2',
                  'email': 'other@example.com',
                  'email_verified': true,
                }),
                200,
              ),
      );
      addTearDown(client.close);
      final existing = cloud(client);
      final start = await existing.beginOAuth(reconnectUser: 'user-1');
      await expectLater(
        existing.completeOAuth(returned(start)),
        throwsA(isA<CloudFailure>()),
      );
      expect(await secure.read(key: MiauCloud.sessionKey), before);
      expect(await secure.read(key: MiauCloud.oauthPendingKey), isNull);
    },
  );

  test(
    'reconnect cannot restore a session after cancellation during exchange',
    () async {
      final before = await seedLegacy();
      late MiauCloud existing;
      final client = MockClient((request) async {
        if (request.method == 'POST') {
          await existing.cancelOAuth();
          return tokens();
        }
        return identity();
      });
      addTearDown(client.close);
      existing = cloud(client);
      final start = await existing.beginOAuth(reconnectUser: 'user-1');
      await expectLater(
        existing.completeOAuth(returned(start)),
        throwsA(isA<CloudFailure>()),
      );
      expect(await secure.read(key: MiauCloud.sessionKey), before);
      expect(await secure.read(key: MiauCloud.oauthPendingKey), isNull);
    },
  );

  test(
    'reconnect rejects stale pending state when the legacy session changed',
    () async {
      await seedLegacy();
      final client = MockClient(
        (_) async => fail('No token exchange expected'),
      );
      addTearDown(client.close);
      final existing = cloud(client);
      final start = await existing.beginOAuth(reconnectUser: 'user-1');
      final current =
          jsonDecode((await secure.read(key: MiauCloud.sessionKey))!) as Map;
      current['refresh_token'] = 'changed';
      final changed = jsonEncode(current);
      await secure.write(key: MiauCloud.sessionKey, value: changed);
      await expectLater(
        existing.completeOAuth(returned(start)),
        throwsA(isA<CloudFailure>()),
      );
      expect(await secure.read(key: MiauCloud.sessionKey), changed);
    },
  );

  test(
    'a legacy refresh in flight cannot overwrite the reconnected session',
    () async {
      await seedLegacy(expired: true);
      final started = Completer<void>();
      final release = Completer<void>();
      final client = MockClient((request) async {
        if (request.url.path == '/auth/v1/token') {
          started.complete();
          await release.future;
          return http.Response(
            jsonEncode({
              'user': {'id': 'user-1', 'email': 'test@example.com'},
              'access_token': 'legacy-rotated',
              'refresh_token': 'legacy-rotated-refresh',
              'expires_in': 3600,
            }),
            200,
          );
        }
        return request.method == 'POST' ? tokens() : identity();
      });
      addTearDown(client.close);
      final old = cloud(client);
      final refreshResult = expectLater(
        old.headers(),
        throwsA(isA<CloudFailure>()),
      );
      await started.future;
      final reconnecting = cloud(client);
      final start = await reconnecting.beginOAuth(reconnectUser: 'user-1');
      expect(await reconnecting.completeOAuth(returned(start)), isTrue);
      release.complete();
      await refreshResult;
      await reconnecting.readSession();
      expect(reconnecting.session?['oauth_client_id'], 'public-client');
      expect(reconnecting.session?['refresh_token'], 'refresh');
    },
  );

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

  test('transient userinfo failure after token rotation retries and preserves session', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old-refresh',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    var tokenCalls = 0;
    var userinfoCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        tokenCalls++;
        return http.Response(
          jsonEncode({
            'access_token': 'fresh-access',
            'refresh_token': 'rotated-refresh',
            'expires_in': 3600,
            'token_type': 'bearer',
          }),
          200,
        );
      }
      userinfoCalls++;
      if (userinfoCalls == 1) {
        return http.Response('temporary upstream error', 503);
      }
      return identity();
    });
    addTearDown(client.close);
    final authenticated = cloud(client);
    final h = await authenticated.headers(expectedUser: 'user-1');
    expect(h['Authorization'], 'Bearer fresh-access');
    expect(tokenCalls, 1, reason: 'Single-use refresh token is sent once');
    expect(userinfoCalls, 2);
    expect(authenticated.session?['refresh_token'], 'rotated-refresh');
  });

  test('permanent userinfo 401 does not retry', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old-refresh',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    var userinfoCalls = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST') return tokens();
      userinfoCalls++;
      return http.Response('unauthorized', 401);
    });
    addTearDown(client.close);
    await expectLater(
      cloud(client).headers(expectedUser: 'user-1'),
      throwsA(isA<CloudFailure>()),
    );
    expect(userinfoCalls, 1);
  });

  test('adopts fresh session written by a sibling tab when single-use refresh fails', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old-refresh',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    final client = MockClient((request) async {
      // Simulate Tab A persisting its rotated session while Tab B's request
      // fails with 400 invalid_grant for the already-spent old refresh token.
      await secure.write(
        key: MiauCloud.sessionKey,
        value: jsonEncode({
          'user': {'id': 'user-1', 'email': 'test@example.com'},
          'access_token': 'sibling-access',
          'refresh_token': 'sibling-refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'oauth_client_id': 'public-client',
        }),
      );
      return http.Response('{"error":"invalid_grant"}', 400);
    });
    addTearDown(client.close);
    final tabB = cloud(client);
    final h = await tabB.headers(expectedUser: 'user-1');
    expect(h['Authorization'], 'Bearer sibling-access');
    expect(tabB.session?['refresh_token'], 'sibling-refresh');
  });

  test('keeps sibling tab session when both tabs finish refreshing for the same user', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old-refresh',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        // Tab A saves while Tab B is in flight.
        await secure.write(
          key: MiauCloud.sessionKey,
          value: jsonEncode({
            'user': {'id': 'user-1', 'email': 'test@example.com'},
            'access_token': 'sibling-access',
            'refresh_token': 'sibling-refresh',
            'local_expiry': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            'oauth_client_id': 'public-client',
          }),
        );
        return tokens();
      }
      return identity();
    });
    addTearDown(client.close);
    final tabB = cloud(client);
    final h = await tabB.headers(expectedUser: 'user-1');
    expect(h['Authorization'], 'Bearer sibling-access');
    expect(tabB.session?['refresh_token'], 'sibling-refresh');
  });

  test('never adopts another account or restores a signed-out session during refresh race', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old-refresh',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    final switchedClient = MockClient((request) async {
      await secure.write(
        key: MiauCloud.sessionKey,
        value: jsonEncode({
          'user': {'id': 'user-2', 'email': 'other@example.com'},
          'access_token': 'user2-access',
          'refresh_token': 'user2-refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          'oauth_client_id': 'public-client',
        }),
      );
      return http.Response('{"error":"invalid_grant"}', 400);
    });
    addTearDown(switchedClient.close);
    await expectLater(
      cloud(switchedClient).headers(expectedUser: 'user-1'),
      throwsA(isA<CloudFailure>()),
    );
    final persisted =
        jsonDecode((await secure.read(key: MiauCloud.sessionKey))!) as Map;
    expect((persisted['user'] as Map)['id'], 'user-2');

    // Now test sign-out during refresh.
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old-refresh',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    final signedOutClient = MockClient((request) async {
      await secure.delete(key: MiauCloud.sessionKey);
      return request.method == 'POST' ? tokens() : identity();
    });
    addTearDown(signedOutClient.close);
    await expectLater(
      cloud(signedOutClient).headers(expectedUser: 'user-1'),
      throwsA(isA<CloudFailure>()),
    );
    expect(await secure.read(key: MiauCloud.sessionKey), isNull);
  });

  test('Juntos RPC recovers from a stale-token 401 via one refresh and blocks account switch', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1', 'email': 'test@example.com'},
        'access_token': 'stale-access',
        'refresh_token': 'old-refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        'oauth_client_id': 'public-client',
      }),
    );
    var rpcAttempts = 0;
    var refreshCalls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/auth/v1/oauth/token') {
        refreshCalls++;
        return http.Response(
          jsonEncode({
            'access_token': 'fresh-juntos-access',
            'refresh_token': 'new-refresh',
            'expires_in': 3600,
            'token_type': 'bearer',
          }),
          200,
        );
      }
      if (request.url.path == '/auth/v1/oauth/userinfo') {
        return identity();
      }
      if (request.url.path == '/rest/v1/rpc/miauboxd_friends_work_list') {
        rpcAttempts++;
        if (request.headers['Authorization'] == 'Bearer stale-access') {
          return http.Response('{"message":"JWT expired"}', 401);
        }
        expect(request.headers['Authorization'], 'Bearer fresh-juntos-access');
        return http.Response('[]', 200);
      }
      fail('Unexpected request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);
    final service = FriendsWorkService(cloud(client));
    final groups = await service.list('user-1');
    expect(groups, isEmpty);
    expect(rpcAttempts, 2);
    expect(refreshCalls, 1);
  });

  test('concurrent headers() calls in the same isolate perform only one OAuth refresh', () async {
    await secure.write(
      key: MiauCloud.sessionKey,
      value: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'old-refresh',
        'local_expiry': 0,
        'oauth_client_id': 'public-client',
      }),
    );
    var tokenCalls = 0;
    final gate = Completer<void>();
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        tokenCalls++;
        await gate.future;
        return tokens();
      }
      return identity();
    });
    addTearDown(client.close);
    final a = cloud(client);
    final b = cloud(client);
    final first = a.headers(expectedUser: 'user-1');
    final second = b.headers(expectedUser: 'user-1');
    gate.complete();
    final results = await Future.wait([first, second]);
    expect(results[0]['Authorization'], 'Bearer access');
    expect(results[1]['Authorization'], 'Bearer access');
    expect(tokenCalls, 1);
  });
}

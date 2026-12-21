import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('missing books RPC never falls back to the legacy table', () async {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'access',
        'refresh_token': 'refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.method, 'POST');
      expect(request.url.path, '/rest/v1/rpc/miauboxd_books_backup_upload');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['expected_revision'], 2);
      expect(
        validateCloudPayload(Map<String, dynamic>.from(body['snapshot'] as Map))
            .single
            .kind,
        MediaKind.book,
      );
      return http.Response('{"code":"PGRST202"}', 404);
    });
    addTearDown(client.close);
    await expectLater(
      MiauCloud(client).upload(
        cloudPayload([
          MediaEntry(id: 'book-1', title: 'Livro', kind: MediaKind.book),
        ], prefs),
        expectedRevision: 2,
      ),
      throwsA(isA<CloudFailure>()),
    );
    expect(calls, 1);
  });

  test(
    'signup OTP verifies email and persists the confirmed session',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient((request) async {
        expect(request.url.path, '/auth/v1/verify');
        expect(jsonDecode(request.body), {
          'email': 'test@example.com',
          'token': '123456',
          'type': 'signup',
        });
        return http.Response(
          jsonEncode({
            'user': {'id': 'user-1', 'email': 'test@example.com'},
            'access_token': 'access',
            'refresh_token': 'refresh',
          }),
          200,
        );
      });
      addTearDown(client.close);
      final cloud = MiauCloud(client);
      await cloud.confirmSignup('test@example.com', '123456');
      final reopened = MiauCloud(client);
      await reopened.readSession();
      expect(reopened.userId, 'user-1');
    },
  );

  test('invalid signup OTP never creates a session', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      return http.Response('{"error_code":"otp_expired"}', 403);
    });
    addTearDown(client.close);
    final cloud = MiauCloud(client);
    await expectLater(
      cloud.confirmSignup('test@example.com', 'abc'),
      throwsA(isA<CloudFailure>()),
    );
    expect(requests, 0);
    await expectLater(
      cloud.confirmSignup('test@example.com', '123456'),
      throwsA(isA<CloudFailure>()),
    );
    expect(requests, 1);
    expect(cloud.userId, isNull);
    expect(await cloud.secure.read(key: MiauCloud.sessionKey), isNull);
  });

  test('signup OTP cannot persist a session for another email', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'user': {'id': 'wrong-user', 'email': 'other@example.com'},
          'access_token': 'access',
          'refresh_token': 'refresh',
        }),
        200,
      ),
    );
    addTearDown(client.close);
    final cloud = MiauCloud(client);
    await expectLater(
      cloud.confirmSignup('test@example.com', '123456'),
      throwsA(isA<CloudFailure>()),
    );
    expect(await cloud.secure.read(key: MiauCloud.sessionKey), isNull);
  });

  test('resend signup confirmation does not create a session', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final client = MockClient((request) async {
      expect(request.url.path, '/auth/v1/resend');
      expect(jsonDecode(request.body), {
        'email': 'test@example.com',
        'type': 'signup',
      });
      return http.Response('{}', 200);
    });
    addTearDown(client.close);
    final cloud = MiauCloud(client);
    await cloud.resendSignup('test@example.com');
    expect(cloud.userId, isNull);
  });

  test(
    'unconfirmed password sign-in reports confirmation requirement',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final client = MockClient(
        (_) async => http.Response('{"error_code":"email_not_confirmed"}', 400),
      );
      addTearDown(client.close);
      final cloud = MiauCloud(client);
      await expectLater(
        cloud.signIn('test@example.com', 'password'),
        throwsA(
          isA<CloudFailure>().having(
            (error) => error.code,
            'code',
            'email_not_confirmed',
          ),
        ),
      );
      expect(cloud.userId, isNull);
    },
  );

  test('existing cloud client reloads persisted session and logout', () async {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': 'user-1', 'email': 'test@example.com'},
        'access_token': 'old',
        'refresh_token': 'refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
    final client = MockClient((_) async => http.Response('{}', 200));
    addTearDown(client.close);
    final first = MiauCloud(client), second = MiauCloud(client);
    await first.readSession();
    await second.readSession();
    expect(first.email, 'test@example.com');
    expect((await second.headers())['Authorization'], 'Bearer old');
    await first.signOut();
    await second.readSession();
    expect(second.userId, isNull);
    await expectLater(second.headers(), throwsA(isA<CloudFailure>()));
  });
  test('malformed stored sessions cannot access cloud backups', () async {
    for (final raw in ['{bad', '[]', '{"user":{"id":123}}']) {
      FlutterSecureStorage.setMockInitialValues({MiauCloud.sessionKey: raw});
      final client = MockClient(
        (_) async => throw StateError('Unexpected request'),
      );
      addTearDown(client.close);
      final cloud = MiauCloud(client);
      await cloud.readSession();
      expect(cloud.userId, isNull);
      await expectLater(cloud.fetch(), throwsA(isA<CloudFailure>()));
    }
  });

  test(
    'operations reject a different account before sending requests',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'new-user'},
          'access_token': 'access',
          'refresh_token': 'refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      final client = MockClient(
        (_) async => throw StateError('Unexpected request'),
      );
      addTearDown(client.close);
      final cloud = MiauCloud(client);
      await expectLater(
        cloud.fetch(expectedUser: 'old-user'),
        throwsA(isA<CloudFailure>()),
      );
      await expectLater(
        cloud.delete(1, expectedUser: 'old-user'),
        throwsA(isA<CloudFailure>()),
      );
    },
  );

  test(
    'concurrent clients reuse the refreshed session instead of rotating twice',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'user-1'},
          'access_token': 'expired',
          'refresh_token': 'old-refresh',
          'local_expiry': 0,
        }),
      });
      var refreshes = 0;
      final client = MockClient((request) async {
        refreshes++;
        expect(request.url.queryParameters['grant_type'], 'refresh_token');
        expect(jsonDecode(request.body)['refresh_token'], 'old-refresh');
        return http.Response(
          jsonEncode({
            'user': {'id': 'user-1'},
            'access_token': 'new',
            'refresh_token': 'new-refresh',
            'expires_in': 3600,
          }),
          200,
        );
      });
      addTearDown(client.close);
      final headers = await Future.wait(
        List.generate(6, (_) => MiauCloud(client).headers()),
      );
      expect(refreshes, 1);
      expect(headers.every((h) => h['Authorization'] == 'Bearer new'), isTrue);
      final reopened = MiauCloud(client);
      await reopened.readSession();
      expect(reopened.userId, 'user-1');
      expect((await reopened.headers())['Authorization'], 'Bearer new');
      expect(refreshes, 1);
    },
  );

  test('refresh cannot revive a disconnected account', () async {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': 'user-1'},
        'access_token': 'expired',
        'refresh_token': 'refresh',
        'local_expiry': 0,
      }),
    });
    const secure = FlutterSecureStorage();
    final client = MockClient((_) async {
      await secure.delete(key: MiauCloud.sessionKey);
      return http.Response(
        jsonEncode({
          'user': {'id': 'user-1'},
          'access_token': 'new',
          'refresh_token': 'new-refresh',
        }),
        200,
      );
    });
    addTearDown(client.close);
    final cloud = MiauCloud(client, secure: secure);
    await expectLater(cloud.headers(), throwsA(isA<CloudFailure>()));
    expect(await secure.read(key: MiauCloud.sessionKey), isNull);
  });

  test('cloud payload excludes credentials and validates library', () async {
    SharedPreferences.setMockInitialValues({
      'steam_api_key': 'secret',
      'miau_goals_v1': '[]',
      'library_pinned_ids': ['a'],
    });
    final prefs = await SharedPreferences.getInstance();
    final payload = cloudPayload([
      MediaEntry(id: 'a', title: 'A', kind: MediaKind.film),
    ], prefs);
    expect(payload.toString(), isNot(contains('secret')));
    expect(validateCloudPayload(payload).single.id, 'a');
  });
  test(
    'first sign-in backs up existing offline data once without overwrite',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'user-1'},
          'access_token': 'token',
          'refresh_token': 'refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var writes = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET') return http.Response('[]', 200);
        expect(request.method, 'POST');
        final row = jsonDecode(request.body) as Map;
        expect(request.url.path, '/rest/v1/rpc/miauboxd_books_backup_upload');
        expect(row['expected_revision'], isNull);
        expect(
          validateCloudPayload(
            Map<String, dynamic>.from(row['snapshot'] as Map),
          ).single.title,
          'Local',
        );
        writes++;
        return http.Response('[{"revision":1}]', 201);
      });
      addTearDown(client.close);
      final cloud = MiauCloud(client);
      final entries = [
        MediaEntry(id: 'a', title: 'Local', kind: MediaKind.film),
      ];
      expect(
        await preserveFirstCloudBackup(cloud, entries, prefs, user: 'user-1'),
        FirstCloudBackup.saved,
      );
      expect(
        await preserveFirstCloudBackup(cloud, entries, prefs, user: 'user-1'),
        FirstCloudBackup.alreadySaved,
      );
      expect(writes, 1);
    },
  );

  test(
    'first sign-in with remote backup never overwrites different contents',
    () async {
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'user-1'},
          'access_token': 'token',
          'refresh_token': 'refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final remote = cloudPayload([
        MediaEntry(id: 'b', title: 'Remote', kind: MediaKind.film),
      ], prefs);
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        return http.Response(
          jsonEncode([
            {'revision': 2, 'payload': remote},
          ]),
          200,
        );
      });
      addTearDown(client.close);
      expect(
        await preserveFirstCloudBackup(
          MiauCloud(client),
          [MediaEntry(id: 'a', title: 'Local', kind: MediaKind.film)],
          prefs,
          user: 'user-1',
        ),
        FirstCloudBackup.remoteExists,
      );
      expect(prefs.getBool(cloudFirstBackupKey('user-1')), isNot(true));
    },
  );
  test('first backup refuses silent transfer to a different account', () async {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': 'user-2'},
        'access_token': 'token',
        'refresh_token': 'refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
    SharedPreferences.setMockInitialValues({cloudLocalOwnerKey: 'user-1'});
    final prefs = await SharedPreferences.getInstance();
    final client = MockClient(
      (_) async => throw StateError('No cloud request allowed'),
    );
    addTearDown(client.close);
    expect(
      await preserveFirstCloudBackup(
        MiauCloud(client),
        [MediaEntry(id: 'a', title: 'Local', kind: MediaKind.film)],
        prefs,
        user: 'user-2',
      ),
      FirstCloudBackup.otherOwner,
    );
  });

  test(
    'password recovery uses temporary verified session and does not persist it',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/recover')) {
          expect(jsonDecode(request.body)['email'], 'test@example.com');
          return http.Response('', 200);
        }
        if (request.url.path.endsWith('/verify')) {
          expect(jsonDecode(request.body)['type'], 'recovery');
          return http.Response(
            jsonEncode({
              'user': {'id': 'user-1', 'email': 'test@example.com'},
              'access_token': 'temporary',
              'refresh_token': 'temporary-refresh',
            }),
            200,
          );
        }
        expect(request.method, 'PUT');
        expect(request.headers['authorization'], 'Bearer temporary');
        expect(jsonDecode(request.body)['password'], 'new-password-123');
        return http.Response('{}', 200);
      });
      addTearDown(client.close);
      final cloud = MiauCloud(client);
      await cloud.requestRecovery('test@example.com');
      await cloud.resetPassword(
        'test@example.com',
        '123456',
        'new-password-123',
      );
      expect(requests, [
        'POST /auth/v1/recover',
        'POST /auth/v1/verify',
        'PUT /auth/v1/user',
      ]);
      expect(
        await const FlutterSecureStorage().read(key: MiauCloud.sessionKey),
        isNull,
      );
    },
  );
  test('signup requiring email confirmation stores no session', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final client = MockClient((request) async {
      expect(request.url.path, '/auth/v1/signup');
      return http.Response(
        '{"id":"test-user","email":"test@example.com"}',
        200,
      );
    });
    addTearDown(client.close);
    expect(
      await MiauCloud(client).signUp('test@example.com', 'test-password'),
      isFalse,
    );
    expect(
      await const FlutterSecureStorage().read(key: MiauCloud.sessionKey),
      isNull,
    );
  });
  test(
    'recovery rate limit does not create session or retry automatically',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.path, '/auth/v1/recover');
        return http.Response('{}', 429);
      });
      addTearDown(client.close);
      await expectLater(
        MiauCloud(client).requestRecovery('test@example.com'),
        throwsA(isA<CloudFailure>()),
      );
      expect(calls, 1);
      expect(
        await const FlutterSecureStorage().read(key: MiauCloud.sessionKey),
        isNull,
      );
    },
  );
  test('rejected recovery code never updates password', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/auth/v1/verify');
      return http.Response('{}', 400);
    });
    addTearDown(client.close);
    await expectLater(
      MiauCloud(client)
          .resetPassword('test@example.com', '123456', 'new-password'),
      throwsA(isA<CloudFailure>()),
    );
    expect(calls, 1);
    expect(
      await const FlutterSecureStorage().read(key: MiauCloud.sessionKey),
      isNull,
    );
  });
  group('safe account reset', () {
    late SharedPreferences prefs;
    final local = [
      MediaEntry(
        id: 'local',
        title: 'Local',
        kind: MediaKind.film,
        privateReview: true,
        review: 'Personal',
      ),
    ];
    setUp(() async {
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'user-1'},
          'access_token': 'access',
          'refresh_token': 'refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });
    test('backup is written and verified before logout is allowed', () async {
      Map<String, dynamic>? saved;
      var reads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          reads++;
          return http.Response(
            jsonEncode([
              if (saved != null) {'revision': 1, 'payload': saved},
            ]),
            200,
          );
        }
        expect(request.method, 'POST');
        saved = Map<String, dynamic>.from(
          (jsonDecode(request.body) as Map)['snapshot'] as Map,
        );
        return http.Response('[{"revision":1}]', 201);
      });
      addTearDown(client.close);
      await protectBeforeLogout(
        MiauCloud(client),
        local,
        prefs,
        user: 'user-1',
      );
      expect(reads, 2);
      expect(validateCloudPayload(saved!).single.privateReview, isTrue);
    });
    test(
      'different unknown remote backup blocks logout without overwrite',
      () async {
        final remote = cloudPayload([
          MediaEntry(id: 'remote', title: 'Remote', kind: MediaKind.film),
        ], prefs);
        final client = MockClient((request) async {
          expect(request.method, 'GET');
          return http.Response(
            jsonEncode([
              {'revision': 4, 'payload': remote},
            ]),
            200,
          );
        });
        addTearDown(client.close);
        await expectLater(
          protectBeforeLogout(MiauCloud(client), local, prefs, user: 'user-1'),
          throwsA(isA<CloudFailure>()),
        );
        expect(local.single.id, 'local');
      },
    );
    test(
      'empty library restores account backup, including preferences',
      () async {
        final remote = cloudPayload(local, prefs);
        (remote['preferences'] as Map)['library_pinned_ids'] = ['local'];
        final client = MockClient((request) async {
          expect(request.method, 'GET');
          return http.Response(
            jsonEncode([
              {'revision': 4, 'payload': remote},
            ]),
            200,
          );
        });
        addTearDown(client.close);
        List<MediaEntry>? restored;
        expect(
          await restoreEmptyAccount(
            MiauCloud(client),
            [],
            prefs,
            user: 'user-1',
            restore: (next) async {
              restored = next;
              return true;
            },
          ),
          isTrue,
        );
        expect(restored!.single.review, 'Personal');
        expect(restored!.single.privateReview, isTrue);
        expect(prefs.getStringList('library_pinned_ids'), ['local']);
        expect(prefs.getString(cloudLocalOwnerKey), 'user-1');
        expect(prefs.getInt(cloudRevisionKey('user-1')), 4);
      },
    );
    test('nonempty guest library is never replaced automatically', () async {
      final client = MockClient(
        (_) async => throw StateError('No request expected'),
      );
      addTearDown(client.close);
      expect(
        await restoreEmptyAccount(
          MiauCloud(client),
          local,
          prefs,
          user: 'user-1',
          restore: (_) async => throw StateError('Must not restore'),
        ),
        isFalse,
      );
    });
    test(
      'reset clears previous account bases and keeps device appearance',
      () async {
        await prefs.setString(cloudBaseKey('user-1'), 'private-data');
        await prefs.setString(cloudLocalOwnerKey, 'user-1');
        await prefs.setStringList('library_pinned_ids', ['local']);
        await prefs.setString('social_sync_cursor:user-1', 'cursor');
        await prefs.setString('theme_mode', 'dark');
        await clearAccountPreferences(prefs);
        expect(prefs.getString(cloudBaseKey('user-1')), isNull);
        expect(prefs.getString(cloudLocalOwnerKey), isNull);
        expect(prefs.getStringList('library_pinned_ids'), isNull);
        expect(prefs.getString('social_sync_cursor:user-1'), isNull);
        expect(prefs.getString('theme_mode'), 'dark');
      },
    );
  });
}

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
}

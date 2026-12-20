import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/integration_credential_backup.dart';
import 'package:miauboxd/library_backup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  const secure = FlutterSecureStorage();
  final values = {
    for (final key in LibraryBackup.credentialKeys) key: 'fake-$key',
  };
  void session(Map<String, String> extras) {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': 'owner'},
        'access_token': 'test-access',
        'refresh_token': 'test-refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
      ...extras,
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({cloudLocalOwnerKey: 'owner'});
    prefs = await SharedPreferences.getInstance();
    session({});
  });
  test(
    'all supported credentials are saved and verified, never Miau session',
    () async {
      session({...values, 'igdb_access_token': 'derived'});
      Map<String, dynamic>? saved;
      final client = MockClient((request) async {
        expect(request.url.path, '/rest/v1/miauboxd_credential_backups');
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode([
              if (saved != null) {'revision': 1, 'payload': saved},
            ]),
            200,
          );
        }
        expect(request.method, 'POST');
        saved = Map<String, dynamic>.from(
          (jsonDecode(request.body) as Map)['payload'] as Map,
        );
        return http.Response('[{"revision":1}]', 201);
      });
      addTearDown(client.close);
      await IntegrationCredentialBackup(MiauCloud(client)).sync('owner', prefs);
      expect(saved, values);
      expect(prefs.getKeys(), {cloudLocalOwnerKey});
    },
  );
  test('login restores all credentials from owner backup', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.queryParameters['user_id'], 'eq.owner');
      return http.Response(
        jsonEncode([
          {'revision': 1, 'payload': values},
        ]),
        200,
      );
    });
    addTearDown(client.close);
    await IntegrationCredentialBackup(MiauCloud(client)).sync('owner', prefs);
    for (final key in values.keys) {
      expect(await secure.read(key: key), values[key]);
    }
    await clearIntegrationCredentials(secure, 'owner');
    for (final key in values.keys) {
      expect(await secure.read(key: key), isNull);
    }
    expect(await secure.read(key: MiauCloud.sessionKey), isNotNull);
  });
  test('conflict cannot silently overwrite remote key', () async {
    session({'tmdb': 'local-test'});
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return http.Response(
        '[{"revision":1,"payload":{"tmdb":"remote-test"}}]',
        200,
      );
    });
    addTearDown(client.close);
    await expectLater(
      IntegrationCredentialBackup(MiauCloud(client)).sync('owner', prefs),
      throwsA(isA<CloudFailure>()),
    );
    expect(await secure.read(key: 'tmdb'), 'local-test');
  });
  test('account mismatch blocks credential requests', () async {
    await prefs.setString(cloudLocalOwnerKey, 'other');
    final client = MockClient(
      (_) async => throw StateError('Unexpected network request'),
    );
    addTearDown(client.close);
    await expectLater(
      IntegrationCredentialBackup(MiauCloud(client)).sync('owner', prefs),
      throwsA(isA<CloudFailure>()),
    );
  });
  test('credential decoder rejects account session', () {
    expect(
      () =>
          IntegrationCredentialBackup.decode({MiauCloud.sessionKey: 'secret'}),
      throwsA(isA<CloudFailure>()),
    );
  });
}

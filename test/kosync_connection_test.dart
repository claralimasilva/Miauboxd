import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/kosync_connection.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('accepts HTTPS prefixes and rejects credentials or unsafe URLs', () {
    expect(
      normalizeKoSyncServer('https://sync.example.invalid/kosync')?.path,
      '/kosync/',
    );
    for (final value in [
      'http://sync.example.invalid',
      'https://user:pass@sync.example.invalid',
      'https://sync.example.invalid/kosync?q=a',
      'https://sync.example.invalid/kosync#frag',
      'file:///somewhere',
    ]) {
      expect(normalizeKoSyncServer(value), isNull);
    }
  });

  test(
    'test is a single upstream read and does not follow redirects',
    () async {
      final config = KoSyncCredentials.fromPassword(
        normalizeKoSyncServer('https://sync.example.invalid/kosync')!,
        'teste',
        'password',
      );
      var calls = 0;
      final result = await KoSyncConnection(
        MockClient((request) async {
          calls++;
          expect(request.method, 'GET');
          expect(
            request.url.toString(),
            'https://sync.example.invalid/kosync/users/auth',
          );
          expect(request.followRedirects, isFalse);
          expect(request.headers['x-auth-user'], 'teste');
          expect(
            request.headers['x-auth-key'],
            '5f4dcc3b5aa765d61d8327deb882cf99',
          );
          expect(request.body, isEmpty);
          return http.Response(
            '',
            301,
            headers: {'location': 'https://redirect.example.invalid'},
          );
        }),
      ).test(config);
      expect(result, KoSyncConnectionResult.incompatible);
      expect(calls, 1);
    },
  );

  test(
    'checks the reference authorization response rather than any HTTP 200',
    () async {
      final config = KoSyncCredentials.fromPassword(
        normalizeKoSyncServer('https://sync.example.invalid')!,
        'teste',
        'password',
      );
      final ok = KoSyncConnection(
        MockClient((_) async => http.Response('{"authorized":"OK"}', 200)),
      );
      final portal = KoSyncConnection(
        MockClient((_) async => http.Response('<html>Sign in</html>', 200)),
      );
      expect(await ok.test(config), KoSyncConnectionResult.ok);
      expect(await portal.test(config), KoSyncConnectionResult.incompatible);
    },
  );

  test(
    'credentials stay scoped to the local account and can be forgotten',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final first = KoSyncLocalSettings('first');
      final second = KoSyncLocalSettings('second');
      final config = KoSyncCredentials.fromPassword(
        normalizeKoSyncServer('https://sync.example.invalid')!,
        'teste',
        'password',
      );
      await first.save(config);
      expect((await first.read())?.server, config.server);
      expect(await second.read(), isNull);
      await first.remove();
      expect(await first.read(), isNull);
    },
  );
  test('device id is random, stable and scoped to the local owner', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = await KoSyncLocalSettings('first').deviceId();
    expect(first, matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(await KoSyncLocalSettings('first').deviceId(), first);
    expect(await KoSyncLocalSettings('second').deviceId(), isNot(first));
  });
  test(
    'auto-resume is off until opt-in and epochs rotate after revocation',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final settings = KoSyncLocalSettings('owner-test');
      final config = KoSyncCredentials.fromPassword(
        Uri.parse('https://sync.example.invalid/'),
        'fixture',
        'password',
      );
      await settings.save(config);
      expect((await settings.read())!.autoResumeToken, isNull);
      final enabled = (await settings.setAutoResume(config, true))!;
      expect(enabled.autoResumeToken, hasLength(32));
      expect(enabled.sendOnClose, isFalse);
      final sending = (await settings.setAutoSend(enabled, true))!;
      expect((await settings.read())!.sendOnClose, isTrue);
      expect(await settings.setAutoSend(enabled, false), isNull);
      final disabled = (await settings.setAutoResume(sending, false))!;
      expect(disabled.sendOnClose, isFalse);
      expect(await settings.setAutoSend(disabled, true), isNull);
      expect(disabled.autoResumeToken, isNull);
      expect(await settings.setAutoResume(enabled, true), isNull);
      final again = (await settings.setAutoResume(disabled, true))!;
      expect(again.autoResumeToken, isNot(enabled.autoResumeToken));
      expect(await KoSyncLocalSettings('another-owner').read(), isNull);
    },
  );
  test('owner writes serialize and stale opt-in cannot replace verified credentials', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final first = KoSyncLocalSettings('serial-fixture');
    final second = KoSyncLocalSettings('serial-fixture');
    final old = KoSyncCredentials.fromPassword(
      Uri.parse('https://sync.example.invalid/'),
      'fixture',
      'password',
    );
    final replacement = KoSyncCredentials.fromPassword(
      Uri.parse('https://other.example.invalid/'),
      'other',
      'password',
    );
    await first.save(old);
    final revision = first.mutationRevision;
    final replace = first.saveVerified(old, replacement);
    expect(second.isStableAt(revision), isFalse);
    final staleEnable = second.setAutoResume(old, true);
    expect(await replace, isNotNull);
    expect(await staleEnable, isNull);
    expect((await second.read())!.sameConnection(replacement), isTrue);
    final enabled = (await second.setAutoResume(replacement, true))!;
    final beforeRevoke = first.mutationRevision;
    final revoke = second.setAutoResume(enabled, false);
    expect(first.isStableAt(beforeRevoke), isFalse);
    final staleSave = first.saveVerified(enabled, enabled);
    expect(await revoke, isNotNull);
    expect(await staleSave, isNull);
    expect((await first.read())!.autoResumeToken, isNull);
  });
}

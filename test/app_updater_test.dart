import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/app_updater.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> manifest(String tag) {
  final url =
      'https://github.com/claralimasilva/Miauboxd/releases/download/$tag/miauboxd.apk';
  return {
    'schema': 1,
    'app': 'miauboxd',
    'tag': tag,
    'apkUrl': url,
    'checksumUrl': '$url.sha256',
    'sha256': List.filled(64, 'a').join(),
    'notes': 'Novidades',
  };
}

http.Response response(String tag) => http.Response(
  jsonEncode(manifest(tag)),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late DateTime now;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026, 12, 15);
  });

  test('version comparison is numeric', () {
    expect(compareVersions('1.0.10', '1.0.9'), greaterThan(0));
    expect(compareVersions('v1.0.2', '1.0.2'), 0);
  });

  test('manifest validates identity, stable tag, URLs and hash', () {
    final valid = manifest('v1.0.20');
    expect(ReleaseUpdate.fromManifest(valid).version, '1.0.20');
    for (final entry in {
      'app': 'other',
      'tag': 'v1.0.20-beta',
      'apkUrl': 'https://example.com/other.apk',
      'checksumUrl': 'https://example.com/other.sha256',
      'sha256': 'invalid',
    }.entries) {
      expect(
        () => ReleaseUpdate.fromManifest({...valid, entry.key: entry.value}),
        throwsFormatException,
      );
    }
  });

  test(
    'select newest of static endpoints and cache for five minutes',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(AppUpdater.sources, contains(request.url));
        return response(
          request.url.host == 'github.com' ? 'v1.0.10' : 'v1.0.9',
        );
      });
      addTearDown(client.close);
      Future<ReleaseUpdate?> check(String version) => AppUpdater().check(
        client: client,
        installedVersion: version,
        preferences: prefs,
        clock: () => now,
      );
      expect((await check('1.0.8'))?.version, '1.0.10');
      expect(await check('1.0.10'), isNull);
      expect(calls, 2);
      now = now.add(const Duration(minutes: 4, seconds: 59));
      await check('1.0.8');
      expect(calls, 2);
      now = now.add(const Duration(seconds: 1));
      await check('1.0.8');
      expect(calls, 4);
    },
  );

  test('manual check bypasses cached installed version immediately', () async {
    var latest = 'v1.0.62';
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (calls > 2) {
        expect(request.url.queryParameters['check'], isNotNull);
        expect(request.headers['cache-control'], contains('no-store'));
      }
      return response(latest);
    });
    addTearDown(client.close);
    final updater = AppUpdater();
    Future<ReleaseUpdate?> check({bool force = false}) => updater.check(
      client: client,
      installedVersion: '1.0.62',
      preferences: prefs,
      clock: () => now,
      forceRefresh: force,
    );
    expect(await check(), isNull);
    latest = 'v1.0.63';
    now = now.add(const Duration(seconds: 10));
    expect(await check(), isNull);
    expect(calls, 2);
    expect((await check(force: true))?.version, '1.0.63');
    expect(calls, 4);
    expect((await check())?.version, '1.0.63');
    expect(calls, 4);
  });

  test('fallback survives unavailable Pages and preserves notes', () async {
    final client = MockClient((request) async {
      if (request.url.host != 'github.com') {
        throw const SocketException('offline');
      }
      return response('v1.0.11');
    });
    addTearDown(client.close);
    final update = await AppUpdater().check(
      client: client,
      installedVersion: '1.0.10',
      preferences: prefs,
      clock: () => now,
    );
    expect(update?.notes, 'Novidades');
  });

  test('connection failure is not reported as up to date', () async {
    final client = MockClient(
      (_) async => throw const SocketException('offline'),
    );
    addTearDown(client.close);
    await expectLater(
      AppUpdater().check(
        client: client,
        installedVersion: '1.0.10',
        preferences: prefs,
        clock: () => now,
      ),
      throwsA(isA<UpdateCheckException>()),
    );
  });

  test(
    'rate limits persist across instances and respect retry headers',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(
          '',
          request.url.host == 'github.com' ? 403 : 429,
          headers: {'retry-after': '600'},
        );
      });
      addTearDown(client.close);
      Future<ReleaseUpdate?> check() => AppUpdater().check(
        client: client,
        installedVersion: '1.0.10',
        preferences: prefs,
        clock: () => now,
      );
      await expectLater(check(), throwsA(isA<UpdateCheckException>()));
      await expectLater(check(), throwsA(isA<UpdateCheckException>()));
      expect(calls, 2);
      now = now.add(const Duration(minutes: 10));
      await expectLater(check(), throwsA(isA<UpdateCheckException>()));
      expect(calls, 4);
      expect(
        updateRetryAt(now, {
          'retry-after': HttpDate.format(now.add(const Duration(minutes: 20))),
        }),
        now.add(const Duration(minutes: 20)).millisecondsSinceEpoch,
      );
      expect(
        updateRetryAt(now, {
          'x-ratelimit-reset': (now.millisecondsSinceEpoch ~/ 1000 + 900)
              .toString(),
        }),
        now.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
      );
    },
  );

  test('cancelled update does not start a download', () async {
    final dir = await Directory.systemTemp.createTemp('miauboxd-cancel-test');
    addTearDown(() => dir.delete(recursive: true));
    final client = MockClient(
      (_) async => throw StateError('Unexpected request'),
    );
    addTearDown(client.close);
    await expectLater(
      AppUpdater().install(
        ReleaseUpdate.fromManifest(manifest('v1.0.20')),
        progress: (_) {},
        cancelled: () => true,
        transport: client,
        downloadDirectory: dir,
      ),
      throwsA(isA<HttpException>()),
    );
    expect(await dir.list().isEmpty, isTrue);
  });

  test('concurrent update cannot overwrite active download', () async {
    final dir = await Directory.systemTemp.createTemp('miauboxd-lock-test');
    addTearDown(() => dir.delete(recursive: true));
    final response = Completer<http.Response>();
    final started = Completer<void>();
    final client = MockClient((_) {
      started.complete();
      return response.future;
    });
    addTearDown(client.close);
    final update = ReleaseUpdate.fromManifest(manifest('v1.0.20'));
    Future<void> install() => AppUpdater().install(
      update,
      progress: (_) {},
      cancelled: () => false,
      transport: client,
      downloadDirectory: dir,
    );
    final first = install();
    final firstAssertion = expectLater(first, throwsFormatException);
    await started.future;
    await expectLater(install(), throwsStateError);
    response.complete(http.Response('invalid digest', 200));
    await firstAssertion;
    expect(await dir.list().isEmpty, isTrue);
  });

  test(
    'download digest rejects corruption before native installation',
    () async {
      final dir = await Directory.systemTemp.createTemp('miauboxd-update-test');
      addTearDown(() => dir.delete(recursive: true));
      final root = dir.path;
      final file = File('$root/sample.apk');
      await file.writeAsString('original');
      final digest = sha256.convert(utf8.encode('original')).toString();
      expect(await verifyApkDigest(file, digest), isTrue);
      await file.writeAsString('altered');
      expect(await verifyApkDigest(file, digest), isFalse);
      final client = MockClient((_) async => http.Response('corrupted', 200));
      addTearDown(client.close);
      final update = ReleaseUpdate.fromManifest({
        ...manifest('v1.0.20'),
        'sha256': digest,
      });
      await expectLater(
        AppUpdater().install(
          update,
          progress: (_) {},
          cancelled: () => false,
          transport: client,
          downloadDirectory: dir,
        ),
        throwsFormatException,
      );
      expect(await File('$root/miauboxd-update.apk').exists(), isFalse);
    },
  );
}

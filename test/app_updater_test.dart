import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/app_updater.dart';

void main() {
  test('version comparison is numeric', () {
    expect(compareVersions('1.0.10', '1.0.9'), greaterThan(0));
    expect(compareVersions('v1.0.2', '1.0.2'), 0);
  });
  test('release must contain exact APK and checksum assets', () {
    final data = <String, dynamic>{'tag_name': 'v1.0.20', 'assets': []};
    expect(() => ReleaseUpdate.parse(data, '1.0.19'), throwsFormatException);
    expect(ReleaseUpdate.parse(data, '1.0.20'), isNull);
    data['assets'] = [
      for (final name in ['miauboxd.apk', 'miauboxd.apk.sha256'])
        {
          'name': name,
          'browser_download_url':
              'https://github.com/claralimasilva/Miauboxd/releases/download/v1.0.20/$name',
        },
    ];
    expect(ReleaseUpdate.parse(data, '1.0.19')?.version, '1.0.20');
  });
  test('rate-limited API falls back to pinned public release assets', () async {
    final calls = <String>[];
    final client = MockClient((request) async {
      calls.add('${request.method} ${request.url}');
      if (request.url.host == 'api.github.com') {
        return http.Response('', 403);
      }
      if (request.url.path.endsWith('/latest')) {
        return http.Response(
          '',
          302,
          headers: {
            'location': '/claralimasilva/Miauboxd/releases/tag/v1.0.55',
          },
        );
      }
      expect(request.method, 'HEAD');
      expect(request.url.path, contains('/download/v1.0.55/'));
      return http.Response(
        '',
        302,
        headers: {
          'location': 'https://release-assets.githubusercontent.com/example',
        },
      );
    });
    addTearDown(client.close);
    final update = await AppUpdater().check(
      client: client,
      installedVersion: '1.0.54',
    );
    expect(update?.version, '1.0.55');
    expect(update?.apk.path, endsWith('/v1.0.55/miauboxd.apk'));
    expect(update?.checksum.path, endsWith('/v1.0.55/miauboxd.apk.sha256'));
    expect(calls, hasLength(4));
  });

  test('fallback rejects external release redirects', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.github.com') return http.Response('', 429);
      return http.Response(
        '',
        302,
        headers: {
          'location':
              'https://example.com/claralimasilva/Miauboxd/releases/tag/v1.0.55',
        },
      );
    });
    addTearDown(client.close);
    await expectLater(
      AppUpdater().check(client: client, installedVersion: '1.0.54'),
      throwsA(isA<UpdateCheckException>()),
    );
  });

  test('fallback requires both published files', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.github.com') return http.Response('', 503);
      if (request.url.path.endsWith('/latest')) {
        return http.Response(
          '',
          302,
          headers: {
            'location': '/claralimasilva/Miauboxd/releases/tag/v1.0.55',
          },
        );
      }
      return http.Response(
        '',
        request.url.path.endsWith('.sha256') ? 404 : 200,
      );
    });
    addTearDown(client.close);
    await expectLater(
      AppUpdater().check(client: client, installedVersion: '1.0.54'),
      throwsA(isA<UpdateCheckException>()),
    );
  });

  test('fallback does not offer an already installed version', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'api.github.com') return http.Response('', 503);
      expect(request.url.path, endsWith('/latest'));
      return http.Response(
        '',
        302,
        headers: {'location': '/claralimasilva/Miauboxd/releases/tag/v1.0.55'},
      );
    });
    addTearDown(client.close);
    expect(
      await AppUpdater().check(client: client, installedVersion: '1.0.55'),
      isNull,
    );
  });
}

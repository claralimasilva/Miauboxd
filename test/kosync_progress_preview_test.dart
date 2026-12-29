import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/kosync_connection.dart';
import 'package:miauboxd/kosync_progress_preview.dart';

void main() {
  const document = 'fb876fcfd0ee6104c6148babbdbf91b7';
  final config = KoSyncCredentials(
    server: Uri.parse('https://example.test/kosync/'),
    user: 'synthetic',
    key: '0123456789abcdef0123456789abcdef',
  );

  test(
    'file-mode document identity matches synthetic compatibility vector',
    () {
      final bytes = Uint8List.fromList([
        for (var i = 0; i < 5100; i++) (i * 37 + i ~/ 257) % 256,
      ]);
      expect(koSyncDocumentId(bytes), document);
      expect(
        koSyncDocumentId(Uint8List.fromList([97, 98, 99])),
        '900150983cd24fb0d6963f7d28e17f72',
      );
      expect(() => koSyncDocumentId(Uint8List(0)), throwsFormatException);
    },
  );

  test(
    'lookup uses one read-only request without an attachment or metadata',
    () async {
      var calls = 0;
      final service = KoSyncProgressPreview(
        MockClient((request) async {
          calls++;
          expect(request.method, 'GET');
          expect(request.url.path, '/kosync/syncs/progress/$document');
          expect(request.url.hasQuery, false);
          expect(request.followRedirects, false);
          expect(request.bodyBytes, isEmpty);
          expect(request.headers['x-auth-user'], 'synthetic');
          expect(request.headers['cache-control'], 'no-cache, no-store');
          return http.Response(
            jsonEncode({
              'document': document,
              'percentage': 0.74,
              'timestamp': 1780000000,
              'progress': '/body/DocFragment[2]/body/p[1]/text()[1].4',
            }),
            200,
          );
        }),
      );
      final preview = await service.fetch(config, document, fresh: true);
      expect(calls, 1);
      expect(preview.status, KoSyncPreviewStatus.found);
      expect(preview.fraction, .74);
      expect(preview.pointer, '/body/DocFragment[2]/body/p[1]/text()[1].4');
      expect(preview.updatedAt?.millisecondsSinceEpoch, 1780000000000);
    },
  );

  test('empty, unauthorized, mismatched, malformed and unsafe redirects fail closed', () async {
    final samples = [
      (200, '{}', KoSyncPreviewStatus.empty),
      (401, '{}', KoSyncPreviewStatus.account),
      (403, '{}', KoSyncPreviewStatus.account),
      (302, '', KoSyncPreviewStatus.incompatible),
      (200, '[]', KoSyncPreviewStatus.incompatible),
      (
        200,
        '{"document":"different","percentage":0.1,"timestamp":1}',
        KoSyncPreviewStatus.incompatible,
      ),
      (
        200,
        '{"document":"$document","percentage":74,"timestamp":1}',
        KoSyncPreviewStatus.incompatible,
      ),
      (
        200,
        '{"document":"$document","percentage":0.2,"timestamp":null}',
        KoSyncPreviewStatus.incompatible,
      ),
      (200, 'x' * 8300, KoSyncPreviewStatus.incompatible),
    ];
    for (final (code, body, expected) in samples) {
      final service = KoSyncProgressPreview(
        MockClient((_) async => http.Response(body, code)),
      );
      final preview = await service.fetch(config, document);
      expect(preview.status, expected);
      expect(preview.fraction, isNull);
    }
  });
  const pointer = '/body[1]/DocFragment[2]/body[1]/p[1]/text()[1].4';
  const deviceId = 'abcdef0123456789abcdef0123456789';

  test(
    'explicit PUT sends only the protocol payload and verifies receipt',
    () async {
      var calls = 0;
      final service = KoSyncProgressPush(
        MockClient((request) async {
          calls++;
          expect(request.method, 'PUT');
          expect(
            request.url.toString(),
            'https://example.test/kosync/syncs/progress',
          );
          expect(request.followRedirects, false);
          expect(request.headers['x-auth-user'], 'synthetic');
          expect(request.headers['x-auth-key'], config.key);
          expect(
            request.headers['accept'] ?? request.headers['Accept'],
            'application/vnd.koreader.v1+json',
          );
          expect(jsonDecode(request.body), {
            'document': document,
            'progress': pointer,
            'percentage': .74,
            'device': 'Miauboxd',
            'device_id': deviceId,
          });
          return http.Response(
            jsonEncode({'document': document, 'timestamp': 1780000000}),
            200,
          );
        }),
      );
      expect(
        await service.send(
          config,
          document,
          pointer: pointer,
          fraction: .74,
          deviceId: deviceId,
          stillValid: () => true,
        ),
        KoSyncPushStatus.sent,
      );
      expect(calls, 1);
    },
  );

  test(
    'push never follows redirects or silently retries an uncertain receipt',
    () async {
      for (final (code, body, expected) in [
        (302, '', KoSyncPushStatus.incompatible),
        (401, '{}', KoSyncPushStatus.account),
        (202, '{}', KoSyncPushStatus.unconfirmed),
        (503, '', KoSyncPushStatus.unconfirmed),
        (200, '{}', KoSyncPushStatus.unconfirmed),
        (200, 'x' * 8300, KoSyncPushStatus.unconfirmed),
      ]) {
        var calls = 0;
        final service = KoSyncProgressPush(
          MockClient((request) async {
            calls++;
            expect(request.followRedirects, false);
            return http.Response(body, code);
          }),
        );
        expect(
          await service.send(
            config,
            document,
            pointer: pointer,
            fraction: .4,
            deviceId: deviceId,
            stillValid: () => true,
          ),
          expected,
        );
        expect(calls, 1);
      }
    },
  );

  test(
    'invalid or stale position cannot write; approximation needs consent',
    () async {
      var calls = 0;
      final service = KoSyncProgressPush(
        MockClient((request) async {
          calls++;
          expect(jsonDecode(request.body)['progress'], '');
          return http.Response(
            jsonEncode({'document': document, 'timestamp': 1}),
            200,
          );
        }),
      );
      for (final invalid in ['', '/body/../text().0']) {
        expect(
          await service.send(
            config,
            document,
            pointer: invalid,
            fraction: .4,
            deviceId: deviceId,
            stillValid: () => true,
          ),
          KoSyncPushStatus.incompatible,
        );
      }
      expect(
        await service.send(
          config,
          document,
          pointer: pointer,
          fraction: double.nan,
          deviceId: deviceId,
          stillValid: () => true,
        ),
        KoSyncPushStatus.incompatible,
      );
      expect(
        await service.send(
          config,
          document,
          pointer: pointer,
          fraction: .4,
          deviceId: deviceId,
          stillValid: () => false,
        ),
        KoSyncPushStatus.stale,
      );
      expect(calls, 0);
      expect(
        await service.send(
          config,
          document,
          pointer: '',
          fraction: .4,
          deviceId: deviceId,
          stillValid: () => true,
          allowApproximate: true,
        ),
        KoSyncPushStatus.sent,
      );
      expect(calls, 1);
    },
  );

  group('EpubShelf confirmed send orchestration', () {
    for (final failure in [
      'remote changed',
      'credentials removed before confirm',
      'credentials changed during re-read',
      'attachment replaced before confirm',
      'attachment replaced during re-read',
    ]) {
      test('$failure prevents PUT', () async {
        var getCalls = 0;
        var putCalls = 0;
        const capturedToken = 'attachment-original';
        var attachmentToken = capturedToken;
        KoSyncCredentials? liveCredentials = config;
        http.Client openClient() => MockClient((request) async {
          if (request.method == 'GET') {
            getCalls++;
            if (getCalls == 2) {
              if (failure == 'credentials changed during re-read') {
                liveCredentials = KoSyncCredentials(
                  server: config.server,
                  user: config.user,
                  key: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
                );
              }
              if (failure == 'attachment replaced during re-read') {
                attachmentToken = 'attachment-replaced';
              }
            }
            return http.Response(
              jsonEncode({
                'document': document,
                'percentage': failure == 'remote changed' && getCalls == 2
                    ? .81
                    : .75,
                'timestamp': getCalls == 2 && failure == 'remote changed'
                    ? 1780000001
                    : 1780000000,
                'progress': pointer,
              }),
              200,
            );
          }
          putCalls++;
          return http.Response('{}', 200);
        });

        final draft = await prepareKoSyncProgressSend(
          credentials: config,
          document: document,
          pointer: pointer,
          fraction: .25,
          stillValid: () => true,
          attachmentValid: () async => attachmentToken == capturedToken,
          readCredentials: () async => liveCredentials,
          readDeviceId: () async => deviceId,
          openClient: openClient,
        );
        expect(draft, isNotNull);
        expect(getCalls, 1);
        expect(putCalls, 0);
        if (failure == 'credentials removed before confirm') {
          liveCredentials = null;
        }
        if (failure == 'attachment replaced before confirm') {
          attachmentToken = 'attachment-replaced';
        }
        expect(await draft!.submit(false), KoSyncPushStatus.stale);
        expect(putCalls, 0);
        expect(getCalls, failure.endsWith('before confirm') ? 1 : 2);
      });
    }

    for (final ambiguous in [false, true]) {
      test(
        'one confirmation produces at most one PUT (ambiguous=$ambiguous)',
        () async {
          var getCalls = 0;
          var putCalls = 0;
          http.Client openClient() => MockClient((request) async {
            if (request.method == 'GET') {
              getCalls++;
              return http.Response('{}', 200);
            }
            putCalls++;
            expect(jsonDecode(request.body)['progress'], pointer);
            return http.Response(
              ambiguous
                  ? '{}'
                  : jsonEncode({'document': document, 'timestamp': 1}),
              200,
            );
          });
          final draft = await prepareKoSyncProgressSend(
            credentials: config,
            document: document,
            pointer: pointer,
            fraction: .25,
            stillValid: () => true,
            attachmentValid: () async => true,
            readCredentials: () async => config,
            readDeviceId: () async => deviceId,
            openClient: openClient,
          );
          expect(draft, isNotNull);
          final confirmed = draft!;
          final results = await Future.wait([
            confirmed.submit(false),
            confirmed.submit(false),
          ]);
          expect(results, [
            ambiguous ? KoSyncPushStatus.unconfirmed : KoSyncPushStatus.sent,
            KoSyncPushStatus.stale,
          ]);
          expect(await confirmed.submit(false), KoSyncPushStatus.stale);
          expect(getCalls, 2);
          expect(putCalls, 1);
        },
      );
    }
  });
}

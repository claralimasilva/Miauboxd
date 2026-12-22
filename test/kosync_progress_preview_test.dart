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
      final preview = await service.fetch(config, document);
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
}

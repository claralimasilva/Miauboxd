import 'dart:convert';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cloud_digest_cache.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every palette passes AA text contrast and defines high-contrast card borders', () async {
    SharedPreferences.setMockInitialValues({});
    final app = MiauboxdApp(prefs: await SharedPreferences.getInstance());
    for (final palette in MiauPalette.values) {
      for (final brightness in Brightness.values) {
        for (final highContrast in [false, true]) {
          final theme = app.theme(
            brightness,
            palette: palette,
            highContrast: highContrast,
          );
          final colors = theme.colorScheme;
          final card = theme.cardTheme.color!;
          final label =
              '${palette.label} / $brightness / highContrast=$highContrast';

          expect(
            _contrast(colors.onSurface, theme.scaffoldBackgroundColor),
            greaterThanOrEqualTo(4.5),
            reason: '$label: text on scaffold',
          );
          expect(
            _contrast(colors.onSurface, card),
            greaterThanOrEqualTo(4.5),
            reason: '$label: text on card',
          );
          expect(
            _contrast(colors.onPrimary, colors.primary),
            greaterThanOrEqualTo(4.5),
            reason: '$label: primary button label',
          );
          expect(
            _contrast(Colors.white, Color(palette.header)),
            greaterThanOrEqualTo(4.5),
            reason: '$label: header title',
          );

          final shape = theme.cardTheme.shape as RoundedRectangleBorder;
          if (highContrast) {
            expect(
              shape.side.style,
              BorderStyle.solid,
              reason: '$label: high-contrast card border must be visible',
            );
            expect(shape.side.color, colors.outline);
          } else {
            expect(shape.side, BorderSide.none);
          }
        }
      }
    }
  });

  test(
    'resume sync with revisionCheckFirst skips full download when unchanged',
    () async {
      const uid = 'audit-user';
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': uid},
          'access_token': 'fictional-access',
          'refresh_token': 'fictional-refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      SharedPreferences.setMockInitialValues({
        cloudAutoKey: true,
        cloudLocalOwnerKey: uid,
      });
      final prefs = await SharedPreferences.getInstance();
      final entries = [
        MediaEntry(
          id: 'film-1',
          title: 'Obra exemplo',
          kind: MediaKind.film,
          status: MediaStatus.completed,
        ),
      ];
      await recordCloudSync(prefs, uid, 12, cloudPayload(entries, prefs));
      CloudDigestCache.clear();
      CloudDigestCache.calculations = 0;

      var revisionCalls = 0;
      var fullFetchCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/rest/v1/miau_backups') {
          revisionCalls++;
          return http.Response('[{"revision":12}]', 200);
        }
        if (request.url.path == '/rest/v1/rpc/miauboxd_books_backup_fetch') {
          fullFetchCalls++;
          return http.Response('[]', 200);
        }
        fail('Unexpected call: ${request.method} ${request.url}');
      });
      addTearDown(client.close);

      await automaticCloudBackup(
        entries,
        prefs,
        revisionCheckFirst: true,
        client: client,
      );
      await automaticCloudBackup(
        entries,
        prefs,
        revisionCheckFirst: true,
        client: client,
      );

      expect(revisionCalls, 2);
      expect(
        fullFetchCalls,
        0,
        reason: 'Idle resume must not download the whole library payload',
      );
      expect(
        CloudDigestCache.calculations,
        1,
        reason: 'Digest cache avoids re-encoding unchanged library state',
      );
    },
  );
}

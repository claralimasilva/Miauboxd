import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'vendor JSON preserves UTF-8 title and Portuguese text in cache',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const title = 'Departure × And × Friends';
      const synopsis = 'Uma história de coração.';
      final raw = jsonEncode({'title': title, 'synopsis': synopsis});
      final transport = MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(raw),
          200,
          headers: {'content-type': 'application/vnd.api+json'},
        ),
      );
      final client = ApiCacheClient(transport, prefs);
      addTearDown(client.close);
      final uri = Uri.https('api.tenrai.org', '/v1/anime/123456/episodes/1');
      final catalog = Catalog(client);
      for (var i = 0; i < 2; i++) {
        final result = await catalog.get(uri) as Map;
        expect(result['title'], title);
        expect(result['synopsis'], synopsis);
      }
    },
  );

  test(
    'repairs the specific multiplication-sign mojibake in old episode data',
    () {
      const title = 'Departure × And × Friends';
      expect(cleanEpisodeTitle(latin1.decode(utf8.encode(title))), title);
      expect(cleanEpisodeTitle('Departure Ã— And Ã— Friends'), title);
      expect(cleanEpisodeTitle('A história — ação'), 'A história — ação');
    },
  );

  test(
    'explicit login binds an already-protected first backup without upload',
    () async {
      const user = 'user-utf8-fixture';
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': user},
          'access_token': 'access',
          'refresh_token': 'refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      SharedPreferences.setMockInitialValues({cloudFirstBackupKey(user): true});
      final prefs = await SharedPreferences.getInstance();
      final client = MockClient(
        (_) async => throw StateError('No backup network request'),
      );
      addTearDown(client.close);
      final outcome = await preserveFirstCloudBackup(
        MiauCloud(client),
        [],
        prefs,
        user: user,
      );
      expect(outcome, FirstCloudBackup.alreadySaved);
      expect(prefs.getString(cloudLocalOwnerKey), user);
      await prefs.setString(cloudLocalOwnerKey, 'different-user');
      expect(
        await preserveFirstCloudBackup(
          MiauCloud(client),
          [],
          prefs,
          user: user,
        ),
        FirstCloudBackup.otherOwner,
      );
      expect(prefs.getString(cloudLocalOwnerKey), 'different-user');
    },
  );

  testWidgets(
    'community icon sits beside watched check and compact footer fits',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final entry = MediaEntry(
        id: 'tmdb:tv:42',
        title: 'Série de teste',
        kind: MediaKind.series,
        total: 3,
        progress: 1,
        subRatings: {'episode:1': 4},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeDetailsCard(
              entry: entry,
              number: 1,
              future: Future.value(
                const EpisodeInfo('Episódio 1', 'Teste', 'Sinopse'),
              ),
              onWatched: (_, _, _) async => true,
              onReaction: (_, _, _, _, _) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final check = find.byTooltip('Desmarcar assistido');
      final community = find.byTooltip('Avaliações da comunidade');
      expect(check, findsOneWidget);
      expect(community, findsOneWidget);
      expect(tester.getCenter(check).dy, tester.getCenter(community).dy);
      expect(
        tester.getCenter(community).dx,
        greaterThan(tester.getCenter(check).dx),
      );
      expect(find.text('Fechar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cloud_backup_panel.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_profile_view.dart';

void main() {
  testWidgets('signed-out profile offers the shared account panel', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MySocialProfileTab(
            active: true,
            entries: const [],
            prefs: prefs,
            onOpen: (_) async {},
            onSettings: () {},
            restoreAccountLibrary: (_) async => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final panel = tester.widget<CloudBackupPanel>(
      find.byType(CloudBackupPanel),
    );
    expect(panel.accountOnly, isTrue);
    expect(panel.onConnected, isNotNull);
    expect(find.text('Conta Miau e nuvem'), findsOneWidget);
    expect(find.text('Configurar perfil online'), findsNothing);
  });

  testWidgets(
    'profile keeps cached state on quick tab reactivation and clears on logout',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'owner'},
          'access_token': 'access',
          'refresh_token': 'refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var active = true;
      var requests = 0;
      late StateSetter updateTab;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) {
                updateTab = update;
                return MySocialProfileTab(
                  active: active,
                  entries: const [],
                  prefs: prefs,
                  onOpen: (_) async {},
                  onSettings: () {},
                  clientFactory: () => MockClient((request) async {
                    requests++;
                    return http.Response('[]', 200);
                  }),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      updateTab(() => active = false);
      await tester.pump();
      updateTab(() => active = true);
      await tester.pumpAndSettle();
      expect(requests, 1);
      await const FlutterSecureStorage().delete(key: MiauCloud.sessionKey);
      updateTab(() => active = false);
      await tester.pump();
      updateTab(() => active = true);
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'sync settings stay compact and expand without errors in dark mode',
    (tester) async {
      var expanded = false;
      var automatic = false;
      var syncs = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: ListView(
              children: [
                StatefulBuilder(
                  builder: (context, update) => ProfileSyncOptions(
                    expanded: expanded,
                    automatic: automatic,
                    busy: false,
                    publishing: false,
                    onToggle: () => update(() => expanded = !expanded),
                    onAutomatic: (value) => update(() => automatic = value),
                    onSync: () => syncs++,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(ErrorWidget), findsNothing);
      expect(
        tester.getSize(find.byType(ProfileSyncOptions)).height,
        lessThan(100),
      );
      expect(find.byType(SwitchListTile), findsNothing);
      await tester.tap(find.text('Sincronização da biblioteca'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(ErrorWidget), findsNothing);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(automatic, isTrue);
      await tester.tap(find.text('Sincronizar agora'));
      expect(syncs, 1);
      await tester.tap(find.text('Sincronização da biblioteca'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ProfileSyncOptions)).height,
        lessThan(100),
      );
      expect(find.byType(ErrorWidget), findsNothing);
    },
  );

  testWidgets('owner opens independent follower and following lists', (
    tester,
  ) async {
    var followers = 0;
    var following = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialProfileView(
            name: 'Miau',
            username: 'miau',
            counts: (3, 7),
            onFollowers: () => followers++,
            onFollowing: () => following++,
            headerAction: const Text('Editar perfil'),
          ),
        ),
      ),
    );
    expect(find.text('@miau'), findsOneWidget);
    expect(find.text('Prévia para visitantes'), findsNothing);
    await tester.tap(find.text('3 seguidores'));
    expect(followers, 1);
    expect(following, 0);
    await tester.tap(find.text('7 seguindo'));
    expect(followers, 1);
    expect(following, 1);
    expect(find.text('Editar perfil'), findsOneWidget);
  });

  testWidgets('visitor has readable counts and a follow action', (
    tester,
  ) async {
    var follows = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialProfileView(
            name: 'Miau',
            counts: (2, 5),
            headerAction: FilledButton(
              onPressed: () => follows++,
              child: const Text('Seguir'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2 seguidores · 5 seguindo'), findsOneWidget);
    await tester.tap(find.text('Seguir'));
    expect(follows, 1);
  });
}

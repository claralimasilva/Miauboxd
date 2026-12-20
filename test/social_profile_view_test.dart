import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/cloud_backup_panel.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_profile_view.dart';

void main() {
  testWidgets('profile separates reading status inside each group', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SocialProfileView(
              name: 'Miau',
              entries: [
                for (final status in [
                  MediaStatus.active,
                  MediaStatus.planned,
                  MediaStatus.completed,
                ])
                  MediaEntry(
                    id: 'book-${status.name}',
                    title: 'Livro ${status.name}',
                    kind: MediaKind.book,
                    status: status,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    for (final (section, label) in [
      ('Em progresso', 'Lendo'),
      ('Quero começar', 'Quero ler'),
      ('Concluído', 'Lido'),
    ]) {
      final group = find.text(section);
      await tester.ensureVisible(group);
      await tester.tap(group);
      await tester.pumpAndSettle();
      final books = find.text('$label · 1 obra');
      await tester.ensureVisible(books);
      expect(books, findsOneWidget);
      expect(find.text('Livros'), findsOneWidget);
      await tester.ensureVisible(group);
      await tester.tap(group);
      await tester.pumpAndSettle();
    }
  });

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

  for (final isPrivate in [false, true]) {
    testWidgets(
      'visitor follow and removal keep profile visible (private: $isPrivate)',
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
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(800, 1200);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        bool? status;
        var profileReads = 0;
        var countReads = 0;
        var libraryReads = 0;
        final followGate = Completer<void>();
        final removeGate = Completer<void>();
        final client = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/miauboxd_social_profiles')) {
            profileReads++;
            return http.Response(
              jsonEncode([
                {
                  'user_id': 'peer',
                  'username': 'jessy',
                  'display_name': 'Jessy',
                  'avatar': 0,
                  'biography': '',
                  'is_private': isPrivate,
                  'share_library': true,
                },
              ]),
              200,
            );
          }
          if (path.endsWith('/miauboxd_social_follows')) {
            if (request.method == 'POST') {
              await followGate.future;
              status = !isPrivate;
            } else if (request.method == 'DELETE') {
              await removeGate.future;
              status = null;
            }
            return http.Response(
              jsonEncode([
                if (status != null) {'followed_id': 'peer', 'accepted': status},
              ]),
              200,
            );
          }
          if (path.endsWith('/miauboxd_social_counts')) {
            countReads++;
            return http.Response(
              jsonEncode([
                if (!isPrivate || status == true)
                  {'followers': status == true ? 3 : 2, 'following': 5},
              ]),
              200,
            );
          }
          if (path.endsWith('/miauboxd_social_library_summary')) {
            libraryReads++;
            return http.Response('[]', 200);
          }
          throw StateError('Unexpected request: $path');
        });
        await tester.pumpWidget(
          MaterialApp(
            home: VisitorSocialProfilePage(
              profileId: 'peer',
              expectedUser: 'owner',
              clientFactory: () => client,
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (isPrivate) {
          expect(find.text('Em progresso'), findsNothing);
          expect(find.text('Lendo'), findsNothing);
          expect(find.textContaining('Biblioteca privada'), findsOneWidget);
        } else {
          expect(find.text('Em progresso'), findsOneWidget);
          expect(find.text('Quero começar'), findsOneWidget);
          expect(find.text('Concluído'), findsOneWidget);
          expect(find.text('Pausado'), findsNothing);
          expect(find.text('Abandonado'), findsNothing);
          expect(find.text('Favoritos'), findsNothing);
          await tester.ensureVisible(find.text('Mais filtros'));
          await tester.tap(find.text('Mais filtros'));
          await tester.pumpAndSettle();
          expect(find.text('Pausado'), findsOneWidget);
          expect(find.text('Abandonado'), findsOneWidget);
          expect(find.text('Favoritos'), findsOneWidget);
          for (final status in ['Pausado', 'Abandonado']) {
            final section = find.text(status);
            await tester.ensureVisible(section);
            await tester.tap(section);
            await tester.pumpAndSettle();
            await tester.ensureVisible(find.text('Livros'));
            expect(find.text('Jogos'), findsOneWidget);
            await tester.ensureVisible(section);
            await tester.tap(section);
            await tester.pumpAndSettle();
          }
          Navigator.of(tester.element(find.text('Mais filtros da biblioteca'))).pop();
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Em progresso'));
          await tester.tap(find.text('Em progresso'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Séries'));
          await tester.pumpAndSettle();
          expect(find.text('Nenhuma obra compartilhada.'), findsOneWidget);
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(profileReads, 1);
          expect(countReads, 1);
          expect(libraryReads, 1);
          await tester.tap(find.text('Em progresso'));
          await tester.pumpAndSettle();
        }
        expect(find.text('Compartilhar perfil'), findsOneWidget);
        final follow = isPrivate ? 'Solicitar para seguir' : 'Seguir';
        final following = isPrivate ? 'Solicitado' : 'Seguindo';
        await tester.tap(find.text(follow));
        await tester.pump();
        expect(find.text('Jessy'), findsOneWidget);
        expect(find.text('Biblioteca'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        followGate.complete();
        await tester.pumpAndSettle();
        expect(find.text(following), findsOneWidget);
        if (!isPrivate) {
          expect(find.text('3 seguidores · 5 seguindo'), findsOneWidget);
        }
        await tester.tap(find.text(following));
        await tester.pump();
        expect(find.text('Jessy'), findsOneWidget);
        expect(find.text('Biblioteca'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        removeGate.complete();
        await tester.pumpAndSettle();
        expect(find.text(follow), findsOneWidget);
        if (!isPrivate) {
          expect(find.text('2 seguidores · 5 seguindo'), findsOneWidget);
        }
        expect(profileReads, 1);
        expect(countReads, isPrivate ? 0 : 3);
        expect(libraryReads, isPrivate ? 0 : 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

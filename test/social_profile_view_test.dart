import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/cloud_backup_panel.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_library.dart';
import 'package:miauboxd/social_profile_view.dart';
import 'package:miauboxd/social_profiles.dart';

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
      ('Concluído', 'Lido'),
      ('Quero começar', 'Quero ler'),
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

  for (final switchesAccount in [false, true]) {
    testWidgets(
      'book cover refreshes in place without crossing accounts: $switchesAccount',
      (tester) async {
        final book = MediaEntry(
          id: 'book',
          title: 'Livro de teste',
          kind: MediaKind.book,
          status: MediaStatus.planned,
        );
        var owner = 'original';
        final preceding = List.generate(
          24,
          (i) => MediaEntry(
            id: 'preceding-$i',
            title: 'Livro anterior $i',
            kind: MediaKind.book,
            status: MediaStatus.planned,
          ),
        );
        var entries = [...preceding, book];
        const cover = 'https://example.test/book-cover.jpg';
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SocialProfileView(
                  name: 'Miau',
                  entries: entries,
                  readOwnEntries: () => entries,
                  batchOwner: () => owner,
                  onOpen: (work) async {
                    expect(work.id, book.id);
                    final navigator = tester.state<NavigatorState>(
                      find.byType(Navigator),
                    );
                    final save = await navigator.push<bool>(
                      MaterialPageRoute(
                        builder: (context) => Scaffold(
                          body: TextButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('Salvar capa de teste'),
                          ),
                        ),
                      ),
                    );
                    if (save != true) return;
                    if (switchesAccount) owner = 'another';
                    entries = [
                      ...preceding,
                      MediaEntry.fromJson({...work.toJson(), 'poster': cover}),
                    ];
                  },
                ),
              ),
            ),
          ),
        );
        final group = find.text('Quero começar');
        await tester.ensureVisible(group);
        await tester.tap(group);
        await tester.pumpAndSettle();
        final category = find.text('Quero ler · 25 obras');
        await tester.ensureVisible(category);
        await tester.tap(category);
        await tester.pumpAndSettle();
        final row = find.byKey(const ValueKey('profile-work-book'));
        final poster = find.descendant(
          of: row,
          matching: find.byType(MediaPoster),
        );
        await tester.scrollUntilVisible(row.hitTestable(), 180);
        final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
        final offset = scroll.position.pixels;
        expect(offset, greaterThan(0));
        expect(tester.widget<MediaPoster>(poster).url, '');
        await tester.tap(row);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Salvar capa de teste'));
        await tester.pumpAndSettle();
        expect(find.text('Quero ler · Livros'), findsOneWidget);
        if (switchesAccount) {
          expect(row, findsNothing);
          expect(find.text('Nenhuma obra nesta categoria.'), findsOneWidget);
        } else {
          expect(tester.widget<MediaPoster>(poster).url, cover);
          expect(scroll.position.pixels, offset);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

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
          if (path.endsWith('/miauboxd_friendship_status')) {
            return http.Response('{}', 404);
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
          expect(find.text('Pausado'), findsOneWidget);
          expect(find.text('Abandonado'), findsOneWidget);
          expect(find.text('Favoritos'), findsOneWidget);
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

  testWidgets('friendship buttons do not use legacy follows', (tester) async {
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
    var relationship = 'none';
    final requests = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/miauboxd_social_profiles')) {
        return http.Response(
          jsonEncode([
            {
              'user_id': 'peer',
              'username': 'jessy',
              'display_name': 'Jessy',
              'avatar': 0,
              'biography': '',
              'is_private': true,
              'share_library': true,
            },
          ]),
          200,
        );
      }
      if (path.endsWith('/miauboxd_friendship_status')) {
        return http.Response(
          jsonEncode([
            if (relationship != 'none')
              {'request_id': 'pair-id', 'relationship': relationship},
          ]),
          200,
        );
      }
      if (path.endsWith('/miauboxd_friendship_change')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        relationship = body['p_action'] == 'request' ? 'sent' : 'none';
        return http.Response(jsonEncode(relationship), 200);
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
    expect(find.text('Biblioteca privada.'), findsOneWidget);
    await tester.tap(find.text('Adicionar como amigo'));
    await tester.pumpAndSettle();
    expect(find.text('Pedido enviado'), findsOneWidget);
    expect(find.text('Biblioteca privada.'), findsOneWidget);
    await tester.tap(find.text('Cancelar pedido'));
    await tester.pumpAndSettle();
    expect(find.text('Adicionar como amigo'), findsOneWidget);
    expect(requests, [
      {'p_other': 'peer', 'p_action': 'request', 'p_request': null},
      {'p_other': 'peer', 'p_action': 'cancel', 'p_request': 'pair-id'},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'registered profile tab shows inline copy/share and menu at 320dp with 2x text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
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
      var requests = 0;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: MySocialProfileTab(
              active: true,
              entries: const [],
              prefs: prefs,
              onOpen: (_) async {},
              onSettings: () {},
              clientFactory: () => MockClient((request) async {
                requests++;
                return http.Response(
                  jsonEncode([
                    {
                      ...SocialProfileDraft(
                        username: 'clara',
                        displayName: 'Clara',
                        biography: 'Leitora',
                      ).toJson(create: false),
                      'user_id': 'owner',
                      'auto_sync_social': true,
                    },
                  ]),
                  200,
                );
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('@clara'), findsOneWidget);
      expect(find.byTooltip('Copiar username'), findsOneWidget);
      expect(find.byTooltip('Compartilhar perfil'), findsOneWidget);
      expect(find.text('Editar perfil'), findsOneWidget);
      expect(find.byTooltip('Opções do perfil'), findsOneWidget);

      await tester.tap(find.byTooltip('Opções do perfil'));
      await tester.pumpAndSettle();
      expect(find.text('Atualizar perfil'), findsOneWidget);
      expect(find.text('Excluir perfil online'), findsOneWidget);

      await tester.tap(find.text('Excluir perfil online'));
      await tester.pumpAndSettle();
      expect(find.text('Excluir perfil online?'), findsOneWidget);
      final deleteButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Excluir'),
      );
      final colorScheme = Theme.of(
        tester.element(find.text('Excluir perfil online?')),
      ).colorScheme;
      expect(
        deleteButton.style?.backgroundColor?.resolve({}),
        colorScheme.error,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('@clara'), findsOneWidget);
      expect(requests, greaterThanOrEqualTo(1));
    },
  );

  testWidgets(
    'confirming profile deletion revokes local consent and notifies listeners',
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
      SharedPreferences.setMockInitialValues({
        cloudLocalOwnerKey: 'owner',
        SocialLibrary.autoOwnerKey: 'owner',
        SocialLibrary.syncedLocalKey('owner'): 'synthetic-digest-owner',
      });
      final prefs = await SharedPreferences.getInstance();
      var deleted = false;
      var socialChangedCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MySocialProfileTab(
              active: true,
              entries: const [],
              prefs: prefs,
              onOpen: (_) async {},
              onSettings: () {},
              onSocialChanged: () => socialChangedCalls++,
              clientFactory: () => MockClient((request) async {
                if (request.method == 'DELETE') {
                  deleted = true;
                  return http.Response('', 204);
                }
                return http.Response(
                  jsonEncode([
                    {
                      ...SocialProfileDraft(
                        username: 'clara',
                        displayName: 'Clara',
                        biography: 'Leitora',
                      ).toJson(create: false),
                      'user_id': 'owner',
                      'auto_sync_social': true,
                    },
                  ]),
                  200,
                );
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('@clara'), findsOneWidget);
      expect(prefs.getString(SocialLibrary.autoOwnerKey), 'owner');
      expect(
        prefs.getString(SocialLibrary.syncedLocalKey('owner')),
        'synthetic-digest-owner',
      );

      await tester.tap(find.byTooltip('Opções do perfil'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Excluir perfil online'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
      await tester.pumpAndSettle();

      expect(deleted, isTrue);
      expect(socialChangedCalls, 1);
      expect(prefs.containsKey(SocialLibrary.autoOwnerKey), isFalse);
      expect(prefs.containsKey(SocialLibrary.syncedLocalKey('owner')), isFalse);
      expect(prefs.getString(cloudLocalOwnerKey), 'owner');
      expect(find.text('@clara'), findsNothing);
      expect(find.text('Perfil removido.'), findsOneWidget);
      expect(find.text('Biblioteca'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'account switch during delete dialog aborts deletion and clears stale profile',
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
      var deleted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MySocialProfileTab(
              active: true,
              entries: const [],
              prefs: prefs,
              onOpen: (_) async {},
              onSettings: () {},
              clientFactory: () => MockClient((request) async {
                if (request.method == 'DELETE') {
                  deleted = true;
                  return http.Response('', 204);
                }
                return http.Response(
                  jsonEncode([
                    {
                      ...SocialProfileDraft(
                        username: 'clara',
                        displayName: 'Clara',
                        biography: 'Leitora',
                      ).toJson(create: false),
                      'user_id': 'owner',
                      'auto_sync_social': true,
                    },
                  ]),
                  200,
                );
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('@clara'), findsOneWidget);

      await tester.tap(find.byTooltip('Opções do perfil'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Excluir perfil online'));
      await tester.pumpAndSettle();

      // Switch account while the confirmation dialog is open.
      await const FlutterSecureStorage().write(
        key: MiauCloud.sessionKey,
        value: jsonEncode({
          'user': {'id': 'other'},
          'access_token': 'other-access',
          'refresh_token': 'other-refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      );

      await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
      await tester.pumpAndSettle();

      expect(deleted, isFalse);
      expect(find.text('@clara'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

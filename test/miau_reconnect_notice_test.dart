import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cloud_backup_panel.dart';
import 'package:miauboxd/miau_oauth_client.dart';
import 'package:miauboxd/miau_reconnect_notice.dart';

class _DelayedAccountCloud extends MiauCloud {
  _DelayedAccountCloud(
    http.Client client, {
    required FlutterSecureStorage secure,
    required MiauOAuthClient oauth,
    required this.started,
    required this.release,
  }) : super(client, secure: secure, oauth: oauth);

  final Completer<void> started;
  final Completer<void> release;
  bool pauseNextRequire = false;

  @override
  Future<String> requireAccount({String? expectedUser}) async {
    if (pauseNextRequire) {
      pauseNextRequire = false;
      started.complete();
      await release.future;
    }
    return super.requireAccount(expectedUser: expectedUser);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = FlutterSecureStorage();
  const noticeKey = ValueKey('miau-legacy-reconnect-notice');
  final callback = Uri.parse('https://example.com/callback');
  final android = TargetPlatformVariant.only(TargetPlatform.android);

  String session({bool oauth = false}) => jsonEncode({
    'user': {'id': 'user-1'},
    'access_token': 'old-access',
    'refresh_token': 'old-refresh',
    'local_expiry': DateTime.now()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch,
    if (oauth) 'oauth_client_id': 'notice-client',
  });

  MiauCloud cloud(http.Client client) => MiauCloud(
    client,
    secure: secure,
    oauth: MiauOAuthClient(
      client,
      clientId: 'notice-client',
      redirectUri: callback,
      projectUrl: Uri.parse(cloudUrl),
      publishableKey: cloudKey,
    ),
  );

  Widget screen(
    MiauReconnectNoticeSession scope, {
    Key? key,
    bool visible = true,
    MiauCloud Function(http.Client)? create,
    Future<bool> Function(BuildContext, MiauCloud)? reconnect,
    VoidCallback? onConnected,
    Brightness brightness = Brightness.light,
  }) => MaterialApp(
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFC0447B),
        brightness: brightness,
      ),
      useMaterial3: true,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.4)),
      child: child!,
    ),
    home: Scaffold(
      body: Column(
        children: [
          MiauLegacyReconnectNotice(
            key: key,
            session: scope,
            visible: visible,
            createCloud: create ?? cloud,
            reconnect: reconnect,
            onConnected: onConnected ?? () {},
          ),
          const Expanded(child: Center(child: Text('Minha biblioteca'))),
        ],
      ),
    ),
  );

  setUp(() {
    cloudOperationBusy = false;
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'delayed local display snapshot cannot overwrite a completed action',
    () async {
      final gate = MiauAccountViewRefresh();
      final delayed = Completer<Map<String, dynamic>?>();
      final fresh = {'session': 'verified-oauth'};
      var actionView = <String, dynamic>{'session': 'legacy'};
      var applied = 0;
      final pending = gate.run(
        readSnapshot: () => delayed.future,
        canApply: () => true,
        apply: (snapshot) {
          applied++;
          actionView = snapshot!;
        },
      );
      // A new action invalidates the delayed read even if it completes before
      // the old secure-storage reply and the display is idle again.
      gate.invalidate();
      actionView = fresh;
      delayed.complete({'session': 'stale-legacy'});
      await pending;
      expect(actionView, fresh);
      expect(applied, 0);

      final snapshot = {'session': 'latest-oauth'};
      await gate.run(
        readSnapshot: () async => snapshot,
        canApply: () => true,
        apply: (result) {
          applied++;
          actionView = result!;
        },
      );
      expect(actionView, snapshot);
      expect(applied, 1);
    },
  );

  test(
    'newer snapshot and busy guard reject late or ineligible refreshes',
    () async {
      final gate = MiauAccountViewRefresh();
      final delayed = Completer<Map<String, dynamic>?>();
      final values = <String>[];
      final pending = gate.run(
        readSnapshot: () => delayed.future,
        canApply: () => true,
        apply: (snapshot) => values.add(snapshot!['session'] as String),
      );
      await gate.run(
        readSnapshot: () async => {'session': 'new'},
        canApply: () => true,
        apply: (snapshot) => values.add(snapshot!['session'] as String),
      );
      delayed.complete({'session': 'old'});
      await pending;
      await gate.run(
        readSnapshot: () async => {'session': 'busy'},
        canApply: () => false,
        apply: (snapshot) => values.add(snapshot!['session'] as String),
      );
      expect(values, ['new']);
    },
  );

  testWidgets(
    'notice is inline, no automatic login, and Depois lasts one app session',
    (tester) async {
      await secure.write(key: MiauCloud.sessionKey, value: session());
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scope = MiauReconnectNoticeSession();
      var opens = 0;
      Future<bool> reconnect(BuildContext _, MiauCloud _) async {
        opens++;
        return false;
      }

      await tester.pumpWidget(
        screen(scope, reconnect: reconnect, brightness: Brightness.dark),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(noticeKey), findsOneWidget);
      expect(find.text('Minha biblioteca').hitTestable(), findsOneWidget);
      expect(find.text('Reconectar').hitTestable(), findsOneWidget);
      expect(find.text('Depois').hitTestable(), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(opens, 0);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        screen(scope, visible: false, reconnect: reconnect),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(noticeKey), findsNothing);
      await tester.pumpWidget(screen(scope, reconnect: reconnect));
      await tester.pumpAndSettle();
      expect(find.byKey(noticeKey), findsOneWidget);

      await tester.tap(find.text('Depois'));
      await tester.pumpAndSettle();
      expect(find.byKey(noticeKey), findsNothing);
      await tester.pumpWidget(
        screen(scope, key: const ValueKey('new-library'), reconnect: reconnect),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(noticeKey), findsNothing);
      expect(opens, 0);

      await tester.pumpWidget(
        screen(
          MiauReconnectNoticeSession(),
          key: const ValueKey('new-process'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(noticeKey), findsOneWidget);
    },
    variant: android,
  );

  testWidgets('visitors and valid OAuth sessions receive no invitation', (
    tester,
  ) async {
    final visitor = MiauReconnectNoticeSession();
    await tester.pumpWidget(screen(visitor));
    await tester.pumpAndSettle();
    expect(find.byKey(noticeKey), findsNothing);
    expect(visitor.offered, isFalse);

    await secure.write(key: MiauCloud.sessionKey, value: session(oauth: true));
    final authenticated = MiauReconnectNoticeSession();
    await tester.pumpWidget(
      screen(authenticated, key: const ValueKey('oauth')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(noticeKey), findsNothing);
    expect(authenticated.offered, isFalse);
  }, variant: android);

  testWidgets(
    'legacy notice cannot interrupt a sync and keeps the library on failure',
    (tester) async {
      final original = session();
      await secure.write(key: MiauCloud.sessionKey, value: original);
      final scope = MiauReconnectNoticeSession();
      var attempts = 0;
      await tester.pumpWidget(
        screen(
          scope,
          reconnect: (_, _) async {
            attempts++;
            throw const CloudFailure('Synthetic failure.');
          },
        ),
      );
      await tester.pumpAndSettle();
      cloudOperationBusy = true;
      await tester.tap(find.text('Reconectar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sincronização em andamento'), findsOneWidget);
      expect(attempts, 0);

      cloudOperationBusy = false;
      await tester.tap(find.text('Reconectar'));
      await tester.pumpAndSettle();
      expect(attempts, 1);
      expect(
        find.textContaining('Não foi possível reconectar'),
        findsOneWidget,
      );
      expect(find.text('Minha biblioteca').hitTestable(), findsOneWidget);
      expect(await secure.read(key: MiauCloud.sessionKey), original);
      expect(cloudOperationBusy, isFalse);
    },
    variant: android,
  );

  testWidgets(
    'one explicit successful reconnection hides the notice permanently for valid OAuth',
    (tester) async {
      await secure.write(key: MiauCloud.sessionKey, value: session());
      final transport = MockClient((request) async {
        expect(request.url.path, startsWith('/auth/v1/oauth/'));
        return request.method == 'POST'
            ? http.Response(
                jsonEncode({
                  'access_token': 'new-access',
                  'refresh_token': 'new-refresh',
                  'expires_in': 3600,
                  'token_type': 'bearer',
                }),
                200,
              )
            : http.Response(
                jsonEncode({
                  'sub': 'user-1',
                  'email': 'test@example.com',
                  'email_verified': true,
                }),
                200,
              );
      });
      addTearDown(transport.close);
      MiauCloud create(http.Client _) => cloud(transport);
      var calls = 0;
      var connected = 0;
      await tester.pumpWidget(
        screen(
          MiauReconnectNoticeSession(),
          create: create,
          onConnected: () => connected++,
          reconnect: (_, existing) async {
            calls++;
            final start = await existing.beginOAuth(reconnectUser: 'user-1');
            return existing.completeOAuth(
              callback.replace(
                queryParameters: {
                  'code': 'fixture-code',
                  'state': start.queryParameters['state']!,
                },
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.tap(find.text('Reconectar'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(connected, 1);
      expect(find.byKey(noticeKey), findsNothing);
      expect(find.textContaining('Conta Miau reconectada'), findsOneWidget);
      final persisted =
          jsonDecode((await secure.read(key: MiauCloud.sessionKey))!) as Map;
      expect(persisted['oauth_client_id'], 'notice-client');

      await tester.pumpWidget(
        screen(
          MiauReconnectNoticeSession(),
          key: const ValueKey('new-process'),
          create: create,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(noticeKey), findsNothing);
    },
    variant: android,
  );

  testWidgets(
    'account revision change during final verification does not report success',
    (tester) async {
      await secure.write(key: MiauCloud.sessionKey, value: session());
      final started = Completer<void>();
      final release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final transport = MockClient((request) async {
        expect(request.url.path, startsWith('/auth/v1/oauth/'));
        return request.method == 'POST'
            ? http.Response(
                jsonEncode({
                  'access_token': 'new-access',
                  'refresh_token': 'new-refresh',
                  'expires_in': 3600,
                  'token_type': 'bearer',
                }),
                200,
              )
            : http.Response(
                jsonEncode({
                  'sub': 'user-1',
                  'email': 'test@example.com',
                  'email_verified': true,
                }),
                200,
              );
      });
      addTearDown(transport.close);
      MiauCloud create(http.Client _) => _DelayedAccountCloud(
        transport,
        secure: secure,
        oauth: MiauOAuthClient(
          transport,
          clientId: 'notice-client',
          redirectUri: callback,
          projectUrl: Uri.parse(cloudUrl),
          publishableKey: cloudKey,
        ),
        started: started,
        release: release,
      );
      var connected = 0;
      await tester.pumpWidget(
        screen(
          MiauReconnectNoticeSession(),
          create: create,
          onConnected: () => connected++,
          reconnect: (_, existing) async {
            final start = await existing.beginOAuth(reconnectUser: 'user-1');
            final ok = await existing.completeOAuth(
              callback.replace(
                queryParameters: {
                  'code': 'fixture-code',
                  'state': start.queryParameters['state']!,
                },
              ),
            );
            (existing as _DelayedAccountCloud).pauseNextRequire = true;
            return ok;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reconectar'));
      for (var i = 0; i < 8 && !started.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(started.isCompleted, isTrue);
      MiauCloud.localAccountRevision.value++;
      release.complete();
      await tester.pumpAndSettle();
      expect(connected, 0);
      expect(find.textContaining('Conta Miau reconectada'), findsNothing);
      expect(cloudOperationBusy, isFalse);
    },
    variant: android,
  );
}

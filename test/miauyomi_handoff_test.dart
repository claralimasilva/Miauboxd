import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miauyomi_handoff.dart';

MediaEntry comic({
  String title = ' Obra Fictícia ',
  List<String> ext = const [],
}) => MediaEntry(
  id: 'local:1',
  kind: MediaKind.book,
  title: title,
  platforms: const ['Quadrinhos'],
  externalIds: ext,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/miauyomi');
  const title = (kind: MiauyomiSearchKind.title, value: 'Obra & 漫畫');
  const id = (kind: MiauyomiSearchKind.id, value: 'mal:manga:42');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('consulta de presença só aceita o resultado autorizado', () async {
    final calls = <MethodCall>[];
    Object? response = 'unique';
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return response;
    });
    expect(
      await queryMiauyomiPresence(channel, title),
      MiauyomiPresence.unique,
    );
    expect(calls.single.method, miauyomiPresenceMethod);
    expect(calls.single.arguments, {'kind': 'title', 'value': title.value});
    for (final unavailable in [
      null,
      true,
      'not_found',
      {'result': 'unique'},
    ]) {
      response = unavailable;
      expect(
        await queryMiauyomiPresence(channel, title),
        MiauyomiPresence.unavailable,
      );
    }
    response = 'absent_or_ambiguous';
    expect(
      await queryMiauyomiPresence(channel, id),
      MiauyomiPresence.absentOrAmbiguous,
    );
    final count = calls.length;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(
      await queryMiauyomiPresence(channel, title),
      MiauyomiPresence.unavailable,
    );
    expect(calls, hasLength(count));
  });

  testWidgets('vínculo exato abre sem pesquisar título ou catálogo', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final owner = ValueNotifier<int>(0);
    const link = '11111111-1111-4111-8111-111111111111';
    const token = '22222222-2222-4222-8222-222222222222';
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        miauyomiPresenceMethod => 'absent_or_ambiguous',
        miauyomiLinkedOpenMethod => {'result': 'ready', 'token': token},
        miauyomiHandoffMethod => 'dispatched',
        _ => throw StateError('Unexpected method'),
      };
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiauyomiHandoffButton(
            request: title,
            workIdentity: 'saved-edition',
            channel: channel,
            accountRevision: owner,
            lookupLinked: (current) async => current() ? link : null,
            linkedScopeCurrent: () => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('miauyomi-handoff')));
    await tester.pumpAndSettle();
    expect(
      calls
          .where((call) => call.method == miauyomiLinkedOpenMethod)
          .single
          .arguments,
      {'link': link},
    );
    expect(
      calls
          .where((call) => call.method == miauyomiHandoffMethod)
          .single
          .arguments,
      {'action': 'open_link', 'kind': 'open', 'value': token},
    );
    expect(find.text('Procurar'), findsNothing);
  });

  testWidgets(
    'ausência confirmada oferece busca explícita; indisponibilidade não envia título',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final owner = ValueNotifier<int>(0);
      const link = '11111111-1111-4111-8111-111111111111';
      Object? reply = {'result': 'absent_or_ambiguous'};
      final dispatches = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == miauyomiPresenceMethod) return 'absent_or_ambiguous';
        if (call.method == miauyomiLinkedOpenMethod) return reply;
        if (call.method == miauyomiHandoffMethod) {
          dispatches.add(call.arguments);
        }
        return 'dispatched';
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiauyomiHandoffButton(
              request: title,
              workIdentity: 'saved-edition',
              channel: channel,
              accountRevision: owner,
              lookupLinked: (current) async => current() ? link : null,
              linkedScopeCurrent: () => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('miauyomi-handoff')));
      await tester.pumpAndSettle();
      expect(dispatches, isEmpty);
      await tester.tap(find.text('Procurar'));
      await tester.pumpAndSettle();
      expect(dispatches.single, {
        'action': 'search',
        'kind': 'title',
        'value': title.value,
      });
      reply = {'result': 'unavailable'};
      await tester.tap(find.byKey(const ValueKey('miauyomi-handoff')));
      await tester.pumpAndSettle();
      expect(dispatches, hasLength(1));
      expect(find.text('Não foi possível abrir o Miauyomi'), findsOneWidget);
    },
  );

  testWidgets('troca de conta impede despacho de capability atrasada', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final owner = ValueNotifier<int>(0);
    const link = '11111111-1111-4111-8111-111111111111';
    const token = '22222222-2222-4222-8222-222222222222';
    final prepared = Completer<Object?>();
    var dispatches = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == miauyomiPresenceMethod) return 'unique';
      if (call.method == miauyomiLinkedOpenMethod) return prepared.future;
      if (call.method == miauyomiHandoffMethod) dispatches++;
      return 'dispatched';
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiauyomiHandoffButton(
            request: title,
            workIdentity: 'saved-edition',
            channel: channel,
            accountRevision: owner,
            lookupLinked: (current) async => current() ? link : null,
            linkedScopeCurrent: () => true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('miauyomi-handoff')));
    await tester.pump();
    owner.value++;
    prepared.complete({'result': 'ready', 'token': token});
    await tester.pumpAndSettle();
    expect(dispatches, 0);
  });

  for (final invalidation in ['lifecycle', 'scope']) {
    testWidgets('capability atrasada não abre após invalidar $invalidation', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final owner = ValueNotifier<int>(0);
      const link = '11111111-1111-4111-8111-111111111111';
      const token = '22222222-2222-4222-8222-222222222222';
      final prepared = Completer<Object?>();
      var scopeLive = true;
      var prepares = 0;
      var dispatches = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == miauyomiPresenceMethod) return 'unique';
        if (call.method == miauyomiLinkedOpenMethod) {
          prepares++;
          return prepared.future;
        }
        if (call.method == miauyomiHandoffMethod) dispatches++;
        return 'dispatched';
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MiauyomiHandoffButton(
              request: title,
              workIdentity: 'saved-edition',
              channel: channel,
              accountRevision: owner,
              lookupLinked: (current) async => current() ? link : null,
              linkedScopeCurrent: () => scopeLive,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('miauyomi-handoff')));
      await tester.pump();
      expect(prepares, 1);
      if (invalidation == 'lifecycle') {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      } else {
        // Parent's entry/panel scope can change before a widget rebuild.
        scopeLive = false;
      }
      prepared.complete({'result': 'ready', 'token': token});
      await tester.pumpAndSettle();
      expect(dispatches, 0);
    });
  }

  testWidgets('prova atrasada não muda outra ficha ou outra conta', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final owner = ValueNotifier<int>(0);
    final requests = <Completer<Object?>>[];
    messenger.setMockMethodCallHandler(channel, (call) {
      expect(call.method, miauyomiPresenceMethod);
      final answer = Completer<Object?>();
      requests.add(answer);
      return answer.future;
    });
    Widget screen(MiauyomiHandoff request, String identity) => MaterialApp(
      home: Scaffold(
        body: MiauyomiHandoffButton(
          request: request,
          workIdentity: identity,
          channel: channel,
          accountRevision: owner,
        ),
      ),
    );
    await tester.pumpWidget(screen(title, 'old'));
    await tester.pump();
    expect(requests, hasLength(1));
    expect(find.text(miauyomiButtonLabel), findsOneWidget);
    await tester.pumpWidget(screen(id, 'new'));
    await tester.pump();
    expect(requests, hasLength(2));
    requests.first.complete('unique');
    await tester.pumpAndSettle();
    expect(find.text(miauyomiOpenButtonLabel), findsNothing);
    requests.last.complete('unique');
    // Completion of the asynchronous platform reply schedules a new frame.
    // Wait for both the reply and that frame rather than a single pump.
    await tester.pumpAndSettle();
    expect(find.text(miauyomiOpenButtonLabel), findsOneWidget);
    await tester.pumpWidget(screen(id, 'new'));
    await tester.pump();
    expect(requests, hasLength(2));
    owner.value++;
    await tester.pump();
    expect(find.text(miauyomiButtonLabel), findsOneWidget);
    expect(find.text(miauyomiOpenButtonLabel), findsNothing);
    expect(requests, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
    owner.dispose();
  });

  for (final covered in [false, true]) {
    testWidgets('confirmação antiga não abre Miauyomi (covered=$covered)', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final owner = ValueNotifier<int>(0);
      final nested = GlobalKey<NavigatorState>();
      final launches = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == miauyomiPresenceMethod) return 'unique';
        launches.add(call);
        return 'dispatched';
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: nested,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: MiauyomiHandoffButton(
                  request: title,
                  workIdentity: 'saved',
                  channel: channel,
                  accountRevision: owner,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(miauyomiOpenButtonLabel));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, 'Abrir');
      expect(confirm, findsOneWidget);
      if (covered) {
        // The confirmation belongs to the root navigator. Cover its originating
        // details route in the nested navigator before accepting it.
        unawaited(
          nested.currentState!.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Outra tela')),
            ),
          ),
        );
        await tester.pumpAndSettle();
      } else {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
      }
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(launches, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      owner.dispose();
    });
  }

  test('sem rota nativa não simula busca', () async {
    expect(await launchMiauyomi(channel, title, confirmed: true), isFalse);
  });

  test('envia somente ação de busca e valor confirmado', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    expect(await launchMiauyomi(channel, title, confirmed: false), isFalse);
    expect(calls, isEmpty);
    expect(await launchMiauyomi(channel, title, confirmed: true), isTrue);
    expect(await launchMiauyomi(channel, id, confirmed: true), isTrue);
    expect(calls.map((call) => call.method), [
      miauyomiHandoffMethod,
      miauyomiHandoffMethod,
    ]);
    expect(calls.map((call) => call.arguments), [
      {'action': 'search', 'kind': 'title', 'value': title.value},
      {'action': 'search', 'kind': 'id', 'value': id.value},
    ]);
  });

  test('retorno nativo indisponível e erro não simulam sucesso', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    expect(await launchMiauyomi(channel, id, confirmed: true), isFalse);
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'UNAVAILABLE');
    });
    expect(await launchMiauyomi(channel, id, confirmed: true), isFalse);
  });

  test('desktop e iOS não oferecem ou enviam busca', () async {
    var sent = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      sent++;
      return true;
    });
    for (final platform in [
      TargetPlatform.iOS,
      TargetPlatform.linux,
      TargetPlatform.windows,
      TargetPlatform.macOS,
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(miauyomiAndroidAvailable, isFalse);
      expect(await launchMiauyomi(channel, id, confirmed: true), isFalse);
    }
    expect(sent, 0);
  });

  test('a busca usa o nome mesmo com ID público único', () {
    expect(miauyomiButtonLabel, 'Procurar no Miauyomi');
    expect(miauyomiHandoffFor(comic(ext: ['mal:manga:42'])), (
      kind: MiauyomiSearchKind.title,
      value: 'Obra Fictícia',
    ));
    expect(miauyomiHandoffFor(comic(ext: ['mal:manga:42', 'kitsu:manga:42'])), (
      kind: MiauyomiSearchKind.title,
      value: 'Obra Fictícia',
    ));
    expect(miauyomiHandoffFor(comic()), (
      kind: MiauyomiSearchKind.title,
      value: 'Obra Fictícia',
    ));
    expect(
      miauyomiHandoffFor(
        MediaEntry(id: 'x', kind: MediaKind.game, title: 'Jogo'),
      ),
      isNull,
    );
  });

  test('títulos inválidos e IDs não qualificados são recusados', () async {
    expect(miauyomiHandoffFor(comic(title: '')), isNull);
    expect(miauyomiHandoffFor(comic(title: 'A\nB')), isNull);
    final invalidId = (kind: MiauyomiSearchKind.id, value: 'mal:anime:42');
    expect(await launchMiauyomi(channel, invalidId, confirmed: true), isFalse);
  });

  testWidgets('confirmar ou cancelar mostra exatamente o valor a enviar', (
    tester,
  ) async {
    var confirmed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              confirmed = await confirmMiauyomiSearch(context, title);
            },
            child: const Text('Busca'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Busca'));
    await tester.pumpAndSettle();
    expect(find.textContaining(title.value), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(confirmed, isFalse);
    await tester.tap(find.text('Busca'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Procurar'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
  });
  test(
    'retornos nativos distinguem ausência, atualização e assinatura',
    () async {
      for (final item in {
        'not_found': MiauyomiDispatchResult.notFound,
        'update_required': MiauyomiDispatchResult.updateRequired,
        'untrusted': MiauyomiDispatchResult.untrusted,
        'route_unavailable': MiauyomiDispatchResult.routeUnavailable,
        'launch_failed': MiauyomiDispatchResult.launchFailed,
        'dispatched': MiauyomiDispatchResult.dispatched,
      }.entries) {
        messenger.setMockMethodCallHandler(channel, (_) async => item.key);
        expect(
          await dispatchMiauyomi(channel, title, confirmed: true),
          item.value,
        );
      }
    },
  );

  testWidgets(
    'download oficial exige clique e não aparece em assinatura divergente',
    (tester) async {
      final opened = <Uri>[];
      MiauyomiDispatchResult status = MiauyomiDispatchResult.notFound;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMiauyomiDispatchFailure(
                context,
                status,
                openDownload: (uri) async {
                  opened.add(uri);
                  return true;
                },
              ),
              child: const Text('Falha'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Falha'));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(find.text('Baixar Miauyomi'), findsOneWidget);
      await tester.tap(find.text('Baixar Miauyomi'));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse(miauyomiOfficialDownload)]);
      expect(opened.single.query, isEmpty);
      status = MiauyomiDispatchResult.updateRequired;
      await tester.tap(find.text('Falha'));
      await tester.pumpAndSettle();
      expect(find.text('Atualizar Miauyomi'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      status = MiauyomiDispatchResult.untrusted;
      await tester.tap(find.text('Falha'));
      await tester.pumpAndSettle();
      expect(find.text('Baixar Miauyomi'), findsNothing);
      expect(find.text('Atualizar Miauyomi'), findsNothing);
      expect(find.textContaining('assinatura oficial'), findsOneWidget);
      expect(opened, hasLength(1));
    },
  );
}

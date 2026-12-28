// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart' show EntryDialog;
import 'package:miauboxd/miauyomi_chapter_history_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final width in [360.0, 1100.0]) {
    testWidgets('busca do quadrinho fica junto das ações de leitura a $width', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('com.clara.miauboxd/app');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final presenceCalls = <MethodCall>[];
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'checkMiauyomiPresence') {
          presenceCalls.add(call);
          return width == 360 ? 'unique' : 'absent_or_ambiguous';
        }
        if (call.method == 'openMiauyomi') {
          calls.add(call);
          return 'update_required';
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.binding.setSurfaceSize(Size(width, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.book,
              entry: MediaEntry(
                id: 'comic-test',
                kind: MediaKind.book,
                title: 'Quadrinho de teste',
                synopsis: 'Sinopse comprida que não deve esconder o monitor.',
                platforms: const ['Quadrinhos'],
                externalIds: const ['mal:manga:42'],
              ),
              isSaved: true,
              miauyomiChapters: const MiauyomiMonitorSummary(
                monitoring: MiauyomiMonitoring.disabled,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final group = find.byKey(const ValueKey('entry-comic-reading-actions'));
      final search = find.byKey(const ValueKey('miauyomi-handoff'));
      final attach = find.text('Anexar ebook');
      final monitor = find.byKey(const ValueKey('miauyomi-monitor-summary'));
      expect(group, findsOneWidget);
      expect(monitor, findsOneWidget);
      expect(find.text('Ativar'), findsOneWidget);
      expect(find.text('Monitoramento pelo Miauyomi'), findsOneWidget);
      expect(search, findsOneWidget);
      expect(presenceCalls, hasLength(1));
      expect(presenceCalls.single.arguments, {
        'kind': 'title',
        'value': 'Quadrinho de teste',
      });
      expect(
        find.text(width == 360 ? 'Abrir no Miauyomi' : 'Procurar no Miauyomi'),
        findsOneWidget,
      );
      expect(attach, findsOneWidget);
      expect(find.descendant(of: group, matching: search), findsOneWidget);
      expect(find.descendant(of: group, matching: attach), findsOneWidget);
      expect(find.text('Anexar ZIP/CBZ'), findsNothing);
      await tester.ensureVisible(group);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(group);
      final monitorBounds = tester.getRect(monitor);
      expect(bounds.width, lessThanOrEqualTo(width));
      expect(monitorBounds.top, greaterThanOrEqualTo(bounds.bottom - .01));
      if (width == 360) {
        final synopsis = tester.getRect(find.text('Sinopse'));
        expect(monitorBounds.bottom, lessThanOrEqualTo(synopsis.top));
      }
      for (final action in [search, attach]) {
        final rect = tester.getRect(action);
        expect(rect.left, greaterThanOrEqualTo(bounds.left - .01));
        expect(rect.right, lessThanOrEqualTo(bounds.right + .01));
      }
      expect(tester.takeException(), isNull);
      if (width == 360) {
        // Exercise the relocated action, not just its position in the tree.
        expect(presenceCalls, hasLength(1));
        await tester.ensureVisible(search);
        await tester.tap(search);
        await tester.pumpAndSettle();
        expect(calls, isEmpty);
        expect(find.textContaining('Quadrinho de teste'), findsWidgets);
        await tester.tap(find.text('Abrir'));
        await tester.pumpAndSettle();
        expect(calls.single.arguments, {
          'action': 'search',
          'kind': 'title',
          'value': 'Quadrinho de teste',
        });
        expect(find.text('Não foi possível abrir o Miauyomi'), findsOneWidget);
        expect(find.text('Atualizar Miauyomi'), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets(
    'monitor compacto mostra ações, espera e reconexão em tela estreita',
    (tester) async {
      var toggles = 0;
      var refreshes = 0;
      Widget page({
        MiauyomiMonitoring? state,
        MiauyomiMonitorIssue? issue,
        bool busy = false,
      }) => MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 250,
              child: MiauyomiMonitorSummary(
                monitoring: state,
                issue: issue,
                busy: busy,
                onToggle: () => toggles++,
                onRefresh: () => refreshes++,
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(page(state: MiauyomiMonitoring.disabled));
      await tester.tap(find.text('Ativar'));
      expect(toggles, 1);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        page(state: MiauyomiMonitoring.disabled, busy: true),
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Ativar'))
            .onPressed,
        isNull,
      );
      expect(find.text('Atualizando monitoramento…'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      await tester.pumpWidget(page(state: MiauyomiMonitoring.pending));
      await tester.pumpAndSettle();
      expect(find.text('Aguardando vínculo'), findsOneWidget);
      expect(
        find.text('Confirme o vínculo desta obra no Miauyomi.'),
        findsOneWidget,
      );
      expect(find.text('Desativar'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(page(issue: MiauyomiMonitorIssue.legacySession));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Reconecte a Conta Miau para ativar.'),
        findsOneWidget,
      );
      expect(find.textContaining('Reconectar Conta Miau.'), findsOneWidget);
      expect(find.text('Ativar'), findsNothing);
      await tester.tap(find.text('Atualizar estado'));
      expect(refreshes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('estado confirmado não depende da consulta de capítulos', (
    tester,
  ) async {
    var monitoring = MiauyomiMonitoring.disabled;
    var failStatus = false;
    var historyQueries = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiauyomiChapterHistoryPanel(
            entry: MediaEntry(
              id: 'comic',
              incarnationId: '30000000-0000-4000-8000-000000000042',
              kind: MediaKind.book,
              title: 'Quadrinho de teste',
              platforms: const ['Mangá'],
            ),
            ownerId: 'owner',
            current: () => true,
            loadMonitoring:
                ({
                  required MediaEntry entry,
                  required String ownerId,
                  required bool Function() current,
                  bool? enabled,
                  String? expectedRevision,
                }) async {
                  if (failStatus) throw MiauyomiMonitorIssue.connection;
                  return MiauyomiMonitoringStatus(monitoring, 'a' * 64);
                },
            loadHistory:
                ({
                  required MediaEntry entry,
                  required String ownerId,
                  required bool Function() current,
                }) async {
                  historyQueries++;
                  throw StateError('Consulta sintética indisponível');
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ativar'), findsOneWidget);
    expect(historyQueries, 0);

    monitoring = MiauyomiMonitoring.pending;
    final refresh = find.byTooltip('Atualizar monitoramento');
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('Aguardando vínculo'), findsOneWidget);
    expect(historyQueries, 0);

    monitoring = MiauyomiMonitoring.linked;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(historyQueries, 1);
    expect(find.text('Ativo'), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Desativar'))
          .onPressed,
      isNotNull,
    );
    expect(
      find.textContaining('Não foi possível consultar os capítulos'),
      findsOneWidget,
    );

    failStatus = true;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(historyQueries, 1);
    expect(find.text('Desativar'), findsNothing);
    expect(find.textContaining('Confira sua conexão'), findsOneWidget);
  });

  testWidgets('livro textual mantém sua ação de ebook sem busca Miauyomi', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntryDialog(
            kind: MediaKind.book,
            entry: MediaEntry(
              id: 'textual',
              kind: MediaKind.book,
              title: 'Livro de teste',
            ),
            isSaved: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Anexar ebook'), findsOneWidget);
    expect(find.byKey(const ValueKey('miauyomi-handoff')), findsNothing);
    expect(
      find.byKey(const ValueKey('miauyomi-monitor-summary')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('entry-comic-reading-actions')),
      findsNothing,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

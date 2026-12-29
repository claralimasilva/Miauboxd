// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart' show EntryDialog;
import 'package:miauboxd/miauyomi_chapter_history.dart';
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
      expect(
        find.text('Monitoramento pelo Miauyomi [BETA]'),
        findsOneWidget,
      );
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

  testWidgets(
    'gaveta Capítulos exibe lidos, pendentes, progresso, filtros e recarrega em revisão 409 (320 dp texto 2x)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final entry = MediaEntry(
        id: 'comic',
        incarnationId: '30000000-0000-4000-8000-000000000042',
        kind: MediaKind.book,
        title: 'Quadrinho de teste',
        platforms: const ['Mangá'],
      );
      var revision = 1;
      final calls = <(int?, int)>[];

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MiauyomiChapterHistoryPanel(
                entry: entry,
                ownerId: 'owner',
                current: () => true,
                loadMonitoring:
                    ({
                      required MediaEntry entry,
                      required String ownerId,
                      required bool Function() current,
                      bool? enabled,
                      String? expectedRevision,
                    }) async => MiauyomiMonitoringStatus(
                      MiauyomiMonitoring.linked,
                      'a' * 64,
                    ),
                loadChapters:
                    ({
                      required MediaEntry entry,
                      required String ownerId,
                      required bool Function() current,
                      int? expectedRevision,
                      int offset = 0,
                      int limit = 100,
                    }) async {
                      calls.add((expectedRevision, offset));
                      if (expectedRevision != null &&
                          expectedRevision != revision) {
                        throw const MiauyomiCatalogRevisionConflict();
                      }
                      if (revision == 1) {
                        return MiauyomiChaptersPage.parse(
                          {
                            'record_id': entry.id,
                            'incarnation_id': entry.incarnationId,
                            'link_id': '30000000-0000-4000-8000-000000000001',
                            'link_active': true,
                            'catalog_revision': 1,
                            'updated_at': '2026-12-28T12:00:00Z',
                            'offset': 0,
                            'has_more': true,
                            'next_offset': 3,
                            'progress': {
                              'total_chapters': 4,
                              'read_chapters': 2,
                              'unread_chapters': 2,
                              'max_chapter_number': 2.5,
                              'latest_chapter_label': 'Abertura',
                              'extra_read_count': 0,
                            },
                            'chapters': [
                              {
                                'position': 0,
                                'chapter_key': '1' * 64,
                                'chapter_label': 'Capítulo 1',
                                'chapter_number': 1,
                                'is_read': true,
                                'read_source': 'imported',
                                'recorded_at': null,
                              },
                              {
                                'position': 1,
                                'chapter_key': '2' * 64,
                                'chapter_label': 'Abertura',
                                'chapter_number': 2.5,
                                'is_read': true,
                                'read_source': 'event',
                                'recorded_at': '2026-12-28T12:30:00Z',
                              },
                              {
                                'position': 2,
                                'chapter_key': '3' * 64,
                                'chapter_label': 'Extra sem número',
                                'chapter_number': null,
                                'is_read': false,
                                'read_source': 'unread',
                                'recorded_at': null,
                              },
                            ],
                          },
                          ownerId: ownerId,
                          entry: entry,
                        );
                      }
                      return MiauyomiChaptersPage.parse(
                        {
                          'record_id': entry.id,
                          'incarnation_id': entry.incarnationId,
                          'link_id': '30000000-0000-4000-8000-000000000001',
                          'link_active': true,
                          'catalog_revision': 2,
                          'updated_at': '2026-12-28T13:00:00Z',
                          'offset': 0,
                          'has_more': false,
                          'next_offset': null,
                          'progress': {
                            'total_chapters': 4,
                            'read_chapters': 3,
                            'unread_chapters': 1,
                            'max_chapter_number': 3,
                            'latest_chapter_label': 'Abertura',
                            'extra_read_count': 0,
                          },
                          'chapters': [
                            {
                              'position': 0,
                              'chapter_key': '1' * 64,
                              'chapter_label': 'Capítulo 1',
                              'chapter_number': 1,
                              'is_read': true,
                              'read_source': 'imported',
                              'recorded_at': null,
                            },
                            {
                              'position': 1,
                              'chapter_key': '2' * 64,
                              'chapter_label': 'Abertura',
                              'chapter_number': 2.5,
                              'is_read': true,
                              'read_source': 'event',
                              'recorded_at': '2026-12-28T12:30:00Z',
                            },
                            {
                              'position': 2,
                              'chapter_key': '3' * 64,
                              'chapter_label': 'Extra sem número',
                              'chapter_number': null,
                              'is_read': true,
                              'read_source': 'imported',
                              'recorded_at': null,
                            },
                            {
                              'position': 3,
                              'chapter_key': '4' * 64,
                              'chapter_label': 'Capítulo 4',
                              'chapter_number': 4,
                              'is_read': false,
                              'read_source': 'unread',
                              'recorded_at': null,
                            },
                          ],
                        },
                        ownerId: ownerId,
                        entry: entry,
                      );
                    },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Gaveta fechada mostra título Capítulos, contagem e barra de progresso.
      expect(
        find.byKey(const ValueKey('miauyomi-chapters-drawer')),
        findsOneWidget,
      );
      expect(find.text('Capítulos'), findsOneWidget);
      expect(find.text('2/4 lidos · 2 pendentes'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('miauyomi-chapters-progress')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Expandir gaveta mostra capítulos na ordem original sem data inventada nos importados.
      await tester.tap(
        find.byKey(const ValueKey('miauyomi-chapters-drawer-toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Capítulo 1'), findsOneWidget);
      expect(find.text('Cap. 2,5 · Abertura'), findsOneWidget);
      expect(find.text('Extra sem número'), findsOneWidget);
      expect(find.text('Lido'), findsOneWidget); // imported, no fabricated date
      expect(
        find.textContaining('Lido · Registrado em'),
        findsOneWidget,
      ); // real event
      expect(find.text('Pendente'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Filtro Pendentes mostra apenas não lidos.
      final pendingChip = find.text('Pendentes (2)');
      await tester.ensureVisible(pendingChip);
      await tester.tap(pendingChip);
      await tester.pumpAndSettle();
      expect(find.text('Extra sem número'), findsOneWidget);
      expect(find.text('Capítulo 1'), findsNothing);

      // Volta para Todos e simula conflito de revisão 409 ao paginar -> recarrega revisão 2!
      final allChip = find.text('Todos (4)');
      await tester.ensureVisible(allChip);
      await tester.tap(allChip);
      await tester.pumpAndSettle();
      revision = 2;
      final loadMore = find.text('Carregar mais capítulos');
      await tester.ensureVisible(loadMore);
      await tester.tap(loadMore);
      await tester.pumpAndSettle();
      expect(calls, [(null, 0), (1, 3), (null, 0)]);
      expect(find.text('3/4 lidos · 1 pendentes'), findsOneWidget);
      expect(find.text('Capítulo 4'), findsOneWidget);
      expect(
        find.text('O catálogo foi atualizado e recarregado.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'menu do monitorador exibe URL pública verificável, rastreamento privado e remover',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const ownerId = '10000000-0000-4000-8000-000000000001';
      const rev =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      final opened = <Uri>[];
      final copied = <Uri>[];
      final entryWithUrl = MediaEntry(
        id: 'mal:manga:42',
        incarnationId: '30000000-0000-4000-8000-000000000042',
        kind: MediaKind.book,
        title: 'Obra com link',
        platforms: const ['Mangá'],
        externalIds: const ['mal:manga:42'],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: MiauyomiChapterHistoryPanel(
                  entry: entryWithUrl,
                  ownerId: ownerId,
                  current: () => true,
                  loadMonitoring:
                      ({
                        required entry,
                        required ownerId,
                        required current,
                        bool? enabled,
                        String? expectedRevision,
                      }) async => const MiauyomiMonitoringStatus(
                        MiauyomiMonitoring.linked,
                        rev,
                      ),
                  loadHistory: ({
                    required entry,
                    required ownerId,
                    required current,
                  }) async => null,
                  onOpenUrl: (url) async {
                    opened.add(url);
                    return true;
                  },
                  onCopyLink: (url) async => copied.add(url),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final menu = find.byKey(const ValueKey('miauyomi-monitor-menu'));
      expect(menu, findsOneWidget);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Abrir no navegador'), findsOneWidget);
      expect(find.text('Copiar link'), findsOneWidget);
      expect(find.text('Rastrear privadamente'), findsOneWidget);
      expect(find.text('Remover'), findsOneWidget);

      await tester.tap(find.text('Abrir no navegador'));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('https://myanimelist.net/manga/42')]);

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copiar link'));
      await tester.pumpAndSettle();
      expect(copied, [Uri.parse('https://myanimelist.net/manga/42')]);
      expect(find.text('Link público copiado.'), findsOneWidget);

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rastrear privadamente'));
      await tester.pumpAndSettle();
      expect(find.text('Rastreamento privado ativo'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remover'));
      await tester.pumpAndSettle();
      expect(find.text('Desativar monitoramento?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Sem URL pública verificável, abrir/copiar somem do menu.
      final entryPrivateOnly = MediaEntry(
        id: 'local-private-1',
        incarnationId: '30000000-0000-4000-8000-000000000043',
        kind: MediaKind.book,
        title: 'Obra privada',
        platforms: const ['Quadrinhos'],
        sourceUrl: 'https://private.example.invalid/reader/1',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MiauyomiChapterHistoryPanel(
                key: const ValueKey('private-panel'),
                entry: entryPrivateOnly,
                ownerId: ownerId,
                current: () => true,
                loadMonitoring:
                    ({
                      required entry,
                      required ownerId,
                      required current,
                      bool? enabled,
                      String? expectedRevision,
                    }) async => const MiauyomiMonitoringStatus(
                      MiauyomiMonitoring.disabled,
                      rev,
                    ),
                loadHistory: ({
                  required entry,
                  required ownerId,
                  required current,
                }) async => null,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Abrir no navegador'), findsNothing);
      expect(find.text('Copiar link'), findsNothing);
      expect(find.text('Rastrear privadamente'), findsOneWidget);
      expect(find.text('Remover'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

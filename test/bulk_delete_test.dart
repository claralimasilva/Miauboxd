// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/bulk_delete_page.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';

void main() {
  testWidgets(
    'bulk selection preserves checked items across searches and requires confirmation',
    (tester) async {
      Set<String>? result;
      final entries = [
        MediaEntry(id: 'a', title: 'Alpha', kind: MediaKind.film),
        MediaEntry(id: 'b', title: 'Beta', kind: MediaKind.series),
        MediaEntry(id: 'c', title: 'Gamma', kind: MediaKind.game),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await Navigator.push<Set<String>>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => BulkDeletePage(entries: entries),
                    ),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alpha'));
      await tester.enterText(find.byType(TextField), 'Beta');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Selecionar todas as exibidas'));
      await tester.pumpAndSettle();
      expect(find.text('Excluir (2)'), findsOneWidget);
      await tester.tap(find.text('Excluir (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Excluir 2 obras?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.text('Excluir (2)'), findsOneWidget);
      await tester.tap(find.text('Excluir (2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
      await tester.pumpAndSettle();
      expect(result, {'a', 'b'});
      expect(entries, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bulk favorite preserves the work and its history', (
    tester,
  ) async {
    final entry = MediaEntry(id: 'a', title: 'Alpha', kind: MediaKind.film);
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      'library_v1': encodeLibrary([entry]),
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Lista'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Selecionar obras'), findsOneWidget);
    await tester.tap(find.byTooltip('Selecionar obras'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Outras ações em lote'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Favoritar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aplicar'));
    await tester.pumpAndSettle();
    final saved = decodeLibrary(prefs.getString('library_v1')!).single;
    expect(saved.favorite, isTrue);
    expect(saved.status, entry.status);
    expect(saved.history.length, entry.history.length);
    expect(tester.takeException(), isNull);
  });

  testWidgets('List bulk delete persists once and undo restores the works', (
    tester,
  ) async {
    final entries = [
      MediaEntry(id: 'a', title: 'Alpha', kind: MediaKind.film),
      MediaEntry(id: 'b', title: 'Beta', kind: MediaKind.series),
      MediaEntry(
        id: 'c',
        title: 'Gamma',
        kind: MediaKind.film,
        status: MediaStatus.completed,
      ),
    ];
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,

      'library_v1': encodeLibrary(entries),
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Lista'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Selecionar obras'));
    await tester.tap(find.byTooltip('Selecionar obras'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsNothing);
    await tester.tap(find.text('Selecionar todas as exibidas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
    await tester.pumpAndSettle();
    expect(decodeLibrary(prefs.getString('library_v1')!).map((e) => e.id), [
      'c',
    ]);
    expect(find.text('Conquista desbloqueada!'), findsNothing);
    expect(find.byTooltip('Desfazer').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Desfazer'));
    await tester.pumpAndSettle();
    expect(decodeLibrary(prefs.getString('library_v1')!).map((e) => e.id), [
      'a',
      'b',
      'c',
    ]);
    expect(find.text('Conquista desbloqueada!'), findsNothing);
    // Delete again, then allow the undo notice to expire without a tap.
    await tester.ensureVisible(find.byTooltip('Selecionar obras'));
    await tester.tap(find.byTooltip('Selecionar obras'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Selecionar todas as exibidas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
    await tester.pumpAndSettle();
    expect(find.text('2 obras excluídas'), findsOneWidget);
    final notice = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(notice.persist, isFalse);
    expect(find.byTooltip('Fechar aviso').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('2 obras excluídas'), findsNothing);
    expect(find.byTooltip('Desfazer'), findsNothing);
    expect(decodeLibrary(prefs.getString('library_v1')!).map((e) => e.id), [
      'c',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Diary selection includes each work once even with repeated activities',
    (tester) async {
      final entry = MediaEntry(
        id: 'a',
        title: 'Alpha',
        kind: MediaKind.film,
        status: MediaStatus.completed,
        history: [
          ActivityRecord(DateTime(2026, 12, 1), null, 'Assistido'),
          ActivityRecord(DateTime(2026, 12, 2), null, 'Assistido'),
        ],
      );
      final entries = [
        entry,
        MediaEntry(id: 'b', title: 'Beta', kind: MediaKind.game),
      ];
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,

        'library_v1': encodeLibrary(entries),
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, 'Diário'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Selecionar obras'));
      await tester.pumpAndSettle();
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Beta'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

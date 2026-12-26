// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/synthetic_miauyomi_chapter_adapter.dart';

void main() {
  testWidgets('a receipt appears in the open work and its Diary history', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 900);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({
      cloudLocalOwnerKey: syntheticMiauyomiOwner,
    });
    final prefs = await SharedPreferences.getInstance();
    final work = MediaEntry(
      id: 'local-comic',
      title: 'Quadrinho sintético',
      kind: MediaKind.book,
      status: MediaStatus.active,
      platforms: const ['Mangá'],
      bookPercent: 70,
      history: [
        ActivityRecord(DateTime.utc(2026, 12, 24), null, 'Leitura manual'),
      ],
    );
    final adapter = SyntheticMiauyomiChapterAdapter(work);
    addTearDown(adapter.history.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(
          prefs: prefs,
          initialTab: 3,
          initialEntries: [work],
          miauyomiChapterHistory: adapter.history,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Leitura manual'), findsOneWidget);
    expect(find.textContaining('Capítulo 12.5'), findsNothing);

    await tester.tap(find.text(work.title));
    await tester.pumpAndSettle();
    adapter.emit(syntheticChapter());
    adapter.emit(syntheticChapter(label: 'Rótulo de retry'));
    await tester.pumpAndSettle();

    final chapter = find.text('Capítulo 12.5');
    expect(chapter, findsOneWidget);
    await tester.ensureVisible(chapter);
    expect(find.text('Capítulos lidos no Miauyomi'), findsOneWidget);
    expect(find.textContaining('Lido em '), findsOneWidget);
    expect(find.text('Rótulo de retry'), findsNothing);
    expect(find.text('70'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Capítulo 12.5'), findsOneWidget);
    final manual = find.textContaining('Leitura manual');
    await tester.scrollUntilVisible(
      manual,
      160,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey<int>(3)),
        matching: find.byType(Scrollable),
      ),
    );
    expect(manual, findsOneWidget);
    expect(find.byTooltip('Ações da atividade'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
  });
}

// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show epub;

void main() {
  testWidgets(
    'quiet layout reserves real space for chrome and preserves scroll',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(325, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final paragraphs = List.filled(
        24,
        '<p>Este é um parágrafo longo no EPUB de teste, sem nenhum livro real.</p>',
      ).join();
      final changes = <(String, int?)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(bottom: 48),
                viewPadding: const EdgeInsets.only(bottom: 48),
                systemGestureInsets: EdgeInsets.zero,
              ),
              child: EpubReadingPage(
                title: 'Livro de teste',
                book: LocalEpub.parse(
                  epub(
                    firstChapter:
                        '<html><body><h1>Capítulo 26</h1>$paragraphs</body></html>',
                  ),
                ),
                initialLocation: 'epub-v1:0',
                onChange: (location, percent) async =>
                    changes.add((location, percent)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pager = find.byType(PageView);
      final scroll = find.byKey(const PageStorageKey('epub-text-0'));
      final vertical = find.descendant(
        of: scroll,
        matching: find.byType(Scrollable),
      );
      final originalViewport = tester.getRect(pager);
      expect(originalViewport.bottom, closeTo(500 - 48 - 32, 1));
      final originalPosition = tester.state<ScrollableState>(vertical).position;
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('Próxima página'), findsNothing);
      expect(find.text('Capítulo 26'), findsOneWidget);
      await tester.drag(pager, const Offset(0, -215));
      await tester.pumpAndSettle();
      final beforeToggle = originalPosition.pixels;
      expect(beforeToggle, greaterThan(0));

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(pager).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(AppBar)).bottom),
      );
      expect(
        tester.getRect(pager).bottom,
        lessThanOrEqualTo(tester.getRect(find.byTooltip('Próxima página')).top),
      );
      expect(
        identical(
          originalPosition,
          tester.state<ScrollableState>(vertical).position,
        ),
        isTrue,
      );
      expect(originalPosition.pixels, closeTo(beforeToggle, 1));

      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      Future<void> setMargin(String label, double value) async {
        final slider = find.byKey(ValueKey(label));
        await tester.ensureVisible(slider);
        tester.widget<Slider>(slider).onChanged!(value);
        await tester.pumpAndSettle();
      }

      EdgeInsets padding() =>
          tester.widget<SingleChildScrollView>(scroll).padding! as EdgeInsets;
      await setMargin('Margem superior', 34);
      expect(padding().top, 34);
      double fixedBottom() =>
          (tester
                      .widget<Padding>(
                        find.byKey(const ValueKey('epub-fixed-bottom-margin')),
                      )
                      .padding
                  as EdgeInsets)
              .bottom;
      expect(padding().bottom, 0);
      expect(fixedBottom(), 32);
      await setMargin('Margem inferior', 0);
      expect(fixedBottom(), 0);
      final withoutMargin = tester.getRect(pager).bottom;
      await setMargin('Margem inferior', 72);
      expect(padding().top, 34);
      expect(fixedBottom(), 72);
      expect(tester.getRect(pager).bottom, closeTo(withoutMargin - 72, 1));
      await setMargin('Margem lateral', 4);
      expect(padding().left, 4);
      await setMargin('Margem lateral', 52);
      expect(padding().left, 52);
      expect(padding().left, padding().right);
      final reset = find.text('Restaurar margens');
      await tester.ensureVisible(reset);
      await tester.tap(reset);
      await tester.pumpAndSettle();
      expect(padding(), const EdgeInsets.fromLTRB(18, 8, 18, 0));
      expect(fixedBottom(), 32);
      await tester.tapAt(const Offset(10, 24));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(tester.getRect(pager), originalViewport);
      expect(originalPosition.pixels, closeTo(beforeToggle, 1));
      expect(changes, isEmpty);
    },
  );
  testWidgets(
    'only a single center tap without active selection reveals the bars',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Livro de teste',
            book: LocalEpub.parse(epub()),
            initialLocation: 'epub-v1:0',
            onChange: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final center = tester.getCenter(find.byType(PageView));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AppBar), findsNothing);

      // Deliver the same callback as an existing system text selection,
      // without depending on platform-specific selection handles.
      final selected = tester.widget<SelectionArea>(find.byType(SelectionArea));
      selected.onSelectionChanged!(
        const SelectedContent(plainText: 'Olá mundo'),
      );
      await showEpubControls(tester);
      expect(find.byType(AppBar), findsNothing);
      selected.onSelectionChanged!(null);

      await showEpubControls(tester);
      expect(find.byType(AppBar), findsOneWidget);
      await showEpubControls(tester);
      expect(find.byType(AppBar), findsNothing);
    },
  );
}

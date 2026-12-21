// ignore_for_file: deprecated_member_use
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show epub;

void main() {
  testWidgets(
    'edge taps respect the system gutter, modal and saved preference',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final changes = <(String, int?)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                systemGestureInsets: const EdgeInsets.symmetric(horizontal: 24),
              ),
              child: EpubReadingPage(
                title: 'Livro',
                book: LocalEpub.parse(epub()),
                initialLocation: 'epub-v1:0',
                onChange: (location, percent) async =>
                    changes.add((location, percent)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final left = find.byKey(const ValueKey('epub-turn-left'));
      final right = find.byKey(const ValueKey('epub-turn-right'));
      expect(tester.getTopLeft(left).dx, 24);
      final x = tester.getCenter(right);
      await tester.tapAt(Offset(x.dx + 20, x.dy));
      await tester.tapAt(Offset(x.dx / 2, x.dy));
      await tester.dragFrom(x, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      await tester.tap(right);
      await tester.pumpAndSettle();
      expect(changes.single, ('epub-v1:1', 50));
      await tester.tapAt(x); // Last section: cannot turn forward.
      await tester.pumpAndSettle();
      expect(changes.length, 1);
      await tester.tap(left);
      await tester.pumpAndSettle();
      expect(changes.last, ('epub-v1:0', 0));

      await showEpubControls(tester);
      await tester.tap(find.byTooltip('Capítulos'));
      await tester.pumpAndSettle();
      await tester.tapAt(x);
      await tester.pumpAndSettle();
      expect(changes.length, 2); // A modal tap never turns the hidden page.
      if (find.text('Capítulos').evaluate().isNotEmpty) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Virar trecho tocando nas laterais',
      );
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('epub_reader_appearance_v1'),
        contains('"edgeTurns":false'),
      );
      await tester.tapAt(const Offset(10, 60));
      await tester.pumpAndSettle();
      expect(right, findsNothing);
      await tester.tapAt(x);
      await tester.pumpAndSettle();
      expect(changes.length, 2);
    },
  );
  testWidgets(
    'footer still offers accessible buttons and keyboard navigation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final changes = <(String, int?)>[];
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Livro',
            book: LocalEpub.parse(epub()),
            initialLocation: 'epub-v1:0',
            onChange: (location, percent) async =>
                changes.add((location, percent)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final next = find.byTooltip('Próxima página');
      expect(next, findsOneWidget);
      final button = find.widgetWithIcon(
        IconButton,
        Icons.chevron_right_rounded,
      );
      expect(tester.widget<IconButton>(button).onPressed, isNotNull);
      expect(
        tester
            .getSemantics(button)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
      final icon = find.descendant(
        of: button,
        matching: find.byIcon(Icons.chevron_right_rounded),
      );
      Focus.of(tester.element(icon)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(changes.single.$1, 'epub-v1:1');
      expect(find.byTooltip('Página anterior'), findsOneWidget);
    },
  );
}

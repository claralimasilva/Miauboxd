// ignore_for_file: deprecated_member_use
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show epub;

Future<void> _touch(WidgetTester tester, Offset at) async {
  final tap = await tester.startGesture(at, kind: PointerDeviceKind.touch);
  await tap.up();
}

void main() {
  testWidgets(
    'short touch never selects; a real long press can select and clear',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final changes = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Teste',
            book: LocalEpub.parse(epub()),
            initialLocation: null,
            onChange: (location, _) async => changes.add(location),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final word = find.text('Olá mundo é bonito.');
      final position = tester.getTopLeft(word) + const Offset(24, 9);
      bool canCopy() => tester
          .state<SelectionAreaState>(find.byType(SelectionArea).first)
          .selectableRegion
          .contextMenuButtonItems
          .any((item) => item.kind == ContextMenuButtonKind.copy);
      await _touch(tester, position);
      await tester.pump(const Duration(milliseconds: 55));
      await _touch(tester, position);
      await tester.pumpAndSettle();
      expect(canCopy(), isFalse);
      expect(changes, isEmpty);

      final finger = await tester.startGesture(
        position,
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(canCopy(), isTrue);
      final right = tester.getCenter(
        find.byKey(const ValueKey('epub-turn-right')),
      );
      await finger.moveTo(Offset(right.dx, position.dy));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      expect(canCopy(), isTrue);
      expect(changes, isEmpty);

      await _touch(tester, right);
      await tester.pumpAndSettle();
      expect(canCopy(), isFalse);
      expect(changes, isEmpty);
      await _touch(tester, right);
      await tester.pumpAndSettle();
      expect(changes, ['epub-v1:1']);
      await _touch(
        tester,
        tester.getCenter(find.byKey(const ValueKey('epub-turn-left'))),
      );
      await tester.pumpAndSettle();
      expect(changes, ['epub-v1:1', 'epub-v1:0']);
    },
  );

  for (final reduced in [false, true]) {
    testWidgets('chrome respects reduced motion = $reduced without overlay', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: EpubReadingPage(
                title: 'Teste',
                book: LocalEpub.parse(epub()),
                initialLocation: null,
                onChange: (_, _) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pager = find.byType(PageView);
      final header = find.byKey(const ValueKey('epub-chrome-header'));
      final original = tester.getRect(pager);
      expect(tester.getSize(header).height, 0);
      final center = tester.getCenter(pager);
      await _touch(tester, center);
      await tester.pump(const Duration(milliseconds: 55));
      await _touch(tester, center);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getRect(pager), original);

      await _touch(tester, center);
      await tester.pump(const Duration(milliseconds: 281));
      await tester.pump(const Duration(milliseconds: 65));
      final intermediateTop = tester.getRect(pager).top;
      final intermediateHeight = tester.getSize(header).height;
      await tester.pumpAndSettle();
      final finalTop = tester.getRect(pager).top;
      expect(intermediateTop, greaterThan(original.top));
      expect(intermediateTop, reduced ? finalTop : lessThan(finalTop));
      expect(finalTop, greaterThanOrEqualTo(tester.getRect(header).bottom));
      expect(intermediateHeight, greaterThan(0));
      await showEpubControls(tester);
      expect(tester.getRect(pager), original);
    });
  }
  testWidgets(
    'AMOLED is selectable, persisted, and black behind both controls',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Teste',
            book: LocalEpub.parse(epub()),
            initialLocation: null,
            onChange: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await showEpubControls(tester);
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Igual ao app'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preto AMOLED').last);
      await tester.pumpAndSettle();
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('epub_reader_appearance_v1'),
        contains('"appearance":"amoled"'),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final reading = Theme.of(tester.element(find.byType(PageView)));
      expect(reading.scaffoldBackgroundColor, Colors.black);
      expect(
        reading.colorScheme.onSurface.computeLuminance(),
        greaterThan(0.8),
      );
      expect(
        tester.widget<AppBar>(find.byType(AppBar)).backgroundColor,
        Colors.black,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('epub-chrome-footer')),
          matching: find.byWidgetPredicate(
            (widget) => widget is Material && widget.color == Colors.black,
          ),
        ),
        findsOneWidget,
      );
    },
  );
}

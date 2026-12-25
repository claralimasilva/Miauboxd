import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderObject;
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_native_flow.dart';
import 'package:miauboxd/epub_native_paginated_viewport.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show epub;

Finder get page => find.byType(PageView);

EpubNativePageClipBox measuredClip(WidgetTester tester) {
  final root = tester.renderObject(find.byType(EpubNativePagedSection));
  EpubNativePageClipBox? result;
  void visit(RenderObject object) {
    if (object is EpubNativePageClipBox) result = object;
    object.visitChildren(visit);
  }

  visit(root);
  return result!;
}

LocalEpub longBook() => LocalEpub.parse(
  epub(
    firstChapter:
        '<html><body><h2>Capítulo um</h2><p>'
        '${List.generate(150, (i) => 'palavra $i').join(' ')}'
        '</p></body></html>',
  ),
);

Widget reader(List<String> writes, {bool pageFit = true}) => MaterialApp(
  home: EpubReadingPage(
    title: 'Leitura',
    book: longBook(),
    initialLocation: 'epub-v1:0',
    nativePageFitForTesting: pageFit,
    onChange: (location, _) async => writes.add(location),
  ),
);

void main() {
  for (final size in [const Size(360, 640), const Size(320, 711)]) {
    testWidgets('page fit paints every first chapter line at $size', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(size);
      tester.platformDispatcher.textScaleFactorTestValue = size.width == 320
          ? 2
          : 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final writes = <String>[];
      await tester.pumpWidget(reader(writes));
      await tester.pumpAndSettle();
      final first = measuredClip(tester);
      expect(first.firstPaintedLine, isNotNull);
      expect(
        first.measuredLines.length,
        greaterThan(first.paintedLines.length),
      );
      final expected = first.measuredLines.map((l) => l.anchor!).toSet();
      expect(expected.length, first.measuredLines.length);
      final start = first.firstPaintedLine;
      final expectedLast = first.measuredLines.last.anchor;
      await tester.drag(page, const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(measuredClip(tester).firstPaintedLine, start);
      expect(writes, isEmpty);

      final seen = <EpubNativeFlowAnchor>{};
      var finished = false;
      for (var i = 0; i < 100; i++) {
        final rendered = measuredClip(tester);
        expect(rendered.firstPaintedLine, isNotNull);
        if (rendered.firstPaintedLine!.section != 0) {
          finished = true;
          break;
        }
        expect(rendered.paintedLines.isNotEmpty, isTrue);
        final firstLine = rendered.paintedLines.first;
        final lastLine = rendered.paintedLines.last;
        final firstPageOrigin = i == 0 ? 0.0 : firstLine.top;
        expect(
          lastLine.bottom - firstPageOrigin,
          lessThanOrEqualTo(rendered.paintedBounds.height + .001),
        );
        expect(
          rendered.paintedBounds.height,
          lessThanOrEqualTo(rendered.size.height),
        );
        for (final line in rendered.paintedLines) {
          expect(seen.add(line.anchor!), isTrue, reason: 'duplicate line $i');
        }
        await tester.drag(page, const Offset(-200, 0));
        await tester.pumpAndSettle();
      }
      expect(finished, isTrue);
      expect(seen, expected);
      expect(writes, ['epub-v1:1']);

      await tester.drag(page, const Offset(200, 0));
      await tester.pumpAndSettle();
      final prior = measuredClip(tester);
      expect(prior.firstPaintedLine!.section, 0);
      expect(prior.paintedLines.last.anchor, expectedLast);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('page fit reflows the marker with bars and effective scale', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final writes = <String>[];
    await tester.pumpWidget(reader(writes));
    await tester.pumpAndSettle();

    await tester.drag(page, const Offset(-200, 0));
    await tester.pumpAndSettle();
    final marker = measuredClip(tester).firstPaintedLine!;
    expect(marker.section, 0);
    final originalHeight = measuredClip(tester).size.height;

    void containsMarker() {
      final current = measuredClip(tester);
      final target = locateEpubNativeLine(current.measuredLines, marker);
      expect(target, isNotNull);
      expect(
        current.paintedLines.map((line) => line.anchor),
        contains(target!.anchor),
      );
      expect(writes, isEmpty);
    }

    await showEpubControls(tester);
    expect(find.byTooltip('Aparência da leitura'), findsOneWidget);
    expect(measuredClip(tester).size.height, lessThan(originalHeight));
    containsMarker();

    // Accessibility scale and landscape both change the true RenderParagraph
    // geometry. The old source marker remains in the newly painted sheet.
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.binding.setSurfaceSize(const Size(711, 420));
    await tester.pumpAndSettle();
    containsMarker();

    // In-range arrows must turn a sheet, not jump to the next logical section.
    final before = measuredClip(tester).firstPaintedLine;
    await tester.tap(find.byTooltip('Próxima página'));
    await tester.pumpAndSettle();
    expect(measuredClip(tester).firstPaintedLine, isNot(before));
    expect(measuredClip(tester).firstPaintedLine!.section, 0);
    expect(writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'fallback reflow retains the line actually reached by scrolling',
    (tester) async {
      final reports = <EpubNativePageState>[];
      Future<void> mount(double height) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 320,
                      height: height,
                      child: EpubNativePagedSection(
                        section: 0,
                        onChanged: reports.add,
                        child: Text(
                          List.generate(12, (i) => 'L$i').join(' '),
                          style: const TextStyle(fontSize: 100, height: 1.2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount(550);
      final original = reports.last.firstLine;
      expect(original, isNotNull);
      expect(reports.last.canFinish, isFalse);
      await mount(180);
      expect(find.textContaining('Paginação indisponível'), findsOneWidget);
      expect(reports.last.hasNext, isTrue);
      expect(reports.last.canFinish, isFalse);
      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable))
          .position;
      await tester.fling(
        find.byType(SingleChildScrollView),
        const Offset(0, -150),
        1600,
      );
      await tester.pumpAndSettle();
      expect(scroll.pixels, greaterThan(0));
      final reached = reports.last.firstLine;
      expect(reached, isNotNull);
      expect(reached, isNot(original));
      await mount(550);
      expect(find.textContaining('Paginação indisponível'), findsNothing);
      final rendered = measuredClip(tester);
      final line = locateEpubNativeLine(rendered.measuredLines, reached!);
      expect(line, isNotNull);
      expect(
        rendered.paintedLines.map((line) => line.anchor),
        contains(line!.anchor),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('fallback entering backward aligns end and reports real bounds', (
    tester,
  ) async {
    final reports = <EpubNativePageState>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  height: 180,
                  child: EpubNativePagedSection(
                    section: 0,
                    startAtEnd: true,
                    onChanged: reports.add,
                    child: Text(
                      List.generate(12, (i) => 'L$i').join(' '),
                      style: const TextStyle(fontSize: 100, height: 1.2),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Paginação indisponível'), findsOneWidget);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    final section = tester.state<EpubNativePagedSectionState>(
      find.byType(EpubNativePagedSection),
    );
    expect(scroll.maxScrollExtent, greaterThan(0));
    expect(scroll.pixels, closeTo(scroll.maxScrollExtent, .5));
    expect(reports.last.hasPrevious, isTrue);
    expect(reports.last.hasNext, isFalse);
    expect(reports.last.canFinish, isTrue);
    expect(section.canFinishNow, isTrue);
    expect(section.turn(1), isFalse); // Only now is the next section allowed.

    expect(section.turn(-1), isTrue);
    await tester.pumpAndSettle();
    expect(scroll.extentAfter, greaterThan(0));
    expect(reports.last.canFinish, isFalse);
    expect(section.canFinishNow, isFalse);
    scroll.jumpTo(scroll.minScrollExtent);
    await tester.pumpAndSettle();
    expect(reports.last.hasPrevious, isFalse);
    expect(reports.last.hasNext, isTrue);
    expect(reports.last.canFinish, isFalse);
    expect(section.turn(-1), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('last section fallback cannot finish above real scroll end', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'epub_reader_appearance_v1': '{"font":34,"spacing":2.2,"spacingOverride":true,"topMargin":72,"bottomMargin":72}',
    });
    await tester.binding.setSurfaceSize(const Size(320, 300));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final writes = <int?>[];
    final book = LocalEpub.parseHtml(
      Uint8List.fromList(
        utf8.encode(
          '<html><head><title>Capítulo final</title></head><body><h1>Capítulo final</h1>'
          '<p>${List.filled(80, 'palavra').join(' ')}</p></body></html>',
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          nativePageFitForTesting: true,
          onChange: (_, percent) async => writes.add(percent),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await showEpubControls(tester);
    expect(find.textContaining('Paginação indisponível'), findsOneWidget);
    expect(find.text('Concluir leitura'), findsNothing);
    final body = find.byKey(const PageStorageKey('epub-native-sheet-0'));
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first,
        )
        .position;
    expect(scroll.extentAfter, greaterThan(0));
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Concluir leitura'), findsOneWidget);
    scroll.jumpTo(scroll.minScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Concluir leitura'), findsNothing);
    expect(writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('default reader is unchanged while native page fit is gated', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(reader([], pageFit: false));
    await tester.pumpAndSettle();
    expect(find.byType(EpubNativePagedSection), findsNothing);
    final body = find.byKey(const PageStorageKey('epub-text-0'));
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first,
        )
        .position;
    await tester.drag(body, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(scroll.pixels, greaterThan(0));
  });
}

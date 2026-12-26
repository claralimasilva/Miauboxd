import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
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

// Independent check of the actual RenderParagraph selection boxes. The
// fixture is LTR and has unique numbered words; IDs are the paragraph
// ordinal and full selection-box ordinal under the unchanged layout.
typedef GlyphBox = ({int block, int ordinal, double top, double bottom});

List<GlyphBox> actualGlyphBoxes(
  EpubNativePageClipBox clip, {
  ui.BoxHeightStyle heightStyle = ui.BoxHeightStyle.tight,
}) {
  final root = clip.content.currentContext!.findRenderObject()!;
  final boxes = <GlyphBox>[];
  var block = 0;
  void visit(RenderObject object) {
    if (object is RenderParagraph) {
      final index = block++;
      final text = object.text.toPlainText(includeSemanticsLabels: false);
      final glyphs = object.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
        boxHeightStyle: heightStyle,
      );
      for (final (ordinal, glyph) in glyphs.indexed) {
        final top = object
            .localToGlobal(Offset(0, glyph.top), ancestor: clip)
            .dy;
        final bottom = object
            .localToGlobal(Offset(0, glyph.bottom), ancestor: clip)
            .dy;
        if (bottom - top > .01) {
          boxes.add((block: index, ordinal: ordinal, top: top, bottom: bottom));
        }
      }
      return;
    }
    object.visitChildren(visit);
  }

  visit(root);
  return boxes;
}

List<(int, int)> visibleWholeGlyphBoxes(EpubNativePageClipBox clip) {
  final visible = <(int, int)>[];
  for (final box in actualGlyphBoxes(clip)) {
    // A clipped fragment at either edge is a failure, even if the
    // paginator's own line bookkeeping claims every marker was painted.
    if (box.bottom <= .01 || box.top >= clip.paintedBounds.height - .01) {
      continue;
    }
    expect(box.top, greaterThanOrEqualTo(-.01), reason: 'cut at top');
    expect(
      box.bottom,
      lessThanOrEqualTo(clip.paintedBounds.height + .01),
      reason: 'cut at bottom',
    );
    visible.add((box.block, box.ordinal));
  }
  return visible;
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

/// Synthetic engine receipt: the exact same Flutter paragraph is painted,
/// but its nominal selection band is narrower than its tight glyph box.
/// This reproduces the containment failure independently of platform fonts.
class _NarrowNominalParagraph extends RenderParagraph {
  _NarrowNominalParagraph(String text, this.disjoint)
    : super(
        TextSpan(
          text: text,
          style: const TextStyle(fontSize: 20, height: 1.6),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.justify,
      );

  final bool disjoint;

  @override
  List<ui.TextBox> getBoxesForSelection(
    TextSelection selection, {
    ui.BoxHeightStyle boxHeightStyle = ui.BoxHeightStyle.tight,
    ui.BoxWidthStyle boxWidthStyle = ui.BoxWidthStyle.tight,
  }) {
    final boxes = super.getBoxesForSelection(
      selection,
      boxHeightStyle:
          boxHeightStyle == ui.BoxHeightStyle.includeLineSpacingMiddle
          ? ui.BoxHeightStyle.tight
          : boxHeightStyle,
      boxWidthStyle: boxWidthStyle,
    );
    if (boxHeightStyle != ui.BoxHeightStyle.includeLineSpacingMiddle) {
      return boxes;
    }
    return [
      for (final box in boxes)
        ui.TextBox.fromLTRBD(
          box.left,
          disjoint ? box.top + 1000 : box.top + .05,
          box.right,
          disjoint ? box.bottom + 1000 : box.bottom - .05,
          box.direction,
        ),
    ];
  }
}

class _NarrowNominalText extends LeafRenderObjectWidget {
  const _NarrowNominalText(this.text, {this.disjoint = false});

  final String text;
  final bool disjoint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _NarrowNominalParagraph(text, disjoint);
}

void main() {
  testWidgets('nominal overhang preserves every tight glyph at 712.6dp', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final text = List.generate(160, (i) => 'ação $i').join(' ');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 712.6,
              child: EpubNativePagedSection(
                section: 0,
                showDiagnosticsForTesting: true,
                onChanged: (_) {},
                child: _NarrowNominalText(text),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final clip = measuredClip(tester);
    final tight = actualGlyphBoxes(clip);
    final nominal = actualGlyphBoxes(
      clip,
      heightStyle: ui.BoxHeightStyle.includeLineSpacingMiddle,
    );
    expect(tight.length, greaterThan(1));
    expect(nominal.length, tight.length);
    expect(tight.first.top, lessThan(nominal.first.top));
    expect(tight.first.bottom, greaterThan(nominal.first.bottom));
    expect(clip.unsupported, isFalse);
    final expected = tight.map((box) => (box.block, box.ordinal)).toList();
    final section = tester.state<EpubNativePagedSectionState>(
      find.byType(EpubNativePagedSection),
    );
    final seen = <(int, int)>[];
    for (var i = 0; i < 100; i++) {
      final current = measuredClip(tester);
      expect(current.firstPaintedLine, isNotNull);
      seen.addAll(visibleWholeGlyphBoxes(current));
      if (!section.turn(1)) break;
      await tester.pumpAndSettle();
    }
    expect(seen, expected);
    expect(section.canFinishNow, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disjoint nominal and tight geometry still falls back', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              height: 240,
              child: EpubNativePagedSection(
                section: 0,
                showDiagnosticsForTesting: true,
                onChanged: (_) {},
                child: const _NarrowNominalText(
                  'Texto sintético sem correspondência geométrica',
                  disjoint: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<EpubNativePagedSectionState>(
      find.byType(EpubNativePagedSection),
    );
    expect(measuredClip(tester).unsupported, isTrue);
    expect(
      state.fallbackDiagnosticForTesting?.reason,
      EpubNativeFallbackReason.glyphOutsideNominal,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('touch page fit turns once and retains native selection', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final writes = <String>[];
    await tester.pumpWidget(reader(writes));
    await tester.pumpAndSettle();
    final section = tester.state<EpubNativePagedSectionState>(
      find.byType(EpubNativePagedSection),
    );
    final initial = measuredClip(tester).firstPaintedLine;
    expect(initial, isNotNull);

    // A long press must still reach the real SelectionArea under the
    // foreground touch recognizers.
    await tester.longPress(find.text('Capítulo um').first);
    await tester.pumpAndSettle();
    final selection = tester.state<SelectionAreaState>(
      find.byType(SelectionArea),
    );
    expect(
      selection.selectableRegion.contextMenuButtonItems.map(
        (item) => item.type,
      ),
      contains(ContextMenuButtonType.copy),
    );
    expect(section.debugTurnRequests, 0);
    selection.selectableRegion.clearSelection();
    await tester.pumpAndSettle();

    // Even a single accepted movement must count from pointer-down.
    await tester.drag(
      page,
      const Offset(-100, 0),
      touchSlopX: 0,
      touchSlopY: 0,
    );
    await tester.pumpAndSettle();
    expect(section.debugTurnRequests, 1);
    final advanced = measuredClip(tester).firstPaintedLine;
    expect(advanced, isNot(initial));
    expect(advanced!.section, 0);
    await tester.drag(page, const Offset(-25, 0));
    await tester.pumpAndSettle();
    expect(section.debugTurnRequests, 1);
    await tester.drag(page, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(section.debugTurnRequests, 1);
    await tester.tap(find.byKey(const ValueKey('epub-turn-right')));
    await tester.pumpAndSettle();
    expect(section.debugTurnRequests, 2);
    expect(measuredClip(tester).firstPaintedLine, isNot(advanced));
    expect(writes, isEmpty);
  });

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
      expect(
        first.firstPaintedLine,
        isNotNull,
        reason:
            'initial geometry: ${first.measuredLines.take(12).toList()}; '
            'tight: ${actualGlyphBoxes(first).take(12).toList()}; '
            'middle: ${actualGlyphBoxes(first, heightStyle: ui.BoxHeightStyle.includeLineSpacingMiddle).take(12).toList()}',
      );
      expect(
        first.measuredLines.length,
        greaterThan(first.paintedLines.length),
      );
      final expectedGeometry = List<EpubNativeLine>.of(first.measuredLines);
      final expected = expectedGeometry.map((l) => l.anchor!).toList();
      expect(expected.toSet().length, expected.length);
      final expectedGlyphs = actualGlyphBoxes(first)
          .map((box) => (box.block, box.ordinal))
          .toList();
      expect(expectedGlyphs.length, greaterThan(1));
      final start = first.firstPaintedLine;
      final expectedLast = first.measuredLines.last.anchor;
      await tester.drag(page, const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(measuredClip(tester).firstPaintedLine, start);
      expect(writes, isEmpty);

      final seen = <EpubNativeFlowAnchor>[];
      final seenGlyphs = <(int, int)>[];
      var finished = false;
      for (var i = 0; i < 100; i++) {
        final rendered = measuredClip(tester);
        expect(rendered.firstPaintedLine, isNotNull);
        if (rendered.firstPaintedLine!.section != 0) {
          finished = true;
          break;
        }
        expect(rendered.paintedLines.isNotEmpty, isTrue);
        // A scroll-only turn must not move a line in content coordinates.
        expect(rendered.measuredLines, expectedGeometry, reason: 'sheet $i');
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
        // Compare against the next source line, not merely a set union:
        // no reordering, missing first line, or duplicate across turns.
        final section = tester.state<EpubNativePagedSectionState>(
          find.byType(EpubNativePagedSection),
        );
        final scroll = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(EpubNativePagedSection),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(
          firstLine.anchor,
          expected[seen.length],
          reason:
              'sheet $i; scroll ${scroll.pixels}; '
              'turns ${section.debugTurnRequests}; last ${section.debugLastTurn}',
        );
        final visibleGlyphs = visibleWholeGlyphBoxes(rendered);
        expect(visibleGlyphs, isNotEmpty);
        if (i > 0) {
          final head = actualGlyphBoxes(rendered).firstWhere(
            (box) => (box.block, box.ordinal) == visibleGlyphs.first,
          );
          expect(head.top, closeTo(0, .01));
        }
        seenGlyphs.addAll(visibleGlyphs);
        seen.addAll(rendered.paintedLines.map((line) => line.anchor!));
        await tester.drag(page, const Offset(-200, 0));
        await tester.pumpAndSettle();
      }
      expect(finished, isTrue);
      expect(seen, expected);
      expect(seenGlyphs, expectedGlyphs);
      expect(writes, ['epub-v1:1']);

      await tester.drag(page, const Offset(200, 0));
      await tester.pumpAndSettle();
      final prior = measuredClip(tester);
      expect(prior.firstPaintedLine!.section, 0);
      expect(prior.paintedLines.last.anchor, expectedLast);
      expect(visibleWholeGlyphBoxes(prior).last, expectedGlyphs.last);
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
      // Confirm the original UTF-16 source glyph, not just a marker returned
      // by locateEpubNativeLine, is inside the painted viewport.
      final paragraphs = <RenderParagraph>[];
      void visit(RenderObject object) {
        if (object is RenderParagraph) {
          paragraphs.add(object);
          return;
        }
        object.visitChildren(visit);
      }

      visit(current.content.currentContext!.findRenderObject()!);
      final paragraph = paragraphs[marker.block];
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: marker.utf16, extentOffset: marker.utf16 + 1),
        boxHeightStyle: ui.BoxHeightStyle.tight,
      );
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(
          paragraph.localToGlobal(Offset(0, box.top), ancestor: current).dy,
          greaterThanOrEqualTo(-.01),
        );
        expect(
          paragraph.localToGlobal(Offset(0, box.bottom), ancestor: current).dy,
          lessThanOrEqualTo(current.paintedBounds.height + .01),
        );
      }
      expect(visibleWholeGlyphBoxes(current), isNotEmpty);
      expect(writes, isEmpty);
    }

    await showEpubControls(tester);
    expect(find.byTooltip('Aparência da leitura'), findsOneWidget);
    expect(measuredClip(tester).size.height, lessThan(originalHeight));
    containsMarker();

    // Change the book's font size through the real appearance control.
    await tester.tap(find.byTooltip('Aparência da leitura'));
    await tester.pumpAndSettle();
    final fontSlider = find.byWidgetPredicate(
      (widget) => widget is Slider && widget.min == 14 && widget.max == 34,
    );
    expect(fontSlider, findsOneWidget);
    await tester.ensureVisible(fontSlider);
    await tester.pumpAndSettle();
    tester.widget<Slider>(fontSlider).onChanged!(24);
    await tester.pumpAndSettle();
    expect(find.text('Tamanho do texto: 24'), findsOneWidget);
    Navigator.of(tester.element(fontSlider)).pop();
    await tester.pumpAndSettle();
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
    final bodyHeight = measuredClip(tester).size.height;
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
    expect(measuredClip(tester).size.height, bodyHeight);
    scroll.jumpTo(scroll.minScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('Concluir leitura'), findsNothing);
    expect(measuredClip(tester).size.height, bodyHeight);
    expect(writes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'QA reason banner is opt-in and does not change empty-layout fallback',
    (tester) async {
      for (final diagnostics in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  height: 240,
                  child: EpubNativePagedSection(
                    key: ValueKey(diagnostics),
                    section: 0,
                    showDiagnosticsForTesting: diagnostics,
                    onChanged: (_) {},
                    child: const SizedBox(height: 480),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Paginação indisponível'), findsOneWidget);
        final section = tester.state<EpubNativePagedSectionState>(
          find.byType(EpubNativePagedSection),
        );
        expect(measuredClip(tester).unsupported, true);
        if (diagnostics) {
          final reason = section.fallbackDiagnosticForTesting;
          expect(reason?.reason, EpubNativeFallbackReason.noMeasuredLines);
          expect(reason?.lineCount, 0);
          expect(
            find.byKey(const ValueKey('epub-native-qa-diagnostic')),
            findsOneWidget,
          );
        } else {
          expect(section.fallbackDiagnosticForTesting, isNull);
          expect(
            find.byKey(const ValueKey('epub-native-qa-diagnostic')),
            findsNothing,
          );
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'QA captures first fallback reason for actual TOC and indented mixed-script source',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final book = LocalEpub.parse(
        epub(
          firstChapter:
              '<html><body><h2 style="font-size:1.4em;font-family:monospace">Índice</h2>'
              '<ul><li>Entrada 1</li><li>Entrada 2</li></ul>'
              '<p style="text-indent:18px;line-height:1.1;font-family:serif">'
              '${List.generate(45, (i) => "Parte $i é العربية 漢字 😀").join(" ")}'
              '</p><p style="font-size:1.2em;line-height:1.3">Último trecho sintético</p>'
              '</body></html>',
        ),
      );
      expect(
        book.chapters.first.css.any(
          (css) => (css['text-indent'] as num? ?? 0) > 0,
        ),
        true,
      );
      final writes = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Synthetic QA geometry',
            book: book,
            initialLocation: 'epub-v1:0',
            nativePageFitForTesting: true,
            nativePageFitDiagnosticsForTesting: true,
            onChange: (location, _) async => writes.add(location),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final clip = measuredClip(tester);
      var placeholderPresent = false;
      void visit(RenderObject object) {
        if (object is RenderParagraph &&
            object.text
                .toPlainText(includeSemanticsLabels: false)
                .contains('\uFFFC')) {
          placeholderPresent = true;
        }
        object.visitChildren(visit);
      }

      visit(clip.content.currentContext!.findRenderObject()!);
      expect(
        placeholderPresent,
        true,
        reason: 'exercise actual WidgetSpan indentation',
      );
      expect(clip.measuredLines, isNotEmpty);
      final section = tester.state<EpubNativePagedSectionState>(
        find.byType(EpubNativePagedSection),
      );
      if (clip.unsupported) {
        final diagnosis = section.fallbackDiagnosticForTesting;
        expect(diagnosis, isNotNull);
        expect(
          find.byKey(const ValueKey('epub-native-qa-diagnostic')),
          findsOneWidget,
        );
        expect(diagnosis!.lineCount, greaterThanOrEqualTo(0));
        expect(diagnosis.viewportHeight, greaterThan(0));
        expect(
          diagnosis.missingAnchors,
          lessThanOrEqualTo(diagnosis.lineCount),
        );
        expect(clip.paintedBounds.height, closeTo(clip.size.height, .01));
        debugPrint(
          'Synthetic TOC/indent fallback: ${diagnosis.reason.name}; '
          'lines=${diagnosis.lineCount}; missing=${diagnosis.missingAnchors}; viewport=${diagnosis.viewportHeight}',
        );
        final scroll = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byKey(const PageStorageKey('epub-native-sheet-0')),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(scroll.hasContentDimensions, true);
        expect(scroll.extentAfter, greaterThan(0));
      } else {
        expect(
          find.byKey(const ValueKey('epub-native-qa-diagnostic')),
          findsNothing,
        );
        expect(visibleWholeGlyphBoxes(clip), isNotEmpty);
        debugPrint(
          'Synthetic TOC/indent supported: lines=${clip.measuredLines.length}',
        );
      }
      expect(writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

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

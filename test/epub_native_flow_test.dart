// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_native_flow.dart';

EpubNativeLine line(int i, double top, double bottom) =>
    (anchor: (section: 0, block: 0, utf16: i), top: top, bottom: bottom);

/// The harness is deliberately separate from EpubReadingPage. It exercises one
/// lazy, continuous vertical list and the same laid-out paragraphs with vertical
/// gestures disabled in sheet mode. It has no account, network, real EPUB,
/// persistence, preview host or KOSync.
class _NativeHarness extends StatelessWidget {
  const _NativeHarness({required this.page, required this.scaler});

  final bool page;
  final TextScaler scaler;

  static const sectionCount = 3;
  static const paragraphs = 4;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: scaler),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
            child: _TestViewport(page: page),
          ),
        ),
      ),
    ),
  );
}

class _TestViewport extends StatefulWidget {
  const _TestViewport({required this.page});

  final bool page;
  @override
  State<_TestViewport> createState() => _TestViewportState();
}

class _TestViewportState extends State<_TestViewport> {
  final ScrollController scroll = ScrollController();
  final viewportKey = GlobalKey();
  final sectionKeys = <int, GlobalKey>{};

  RenderBox get viewport =>
      viewportKey.currentContext!.findRenderObject()! as RenderBox;

  List<EpubNativeLine> get lines => measureEpubNativeLines(
    viewport,
    sectionKeys.entries
        .map(
          (entry) => (
            index: entry.key,
            root: entry.value.currentContext?.findRenderObject(),
          ),
        )
        .where((entry) => entry.root?.attached == true)
        .map((entry) => (index: entry.index, root: entry.root!)),
  );

  EpubNativeSheet get sheet => planEpubNativeSheet(lines, viewport.size.height);

  EpubNativeFlowAnchor? get firstVisible {
    for (final line in lines) {
      if (line.bottom > epubNativeGeometryEpsilon &&
          line.top < viewport.size.height) {
        return line.anchor;
      }
    }
    return null;
  }

  void jumpTo(EpubNativeLine line) {
    final offset = scroll.offset + line.top;
    expect(
      offset,
      inInclusiveRange(
        scroll.position.minScrollExtent - 0.0001,
        scroll.position.maxScrollExtent + 0.0001,
      ),
    );
    scroll.jumpTo(offset);
  }

  Future<void> alignTo(EpubNativeFlowAnchor anchor, WidgetTester tester) async {
    // A lazy sliver may correct estimated extents when a new item mounts.
    // Re-measure the same anchor after layout and align its actual line.
    for (var attempt = 0; attempt < 3; attempt++) {
      final target = locateEpubNativeLine(lines, anchor);
      expect(target, isNotNull);
      if (target!.top.abs() <= epubNativeGeometryEpsilon) return;
      jumpTo(target);
      await tester.pumpAndSettle();
    }
    final target = locateEpubNativeLine(lines, anchor);
    expect(target, isNotNull);
    expect(target!.top.abs(), lessThanOrEqualTo(epubNativeGeometryEpsilon));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ClipRect(
      key: viewportKey,
      child: ListView.builder(
        controller: scroll,
        padding: EdgeInsets.zero,
        physics: widget.page ? const NeverScrollableScrollPhysics() : null,
        scrollCacheExtent: ScrollCacheExtent.pixels(constraints.maxHeight * 2),
        itemCount: _NativeHarness.sectionCount + (widget.page ? 1 : 0),
        itemBuilder: (context, section) {
          if (section == _NativeHarness.sectionCount) {
            // Leave room to place the first line of the final sheet exactly
            // at the top rather than clamping into the previous sheet.
            return SizedBox(height: constraints.maxHeight);
          }
          return KeyedSubtree(
            key: sectionKeys.putIfAbsent(section, GlobalKey.new),
            child: SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (
                    var paragraph = 0;
                    paragraph < _NativeHarness.paragraphs;
                    paragraph++
                  )
                    Padding(
                      padding: EdgeInsets.only(bottom: paragraph == 0 ? 15 : 9),
                      child: Text(
                        List.generate(
                          18,
                          (word) => 'S$section P$paragraph L$word ação 🌙',
                        ).join(' '),
                        style: TextStyle(
                          fontSize: paragraph == 0 ? 22 : 18,
                          height: paragraph == 0 ? 1.4 : 1.65,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }
}

void main() {
  test('fallback diagnostics report precise existing planner rejection', () {
    final cases =
        <
          ({
            List<EpubNativeLine> lines,
            double height,
            EpubNativeFallbackReason reason,
          })
        >[
          (
            lines: [line(0, 0, 10)],
            height: 0,
            reason: EpubNativeFallbackReason.viewportUnavailable,
          ),
          (
            lines: [line(0, 0, 0)],
            height: 100,
            reason: EpubNativeFallbackReason.nonPositiveLine,
          ),
          (
            lines: [line(0, 0, 20), line(1, 19, 40)],
            height: 100,
            reason: EpubNativeFallbackReason.overlappingLines,
          ),
          (
            lines: [line(0, -2, 20)],
            height: 100,
            reason: EpubNativeFallbackReason.firstLineOutside,
          ),
          (
            lines: [line(0, 0, 200)],
            height: 100,
            reason: EpubNativeFallbackReason.oversizedLine,
          ),
          (
            lines: [line(0, 120, 140)],
            height: 100,
            reason: EpubNativeFallbackReason.firstLineAfterLimit,
          ),
          (
            lines: <EpubNativeLine>[],
            height: 100,
            reason: EpubNativeFallbackReason.emptySheet,
          ),
        ];
    for (final fixture in cases) {
      final reasons = <EpubNativeFallbackReason>[];
      final before = planEpubNativeSheet(fixture.lines, fixture.height);
      final diagnostic = planEpubNativeSheet(
        fixture.lines,
        fixture.height,
        onUnavailable: reasons.add,
      );
      expect(diagnostic, before);
      expect(diagnostic.unavailable, true);
      expect(reasons, [fixture.reason]);
    }
    final reasons = <EpubNativeFallbackReason>[];
    final plan = planEpubNativeSheet(
      [line(0, 0, 20), line(1, 100, 120)],
      80,
      onUnavailable: reasons.add,
    );
    expect(plan.unavailable, false);
    expect(plan.next!.anchor, line(1, 100, 120).anchor);
    expect(reasons, isEmpty);
  });

  test('layout bands partition all lines without losing the clipped line', () {
    final lines = [
      line(0, 2, 24),
      line(1, 28, 54),
      line(2, 62, 81),
      line(3, 91, 119),
      line(4, 127, 154),
      line(5, 158, 179),
      line(6, 190, 220),
    ];
    const viewportHeight = 84.0;
    final visible = <int>[];
    var offset = 0.0;
    for (var i = 0; i < lines.length; i++) {
      final relative = lines
          .map(
            (line) => (
              anchor: line.anchor,
              top: line.top - offset,
              bottom: line.bottom - offset,
            ),
          )
          .toList();
      final sheet = planEpubNativeSheet(relative, viewportHeight);
      expect(sheet.unavailable, isFalse);
      for (final line in relative) {
        if (line.top >= -epubNativeGeometryEpsilon &&
            line.bottom <= sheet.clipBottom + epubNativeGeometryEpsilon) {
          visible.add(line.anchor!.utf16);
        }
      }
      if (sheet.next == null) break;
      expect(sheet.next!.top, greaterThan(0));
      offset += sheet.next!.top;
    }
    expect(visible, [0, 1, 2, 3, 4, 5, 6]);
  });

  test('subpixel transform noise does not merge real neighboring lines', () {
    final sheet = planEpubNativeSheet([
      line(0, -0.004, 20.001),
      line(1, 20.0, 40),
      line(2, 40.001, 60),
    ], 42);
    expect(sheet.unavailable, isFalse);
    expect(sheet.next!.anchor, line(2, 40.001, 60).anchor);
    expect(sheet.clipBottom, closeTo(40.001, 0.0001));
    // A substantive overlap still cannot be split safely.
    expect(
      planEpubNativeSheet([line(0, 0, 20.5), line(1, 20, 40)], 42).unavailable,
      isTrue,
    );
  });

  test('an impossible viewport is distinct from an unknown layout', () {
    final result = planEpubNativeSheet([line(0, 0, 120)], 84);
    expect(result.unavailable, isTrue);
    expect(result.oversized, isTrue);
    expect(result.next, isNull);
    expect(planEpubNativeSheet([], 84).oversized, isFalse);
    final unaligned = planEpubNativeSheet([line(0, -2, 18)], 84);
    expect(unaligned.unavailable, isTrue);
    expect(unaligned.oversized, isFalse);
    expect(
      planEpubNativeSheet([line(0, 0, 24), line(1, 22, 44)], 84).unavailable,
      isTrue,
    );
  });

  for (final size in [const Size(360, 800), const Size(320, 711)]) {
    final scale = size.width == 320
        ? const TextScaler.linear(2)
        : TextScaler.noScaling;
    testWidgets(
      'native sheets on ${size.width}x${size.height} contain whole lines',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(_NativeHarness(page: true, scaler: scale));
        await tester.pumpAndSettle();
        final state = tester.state<_TestViewportState>(
          find.byType(_TestViewport),
        );
        final initial = state.firstVisible;
        expect(initial, isNotNull);
        await tester.drag(find.byType(ListView), const Offset(0, -180));
        await tester.pumpAndSettle();
        expect(state.firstVisible, initial);

        final allVisible = <EpubNativeFlowAnchor>{};
        final allMeasured = <EpubNativeFlowAnchor>{};
        final starts = <EpubNativeFlowAnchor>[];
        var finished = false;
        for (var i = 0; i < 150; i++) {
          final sheet = state.sheet;
          final measured = state.lines;
          expect(
            sheet.unavailable,
            isFalse,
            reason:
                'sheet $i; viewport ${state.viewport.size}; '
                'scroll ${state.scroll.offset}; '
                'null anchors ${measured.where((l) => l.anchor == null).take(6)}; '
                'near top ${measured.where((l) => l.bottom > -40 && l.top < 100).take(12)}',
          );
          expect(measured.every((line) => line.anchor != null), isTrue);
          allMeasured.addAll(measured.map((line) => line.anchor!));
          final visibleLines = measured.where(
            (line) =>
                line.top >= -epubNativeGeometryEpsilon &&
                line.bottom <= sheet.clipBottom + epubNativeGeometryEpsilon,
          );
          expect(visibleLines, isNotEmpty);
          for (final line in visibleLines) {
            expect(
              allVisible.add(line.anchor!),
              isTrue,
              reason: 'line repeated (sheet $i)',
            );
          }
          starts.add(visibleLines.first.anchor!);
          final next = sheet.next;
          if (next == null) {
            finished = true;
            break;
          }
          final prior = starts.last;
          state.jumpTo(next);
          await tester.pumpAndSettle();
          await state.alignTo(next.anchor!, tester);
          expect(state.firstVisible, next.anchor);
          // Same layout, backward and forward use the measured source line.
          // The two sections fit in the lazy cache for adjacent sheets.
          final preceding = locateEpubNativeLine(state.lines, prior);
          expect(preceding, isNotNull);
          state.jumpTo(preceding!);
          await tester.pumpAndSettle();
          await state.alignTo(prior, tester);
          expect(state.firstVisible, prior);
          final forward = locateEpubNativeLine(state.lines, next.anchor!);
          expect(forward, isNotNull);
          state.jumpTo(forward!);
          await tester.pumpAndSettle();
          await state.alignTo(next.anchor!, tester);
          expect(state.firstVisible, next.anchor);
        }
        expect(finished, isTrue);
        expect(allVisible, allMeasured);
        expect(allVisible.map((anchor) => anchor.section).toSet(), {0, 1, 2});
        expect(
          allVisible
              .map((anchor) => (anchor.section, anchor.block))
              .toSet()
              .length,
          12,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('continuous scroll crosses sections without a horizontal swipe', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const _NativeHarness(page: false, scaler: TextScaler.noScaling),
    );
    await tester.pumpAndSettle();
    final state = tester.state<_TestViewportState>(find.byType(_TestViewport));
    for (var i = 0; i < 30 && state.firstVisible!.section < 1; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -550));
      await tester.pumpAndSettle();
    }
    final anchor = state.firstVisible!;
    expect(anchor.section, greaterThan(0));

    // Align the preserved marker with the first whole line in sheet mode.
    await tester.pumpWidget(
      const _NativeHarness(page: true, scaler: TextScaler.noScaling),
    );
    await tester.pumpAndSettle();
    final target = locateEpubNativeLine(state.lines, anchor);
    expect(target, isNotNull);
    state.jumpTo(target!);
    await tester.pumpAndSettle();
    expect(state.firstVisible, anchor);
    expect(state.sheet.unavailable, isFalse);
  });
  testWidgets(
    'reflow finds the same block and contains its old UTF-16 marker',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const _NativeHarness(page: true, scaler: TextScaler.noScaling),
      );
      await tester.pumpAndSettle();
      final state = tester.state<_TestViewportState>(
        find.byType(_TestViewport),
      );
      final next = state.sheet.next!;
      state.jumpTo(next);
      await tester.pumpAndSettle();
      final source = state.firstVisible!;
      expect(source, next.anchor);

      // Reflow actual native layout (both width and font scale). The source
      // marker is unchanged; the new wrapped sheet may start earlier in that
      // same paragraph, which is why it must not be stored as a page number.
      await tester.binding.setSurfaceSize(const Size(320, 711));
      await tester.pumpWidget(
        const _NativeHarness(page: true, scaler: TextScaler.linear(2)),
      );
      await tester.pumpAndSettle();
      final target = locateEpubNativeLine(state.lines, source);
      expect(target, isNotNull);
      final wrapped = target!.anchor!;
      expect(wrapped.section, source.section);
      expect(wrapped.block, source.block);
      expect(wrapped.utf16, lessThanOrEqualTo(source.utf16));
      state.jumpTo(target);
      await tester.pumpAndSettle();
      await state.alignTo(wrapped, tester);
      expect(state.firstVisible, wrapped);
      expect(state.sheet.unavailable, isFalse);
    },
  );
}

// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_reading_viewport.dart';

void main() {
  testWidgets(
    'at rest fits real glyph boxes and leaves the last line reachable',
    (tester) async {
      final paragraph = List.generate(35, (i) => 'Linha ${i + 1}').join('\n');
      final controller = ScrollController();
      addTearDown(controller.dispose);
      var height = 360.0;
      Future<void> mount() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 280,
                height: height,
                child: EpubReadingViewport(
                  child: SingleChildScrollView(
                    controller: controller,
                    child: Text(
                      paragraph,
                      style: const TextStyle(fontSize: 30),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await mount();
      final rich = find.descendant(
        of: find.text(paragraph),
        matching: find.byType(RichText),
      );
      final render = tester.renderObject<RenderParagraph>(rich);
      final selection = TextSelection(
        baseOffset: 0,
        extentOffset: paragraph.length,
      );
      final line = render
          .getBoxesForSelection(selection)
          .firstWhere((box) => box.top > 55);
      height = (line.top + line.bottom) / 2;
      await mount();
      final clip = tester.renderObject<EpubLineClipBox>(
        find.byType(EpubReadingViewport),
      );
      double visibleBottom() => clip.paintedBounds.bottom;
      expect(controller.offset, 0);
      expect(visibleBottom(), closeTo(line.top, 1));

      final drag = await tester.startGesture(
        tester.getCenter(find.byType(EpubReadingViewport)),
      );
      await drag.moveBy(const Offset(0, -55));
      await tester.pumpAndSettle();
      expect(visibleBottom(), height);
      await drag.up();
      await tester.pumpAndSettle();

      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(visibleBottom(), height);
      final last = render.getBoxesForSelection(selection).last;
      final y = render.localToGlobal(Offset(0, last.bottom), ancestor: clip).dy;
      expect(y, lessThanOrEqualTo(height + 1));
      expect(y, greaterThan(0));
    },
  );
  testWidgets('incoming section paints its own line clip on the first frame', (
    tester,
  ) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    final text = List.filled(45, 'Linha synthetic').join('\n');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 280,
            height: 143,
            child: PageView.builder(
              controller: controller,
              itemCount: 2,
              itemBuilder: (context, index) => EpubReadingViewport(
                key: ValueKey('viewport-$index'),
                child: SingleChildScrollView(
                  child: Text(
                    text,
                    style: TextStyle(fontSize: index == 0 ? 22 : 34),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final old = tester.renderObject<EpubLineClipBox>(
      find.byKey(const ValueKey('viewport-0')),
    );
    controller.jumpToPage(1);
    await tester.pump();
    final incoming = tester.renderObject<EpubLineClipBox>(
      find.byKey(const ValueKey('viewport-1')),
    );
    expect(identical(old, incoming), isFalse);
    final first = incoming.paintedBounds;
    expect(first.height, greaterThan(0));
    await tester.pumpAndSettle();
    expect(incoming.paintedBounds, first);
  });
}

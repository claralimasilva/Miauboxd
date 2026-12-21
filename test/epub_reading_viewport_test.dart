// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
      final clip = tester.renderObject<RenderClipRect>(
        find
            .descendant(
              of: find.byType(EpubReadingViewport),
              matching: find.byType(ClipRect),
            )
            .first,
      );
      double visibleBottom() => clip.clipper!.getClip(clip.size).bottom;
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
}

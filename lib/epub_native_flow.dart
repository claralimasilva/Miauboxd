// Isolated native EPUB geometry candidate. Run the render-layout tests before
// connecting to the existing reader, persistence or isolated-font host.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show RenderBox, RenderObject, RenderParagraph;
import 'package:flutter/services.dart' show TextSelection;

/// A position in the laid-out native section, never a physical page number.
/// The EPUB integration must translate the block and UTF-16 offset back into
/// the source paragraph/rune marker before saving or passing it to KOSync.
typedef EpubNativeFlowAnchor = ({int section, int block, int utf16});

typedef EpubNativeLine = ({
  EpubNativeFlowAnchor? anchor,
  double top,
  double bottom,
});

typedef EpubNativeSheet = ({
  double clipBottom,
  EpubNativeLine? next,
  bool unavailable,
  bool oversized,
});

// Render transforms/line boxes can differ by tiny floating-point amounts at
// large offsets. One hundredth of a logical pixel is below a painted pixel.
const epubNativeGeometryEpsilon = 0.01;
const _epsilon = epubNativeGeometryEpsilon;

/// The beginning of the first line not fitting the viewport is the beginning
/// of the next sheet. Gaps between text blocks never count as another sheet.
/// Unlike slicing by character count, this uses actual painted line boxes.
EpubNativeSheet planEpubNativeSheet(
  List<EpubNativeLine> lines,
  double height, {
  double? stopAt,
}) {
  if (!height.isFinite || height <= _epsilon) {
    return (clipBottom: 0.0, next: null, unavailable: true, oversized: false);
  }
  final limit = math.min(height, stopAt ?? height);
  if (!limit.isFinite || limit <= _epsilon) {
    return (
      clipBottom: height,
      next: null,
      unavailable: true,
      oversized: false,
    );
  }
  var previousBottom = double.negativeInfinity;
  for (final line in lines) {
    if (!line.top.isFinite ||
        !line.bottom.isFinite ||
        line.bottom <= line.top ||
        line.top < previousBottom - _epsilon) {
      return (
        clipBottom: height,
        next: null,
        unavailable: true,
        oversized: false,
      );
    }
    previousBottom = line.bottom;
  }
  var seen = false;
  for (final line in lines) {
    if (line.bottom <= _epsilon) continue;
    // A page is not aligned if its first line starts outside the viewport.
    if (!seen && line.top < -_epsilon) {
      return (
        clipBottom: height,
        next: null,
        unavailable: true,
        oversized: false,
      );
    }
    final excluded =
        line.bottom > limit + _epsilon ||
        (stopAt != null && line.top >= stopAt - _epsilon);
    if (excluded) {
      if (!seen) {
        // No complete line fits, or an unseen gap exceeds the viewport.
        // An oversized line may fall back; do not clip away the content.
        return (
          clipBottom: height,
          next: null,
          unavailable: true,
          oversized: line.bottom - line.top > height + _epsilon,
        );
      }
      return (
        clipBottom: line.top.clamp(0.0, height).toDouble(),
        next: line,
        unavailable: false,
        oversized: false,
      );
    }
    seen = true;
  }
  return (clipBottom: limit, next: null, unavailable: !seen, oversized: false);
}

bool _overlaps(ui.Rect a, ui.Rect b) =>
    a.top < b.bottom - _epsilon && b.top < a.bottom - _epsilon;

List<ui.Rect> _paragraphBands(RenderParagraph paragraph, String text) {
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
    boxHeightStyle: ui.BoxHeightStyle.max,
  );
  final rects =
      boxes
          .map((box) => box.toRect())
          .where((rect) => rect.isFinite && rect.height > _epsilon)
          .toList()
        ..sort((a, b) => a.top.compareTo(b.top));
  final result = <ui.Rect>[];
  for (final rect in rects) {
    // Bidi runs can generate several boxes for one line. Merge overlapping
    // vertical bands conservatively, including unusually tall glyphs.
    if (result.isNotEmpty && _overlaps(result.last, rect)) {
      result[result.length - 1] = result.last.expandToInclude(rect);
    } else {
      result.add(rect);
    }
  }
  return result;
}

int _runeStart(String text, int offset) {
  if (offset > 0 &&
      offset < text.length &&
      text.codeUnitAt(offset) >= 0xdc00 &&
      text.codeUnitAt(offset) <= 0xdfff) {
    return offset - 1;
  }
  return offset;
}

int _runeEnd(String text, int offset) {
  final first = text.codeUnitAt(offset);
  if (first >= 0xd800 && first <= 0xdbff && offset + 1 < text.length) {
    return offset + 2;
  }
  return offset + 1;
}

/// A hit-tested caret is only a candidate. Verify its selected glyph is in
/// this band and walk back over its logical run to the beginning of the line.
/// If the line cannot be identified uniquely, return null rather than invent
/// a semantic marker. In particular, an isolated shaping/control mark with
/// no box is not proof of a logical line start.
int? _lineOffset(RenderParagraph paragraph, String text, ui.Rect band) {
  bool inBand(int offset) {
    if (offset < 0 || offset >= text.length) return false;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: _runeEnd(text, offset)),
      boxHeightStyle: ui.BoxHeightStyle.max,
    );
    return boxes.isNotEmpty &&
        boxes.every((box) {
          final rect = box.toRect();
          return _overlaps(band, rect) &&
              rect.top >= band.top - _epsilon &&
              rect.bottom <= band.bottom + _epsilon;
        });
  }

  int? candidate;
  for (final x in [band.left + 0.01, band.right - 0.01, band.center.dx]) {
    final hit = paragraph.getPositionForOffset(ui.Offset(x, band.center.dy));
    var offset = _runeStart(text, hit.offset);
    if (!inBand(offset) && offset > 0) {
      offset = _runeStart(text, offset - 1);
    }
    if (inBand(offset) && (candidate == null || offset < candidate)) {
      candidate = offset;
    }
  }
  // Carets on a wrapped boundary can resolve to a neighboring line. Fall
  // back to the rendered glyph selections, not an invented character page.
  if (candidate == null) {
    for (
      var offset = 0;
      offset < text.length;
      offset = _runeEnd(text, offset)
    ) {
      if (inBand(offset)) {
        candidate = offset;
        break;
      }
    }
  }
  if (candidate == null) return null;
  var start = candidate;
  while (start > 0) {
    final previous = _runeStart(text, start - 1);
    if (!inBand(previous)) break;
    start = previous;
  }
  return start;
}

/// Measure actual render objects from cached sections. No measurement from
/// estimated text length, no second TextPainter with potentially different
/// shaping, and no rebuilding the whole EPUB for a viewport change.
List<EpubNativeLine> measureEpubNativeLines(
  RenderBox viewport,
  Iterable<({int index, RenderObject root})> sections, {
  bool includeAnchors = true,
}) {
  final result = <EpubNativeLine>[];
  for (final section in sections) {
    var block = 0;
    final seen = <(int, int)>{};
    void visit(RenderObject object) {
      if (object is RenderParagraph) {
        final ordinal = block++;
        if (!object.attached || !object.hasSize) return;
        final text = object.text.toPlainText(includeSemanticsLabels: false);
        if (text.isEmpty) return;
        final origin = object.localToGlobal(ui.Offset.zero, ancestor: viewport);
        if (!origin.isFinite) return;
        final bands = _paragraphBands(object, text);
        if (bands.isEmpty && text.trim().isNotEmpty) {
          if (object.size.height > _epsilon) {
            result.add((
              anchor: null,
              top: origin.dy,
              bottom: origin.dy + object.size.height,
            ));
          }
          return;
        }
        for (final band in bands) {
          final offset = includeAnchors
              ? _lineOffset(object, text, band)
              : null;
          final anchor = offset != null && seen.add((ordinal, offset))
              ? (section: section.index, block: ordinal, utf16: offset)
              : null;
          result.add((
            anchor: anchor,
            top: origin.dy + band.top,
            bottom: origin.dy + band.bottom,
          ));
        }
        return;
      }
      object.visitChildren(visit);
    }

    visit(section.root);
  }
  result.sort((a, b) => a.top.compareTo(b.top));
  // Margins or font metrics can cause adjacent paragraph boxes to overlap.
  // Splitting overlapping lines into different sheets would cut one of them.
  final merged = <EpubNativeLine>[];
  for (final line in result) {
    if (merged.isNotEmpty && line.top < merged.last.bottom - _epsilon) {
      final before = merged.removeLast();
      merged.add((
        // The whole overlapping band can be clipped safely, but an exact
        // bookmark for either source line has not been proved.
        anchor: before.anchor == line.anchor ? before.anchor : null,
        top: before.top,
        bottom: math.max(before.bottom, line.bottom),
      ));
    } else {
      merged.add(line);
    }
  }
  return merged;
}

/// Find the wrapped line containing an existing source offset, rather than
/// persisting a visual page number. The caller is responsible for mounting
/// the source section and translating this local UTF-16 marker into the
/// reader's stable paragraph/rune anchor. A null anchor in the source
/// section must block a precise relocation until its geometry is resolved.
EpubNativeLine? locateEpubNativeLine(
  List<EpubNativeLine> lines,
  EpubNativeFlowAnchor anchor,
) {
  EpubNativeLine? preceding;
  for (final line in lines) {
    final candidate = line.anchor;
    if (candidate == null ||
        candidate.section != anchor.section ||
        candidate.block != anchor.block ||
        candidate.utf16 > anchor.utf16) {
      continue;
    }
    if (preceding == null || candidate.utf16 > preceding.anchor!.utf16) {
      preceding = line;
    }
  }
  return preceding;
}

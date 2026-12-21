import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show
        ClipRectLayer,
        PaintingContext,
        RenderBox,
        RenderEditable,
        RenderObject,
        RenderParagraph,
        RenderProxyBox;
import 'package:flutter/services.dart' as text_input show TextSelection;
import 'package:flutter/widgets.dart';

/// Keeps glyphs whole at the bottom at rest without snapping the scroll
/// position, changing the reading marker, or repartitioning the book.
class EpubReadingViewport extends StatefulWidget {
  const EpubReadingViewport({super.key, required this.child});

  final Widget child;

  @override
  State<EpubReadingViewport> createState() => _EpubReadingViewportState();
}

class _EpubReadingViewportState extends State<EpubReadingViewport> {
  final _bounds = GlobalKey();

  EpubLineClipBox? get _clip =>
      _bounds.currentContext?.findRenderObject() as EpubLineClipBox?;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 &&
              notification.metrics.axis == Axis.vertical) {
            _clip?.atEnd = notification.metrics.extentAfter <= 0.5;
          }
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.depth != 0 ||
                notification.metrics.axis != Axis.vertical) {
              return false;
            }
            final clip = _clip;
            if (clip == null) return false;
            clip.atEnd = notification.metrics.extentAfter <= 0.5;
            if (notification is ScrollStartNotification ||
                notification is ScrollUpdateNotification) {
              clip.scrolling = true;
            } else if (notification is ScrollEndNotification) {
              clip.scrolling = false;
            }
            return false;
          },
          child: _WholeReadingLines(key: _bounds, child: widget.child),
        ),
      );
}

class _WholeReadingLines extends SingleChildRenderObjectWidget {
  const _WholeReadingLines({super.key, required super.child});

  @override
  EpubLineClipBox createRenderObject(BuildContext context) => EpubLineClipBox();
}

/// Each mounted section computes the clip from its own live layout in the
/// same paint pass. No old scroll offset, post-frame state or previous
/// section's glyph bounds can be painted into the incoming section.
class EpubLineClipBox extends RenderProxyBox {
  bool _scrolling = false;
  bool _atEnd = false;
  Rect paintedBounds = Rect.zero;

  set scrolling(bool value) {
    if (_scrolling == value) return;
    _scrolling = value;
    markNeedsPaint();
  }

  set atEnd(bool value) {
    if (_atEnd == value) return;
    _atEnd = value;
    markNeedsPaint();
  }

  double? _partialLineStart(RenderBox viewport) {
    final limit = viewport.size.height;
    // Leave very small viewports alone rather than hiding their only line.
    if (limit < 64) return null;
    double? lineStart;
    void visit(RenderObject object) {
      if (object is RenderParagraph || object is RenderEditable) {
        final box = object as RenderBox;
        if (!box.hasSize) return;
        final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
        if (top >= limit || top + box.size.height <= limit) return;
        final text = switch (object) {
          RenderParagraph() => object.text.toPlainText(),
          RenderEditable() => object.text?.toPlainText() ?? '',
          _ => '',
        };
        if (text.isEmpty) return;
        final selection = text_input.TextSelection(
          baseOffset: 0,
          extentOffset: text.length,
        );
        final glyphs = switch (object) {
          RenderParagraph() => object.getBoxesForSelection(selection),
          RenderEditable() => object.getBoxesForSelection(selection),
          _ => const <ui.TextBox>[],
        };
        for (final glyph in glyphs) {
          final start = top + glyph.top;
          final end = top + glyph.bottom;
          if (start >= 40 && start < limit && end > limit) {
            if (lineStart == null || start < lineStart!) lineStart = start;
          }
        }
        return;
      }
      object.visitChildren(visit);
    }

    viewport.visitChildren(visit);
    return lineStart;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final partial = _scrolling || _atEnd ? null : _partialLineStart(this);
    paintedBounds = Rect.fromLTWH(0, 0, size.width, partial ?? size.height);
    layer = context.pushClipRect(
      needsCompositing,
      offset,
      paintedBounds,
      super.paint,
      oldLayer: layer as ClipRectLayer?,
    );
  }
}

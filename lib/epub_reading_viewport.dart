import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show RenderBox, RenderEditable, RenderObject, RenderParagraph;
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
  double? _bottom;
  bool _scrolling = false;
  bool _atEnd = false;
  bool _queued = false;

  void _measure() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final viewport = _bounds.currentContext?.findRenderObject();
      final bottom =
          !_scrolling && !_atEnd && viewport is RenderBox && viewport.hasSize
          ? _partialLineStart(viewport)
          : null;
      if (bottom != _bottom) setState(() => _bottom = bottom);
    });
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
  Widget build(BuildContext context) {
    _measure();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _measure();
        return false;
      },
      child: SizeChangedLayoutNotifier(
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            if (notification.depth == 0 &&
                notification.metrics.axis == Axis.vertical) {
              _atEnd = notification.metrics.extentAfter <= 0.5;
              _measure();
            }
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth != 0 ||
                  notification.metrics.axis != Axis.vertical) {
                return false;
              }
              _atEnd = notification.metrics.extentAfter <= 0.5;
              if (notification is ScrollStartNotification ||
                  notification is ScrollUpdateNotification) {
                _scrolling = true;
              } else if (notification is ScrollEndNotification) {
                _scrolling = false;
              }
              _measure();
              return false;
            },
            child: ClipRect(
              key: _bounds,
              clipper: _WholeReadingLines(_bottom),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _WholeReadingLines extends CustomClipper<Rect> {
  const _WholeReadingLines(this.bottom);

  final double? bottom;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
    0,
    0,
    size.width,
    bottom?.clamp(0.0, size.height).toDouble() ?? size.height,
  );

  @override
  bool shouldReclip(_WholeReadingLines oldClipper) =>
      bottom != oldClipper.bottom;
}

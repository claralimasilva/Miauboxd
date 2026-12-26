// Native page-fit candidate. Its caller must retain the stable source marker
// and must not use it for an isolated platform renderer without equivalent
// line geometry.
import 'package:flutter/rendering.dart'
    show ClipRectLayer, PaintingContext, RenderBox, RenderProxyBox;
import 'package:flutter/widgets.dart';

import 'epub_native_flow.dart';

typedef EpubNativeFallbackDiagnostic = ({
  EpubNativeFallbackReason reason,
  int lineCount,
  int missingAnchors,
  double viewportHeight,
});

typedef EpubNativePageState = ({
  bool hasPrevious,
  bool hasNext,
  bool canFinish,
  EpubNativeFlowAnchor? firstLine,
});

class _Sheet {
  const _Sheet(this.offset, this.clipBottom, this.anchor);
  final double offset;
  final double clipBottom;
  final EpubNativeFlowAnchor anchor;
}

class _Layout {
  const _Layout(this.lines, this.sheets);
  final List<EpubNativeLine> lines;
  final List<_Sheet> sheets;

  int? indexAt(double offset) {
    final index = sheets.indexWhere(
      (sheet) => (sheet.offset - offset).abs() <= epubNativeGeometryEpsilon,
    );
    return index < 0 ? null : index;
  }

  int? containing(EpubNativeFlowAnchor anchor) {
    final line = locateEpubNativeLine(lines, anchor);
    if (line == null) return null;
    for (var i = sheets.length - 1; i >= 0; i--) {
      if (sheets[i].offset <= line.top + epubNativeGeometryEpsilon) return i;
    }
    return null;
  }
}

/// Displays whole native lines in each sheet, using the actual text rendering
/// and effective TextScaler. A vertical gesture never turns a supported sheet.
/// Only the containing reader decides when a logical section has completed.
class EpubNativePagedSection extends StatefulWidget {
  const EpubNativePagedSection({
    super.key,
    required this.section,
    required this.child,
    required this.onChanged,
    this.startAtEnd = false,
    this.showDiagnosticsForTesting = false,
  });

  final int section;
  final Widget child;
  final ValueChanged<EpubNativePageState> onChanged;
  final bool startAtEnd;
  final bool showDiagnosticsForTesting;

  @override
  State<EpubNativePagedSection> createState() => EpubNativePagedSectionState();
}

class EpubNativePagedSectionState extends State<EpubNativePagedSection> {
  final _scroll = ScrollController();
  final _content = GlobalKey();
  final _bounds = GlobalKey();
  EpubNativeFlowAnchor? _anchor;
  EpubNativePageState? _reported;
  bool _unsupported = false;
  bool _pending = false;
  bool _positioned = false;
  bool _fallbackAlignPending = false;
  bool _fallbackEndPending = false;
  bool _fallbackCapturePending = false;
  bool _fallbackMarkerKnown = false;
  bool _jumping = false;
  int _debugTurnRequests = 0;
  int get debugTurnRequests => _debugTurnRequests;
  String? _debugLastTurn;
  String? get debugLastTurn => _debugLastTurn;
  double? _supportedHeight;
  EpubNativeFallbackDiagnostic? _fallbackDiagnostic;
  EpubNativeFallbackDiagnostic? get fallbackDiagnosticForTesting =>
      _fallbackDiagnostic;

  EpubNativePageClipBox? get _clip =>
      _bounds.currentContext?.findRenderObject() as EpubNativePageClipBox?;

  void _scheduleRefresh() {
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (mounted) _refresh();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _report(EpubNativePageState value) {
    if (_reported == value) return;
    _reported = value;
    widget.onChanged(value);
  }

  void _enterFallback({EpubNativeFallbackDiagnostic? diagnosticOverride}) {
    if (_unsupported) return;
    // Capture the first rejection in this mounted section, not a later
    // fallback paint/probe. The receipt contains geometry counts only.
    if (widget.showDiagnosticsForTesting) {
      final diagnostic = _clip?.lastFallbackDiagnosticForTesting;
      final viewport = _supportedHeight ?? 0.0;
      _fallbackDiagnostic =
          diagnosticOverride ??
          diagnostic ??
          (
            reason: EpubNativeFallbackReason.viewportUnavailable,
            lineCount: 0,
            missingAnchors: 0,
            viewportHeight: viewport.isFinite ? viewport : 0.0,
          );
    }
    // Preserve the last proved marker, not its old pixel offset after reflow.
    _fallbackMarkerKnown = _anchor != null;
    _fallbackAlignPending = true;
    _fallbackEndPending = !_positioned && widget.startAtEnd;
    _fallbackCapturePending = false;
    setState(() => _unsupported = true);
    _report((
      hasPrevious: false,
      hasNext: true,
      canFinish: false,
      firstLine: _anchor,
    ));
  }

  void _captureFallbackMarker() {
    final anchor = _clip?.visibleSourceLine;
    _anchor = anchor;
    _fallbackMarkerKnown = anchor != null;
  }

  void _reportFallback() {
    final position = _scroll.position;
    final ready =
        position.hasContentDimensions &&
        !_fallbackAlignPending &&
        !_fallbackCapturePending &&
        !position.outOfRange;
    _report((
      hasPrevious: !ready || position.extentBefore > .5,
      hasNext: !ready || position.extentAfter > .5,
      canFinish:
          ready &&
          !position.isScrollingNotifier.value &&
          position.extentAfter <= .5,
      firstLine: _fallbackMarkerKnown ? _anchor : null,
    ));
  }

  void _refresh() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    if (_unsupported) {
      if (_fallbackAlignPending) {
        // The warning and removal of the trailing spacer have now laid out.
        _fallbackAlignPending = false;
        if (_fallbackEndPending) {
          _fallbackEndPending = false;
          _jumpTo(_scroll.position.maxScrollExtent);
          _fallbackCapturePending = true;
        } else if (_fallbackMarkerKnown) {
          final lines = _clip?._measureLines() ?? const <EpubNativeLine>[];
          final line = locateEpubNativeLine(lines, _anchor!);
          if (line != null) {
            _jumpTo(line.top);
            _fallbackCapturePending = true;
          } else {
            // No verified mapping: keep continuous fallback rather than
            // jumping back to a pre-reflow source marker.
            _anchor = null;
            _fallbackMarkerKnown = false;
          }
        } else if (!_positioned) {
          _fallbackCapturePending = true;
        }
        _positioned = true;
        _reportFallback();
        if (_fallbackCapturePending) _scheduleRefresh();
        return;
      }
      if (_fallbackCapturePending) {
        _fallbackCapturePending = false;
        _captureFallbackMarker();
      }
      final layout = _clip?._layout(height: _supportedHeight);
      final index = _fallbackMarkerKnown && layout != null
          ? layout.containing(_anchor!)
          : null;
      if (index == null || layout == null) {
        _reportFallback();
        return;
      }
      // Restore the trailing spacer/physics before moving to the aligned
      // sheet. Keep Concluir disabled through that intermediate frame.
      setState(() => _unsupported = false);
      _report((
        hasPrevious: true,
        hasNext: true,
        canFinish: false,
        firstLine: _anchor,
      ));
      return;
    }

    final layout = _clip?._layout();
    if (layout == null) {
      _enterFallback();
      return;
    }
    final index = _anchor == null
        ? widget.startAtEnd && !_positioned
              ? layout.sheets.length - 1
              : 0
        : layout.containing(_anchor!);
    if (index == null) {
      final viewport = _supportedHeight ?? 0.0;
      _enterFallback(
        diagnosticOverride: (
          reason: EpubNativeFallbackReason.anchorNotFound,
          lineCount: layout.lines.length,
          missingAnchors: layout.lines.where((l) => l.anchor == null).length,
          viewportHeight: viewport.isFinite ? viewport : 0.0,
        ),
      );
      return;
    }
    final sheet = layout.sheets[index];
    _anchor ??= sheet.anchor;
    _positioned = true;
    _jumpTo(sheet.offset);
    _reportSheet(layout, index);
  }

  void _reportSheet(_Layout layout, int index) {
    final aligned =
        (_scroll.offset - layout.sheets[index].offset).abs() <=
        epubNativeGeometryEpsilon;
    _report((
      hasPrevious: index > 0 || !aligned,
      hasNext: index < layout.sheets.length - 1 || !aligned,
      canFinish: aligned && index == layout.sheets.length - 1,
      firstLine: layout.sheets[index].anchor,
    ));
  }

  void _jumpTo(double requested) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final offset = requested
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((position.pixels - offset).abs() <= .001) return;
    _jumping = true;
    try {
      _scroll.jumpTo(offset);
      // The inner scroll viewport is a repaint boundary. Its movement does
      // not guarantee a new paint of the outer whole-line clip.
      _clip?.markNeedsPaint();
      WidgetsBinding.instance.ensureVisualUpdate();
    } finally {
      _jumping = false;
    }
  }

  bool _onScroll(ScrollNotification notice) {
    if (!_unsupported ||
        _jumping ||
        notice.depth != 0 ||
        notice.metrics.axis != Axis.vertical) {
      return false;
    }
    // Scroll notifications describe the real viewport; sample after paint.
    // Layout-only dimension changes do not replace the last proved marker.
    if (notice is ScrollUpdateNotification || notice is ScrollEndNotification) {
      _clip?.markNeedsPaint();
      _fallbackCapturePending = true;
      _scheduleRefresh();
    }
    return false;
  }

  /// Guard the eventual action as well as its asynchronously rendered button.
  bool get canFinishNow {
    if (!_scroll.hasClients) return false;
    final position = _scroll.position;
    if (!position.hasContentDimensions ||
        position.outOfRange ||
        position.isScrollingNotifier.value) {
      return false;
    }
    if (_unsupported) {
      return !_fallbackAlignPending &&
          !_fallbackCapturePending &&
          position.extentAfter <= .5;
    }
    final layout = _clip?._layout();
    final index = layout?.indexAt(_scroll.offset);
    return index != null && index == layout!.sheets.length - 1;
  }

  /// True means the command was handled inside this section. False means the
  /// containing reader may move to the adjacent logical section.
  bool turn(int delta) {
    _debugTurnRequests++;
    _debugLastTurn = 'controller';
    if (delta == 0 || !_scroll.hasClients) return true;
    if (_unsupported) {
      _debugLastTurn = 'fallback';
      if (_fallbackAlignPending || _fallbackCapturePending) return true;
      final position = _scroll.position;
      if (!position.hasContentDimensions ||
          position.outOfRange ||
          position.isScrollingNotifier.value) {
        return true;
      }
      final remaining = delta > 0
          ? position.extentAfter
          : position.extentBefore;
      if (remaining <= .5) return false;
      // Stay within the fallback section and capture the actual visible line.
      _jumpTo(position.pixels + delta.sign * position.viewportDimension * .8);
      _fallbackCapturePending = true;
      _scheduleRefresh();
      _reportFallback();
      return true;
    }
    final layout = _clip?._layout();
    final current = layout?.indexAt(_scroll.offset);
    if (layout == null || current == null) {
      _debugLastTurn = layout == null ? 'no-layout' : 'unaligned-offset';
      return true;
    }
    final index = current + delta.sign;
    if (index < 0 || index >= layout.sheets.length) {
      _debugLastTurn = 'section-boundary';
      return false;
    }
    _debugLastTurn = 'sheet-$current-to-$index';
    final sheet = layout.sheets[index];
    _anchor = sheet.anchor;
    _jumpTo(sheet.offset);
    _reportSheet(layout, index);
    return true;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // The warning belongs only to continuous fallback. Probe re-entry
      // against the height of the supported, warning-free viewport.
      _supportedHeight = constraints.maxHeight;
      _scheduleRefresh();
      return Column(
        children: [
          if (_unsupported)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * .3,
              ),
              child: ClipRect(
                child: ColoredBox(
                  color: const Color(0xfffaf0d7),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child:
                        widget.showDiagnosticsForTesting &&
                            _fallbackDiagnostic != null
                        ? Text(
                            'Paginação indisponível. Role para ler.\n'
                            'QA: ${_fallbackDiagnostic!.reason.name} · '
                            'L${_fallbackDiagnostic!.lineCount} A${_fallbackDiagnostic!.missingAnchors} '
                            'V${_fallbackDiagnostic!.viewportHeight.toStringAsFixed(1)}dp',
                            key: const ValueKey('epub-native-qa-diagnostic'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xff191919)),
                          )
                        : const Text(
                            'Paginação indisponível neste trecho. Role para ler.',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Color(0xff191919)),
                          ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: _NativeClip(
              key: _bounds,
              section: widget.section,
              content: _content,
              unsupported: _unsupported,
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: SingleChildScrollView(
                  key: PageStorageKey('epub-native-sheet-${widget.section}'),
                  controller: _scroll,
                  physics: _unsupported
                      ? const ClampingScrollPhysics()
                      : const NeverScrollableScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      KeyedSubtree(key: _content, child: widget.child),
                      // Permit the last sheet to align its first line at the top.
                      if (!_unsupported)
                        SizedBox(height: constraints.maxHeight),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }
}

class _NativeClip extends SingleChildRenderObjectWidget {
  const _NativeClip({
    super.key,
    required this.section,
    required this.content,
    required this.unsupported,
    required super.child,
  });
  final int section;
  final GlobalKey content;
  final bool unsupported;

  @override
  EpubNativePageClipBox createRenderObject(BuildContext context) =>
      EpubNativePageClipBox(section, content, unsupported);

  @override
  void updateRenderObject(
    BuildContext context,
    EpubNativePageClipBox renderObject,
  ) {
    renderObject
      ..section = section
      ..content = content
      ..unsupported = unsupported
      ..markNeedsPaint();
  }
}

/// Computes the clip using live geometry in the same paint pass. The public
/// bounds/lines expose what was actually painted, not estimated text length.
class EpubNativePageClipBox extends RenderProxyBox {
  EpubNativePageClipBox(this.section, this.content, this.unsupported);
  int section;
  GlobalKey content;
  bool unsupported;
  Rect paintedBounds = Rect.zero;
  EpubNativeFlowAnchor? firstPaintedLine;
  List<EpubNativeLine> paintedLines = const [];
  List<EpubNativeLine> measuredLines = const [];
  EpubNativeFallbackDiagnostic? lastFallbackDiagnosticForTesting;

  RenderBox? get _contentBox {
    final root = content.currentContext?.findRenderObject();
    if (!hasSize || root is! RenderBox || !root.attached || !root.hasSize) {
      return null;
    }
    return root;
  }

  List<EpubNativeLine> _measureLines({EpubNativeDiagnosticSink? onIssue}) {
    final root = _contentBox;
    if (root == null) return const [];
    // The content is the first, unshifted child of the vertical Column.
    // Its line coordinates must not depend on the mutable scroll position
    // or the viewport/sliver paint transform. Measure the native layout in
    // that content coordinate system, without adding/subtracting scroll.
    return measureEpubNativeLines(root, [
      (index: section, root: root),
    ], onIssue: onIssue);
  }

  double? get _contentOffset {
    final root = _contentBox;
    if (root == null) return null;
    final origin = root.localToGlobal(Offset.zero, ancestor: this);
    return origin.isFinite ? -origin.dy : null;
  }

  EpubNativeFlowAnchor? get visibleSourceLine {
    final top = _contentOffset;
    if (top == null) return null;
    for (final line in _measureLines()) {
      if (line.bottom > top + epubNativeGeometryEpsilon &&
          line.top < top + size.height) {
        return line.anchor;
      }
    }
    return null;
  }

  _Layout? _layout({double? height}) {
    EpubNativeFallbackReason? firstIssue;
    final lines = _measureLines(onIssue: (reason) => firstIssue ??= reason);
    final usableHeight = height ?? (hasSize ? size.height : 0.0);
    _Layout? fail(EpubNativeFallbackReason reason) {
      lastFallbackDiagnosticForTesting = (
        reason: reason,
        lineCount: lines.length,
        missingAnchors: lines.where((line) => line.anchor == null).length,
        viewportHeight: usableHeight.isFinite ? usableHeight : 0.0,
      );
      return null;
    }

    lastFallbackDiagnosticForTesting = null;
    if (lines.isEmpty) return fail(EpubNativeFallbackReason.noMeasuredLines);
    if (lines.any((line) => line.anchor == null)) {
      return fail(firstIssue ?? EpubNativeFallbackReason.missingAnchor);
    }
    final sheets = <_Sheet>[];
    var start = 0.0;
    for (var i = 0; i < lines.length; i++) {
      final relative = lines
          .map(
            (line) => (
              anchor: line.anchor,
              top: line.top - start,
              bottom: line.bottom - start,
            ),
          )
          .toList();
      EpubNativeFallbackReason? planIssue;
      final plan = planEpubNativeSheet(
        relative,
        height ?? size.height,
        onUnavailable: (reason) => planIssue ??= reason,
      );
      if (plan.unavailable) {
        return fail(planIssue ?? EpubNativeFallbackReason.emptySheet);
      }
      final first = relative.firstWhere(
        (line) => line.bottom > epubNativeGeometryEpsilon,
      );
      if (first.anchor == null) {
        return fail(EpubNativeFallbackReason.missingAnchor);
      }
      sheets.add(_Sheet(start, plan.clipBottom, first.anchor!));
      final next = plan.next;
      if (next == null) return _Layout(lines, sheets);
      if (next.top <= epubNativeGeometryEpsilon) {
        return fail(EpubNativeFallbackReason.sheetNotAdvancing);
      }
      start += next.top;
    }
    return fail(EpubNativeFallbackReason.sheetLimit);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final layout = unsupported ? null : _layout();
    final top = _contentOffset;
    final index = top == null ? null : layout?.indexAt(top);
    final sheet = index == null ? null : layout!.sheets[index];
    firstPaintedLine = sheet?.anchor;
    measuredLines = layout?.lines ?? _measureLines();
    paintedLines = sheet == null
        ? const []
        : measuredLines
              .where(
                (line) =>
                    line.top >= sheet.offset - epubNativeGeometryEpsilon &&
                    line.bottom <=
                        sheet.offset +
                            sheet.clipBottom +
                            epubNativeGeometryEpsilon,
              )
              .toList();
    // Reflow may leave the old offset between sheets for one frame. Suppress
    // that transient partial page until the state realigns its source marker.
    final bottom = sheet?.clipBottom ?? (unsupported ? size.height : 0.0);
    paintedBounds = Rect.fromLTWH(0, 0, size.width, bottom);
    layer = context.pushClipRect(
      needsCompositing,
      offset,
      paintedBounds,
      super.paint,
      oldLayer: layer as ClipRectLayer?,
    );
  }
}

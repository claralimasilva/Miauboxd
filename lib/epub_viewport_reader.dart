import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'epub_viewport_book.dart';
import 'local_epub.dart';

/// Where the reader is. [page] and [pages] exist only in page mode.
typedef EpubViewportPlace = ({
  EpubAnchor anchor,
  double fraction,
  EpubViewportMode mode,
  int? page,
  int? pages,
});

class EpubViewportController {
  _EpubViewportReaderState? _state;

  void turn(int delta) =>
      _state?._send(EpubViewportBook.turnMessage(delta.sign));

  void go(EpubAnchor at) {
    final state = _state;
    // Before the book is on screen there is nothing to leave.
    if (state == null || !state._ready) return;
    final message = state.widget.book.goMessage(at, seq: state._jumps + 1);
    if (message == null) return;
    state._jumps++;
    state._send(message);
  }
}

/// Used only by the isolated reader route. One platform view stays mounted for the
/// whole book: turning, changing chapter and changing appearance only send
/// messages to it, so there is nothing to rebuild and no cover to show again.
class EpubViewportReader extends StatefulWidget {
  const EpubViewportReader({
    super.key,
    required this.book,
    required this.look,
    required this.controller,
    required this.onPlace,
    required this.onFailed,
    this.initial = (chapter: 0, paragraph: 0, offset: 0),
    this.onFonts,
    this.onTap,
    this.onEdge,
    this.viewForTesting,
  });

  final EpubViewportBook book;
  final EpubViewportLook look;
  final EpubViewportController controller;
  final EpubAnchor initial;
  final ValueChanged<EpubViewportPlace> onPlace;

  /// The caller decides what to show instead; text is never hidden silently.
  final ValueChanged<String> onFailed;

  /// How many of the book's own fonts are not in use, once it is on screen.
  final ValueChanged<int>? onFonts;
  final ValueChanged<Offset>? onTap;
  final ValueChanged<int>? onEdge;
  final Widget Function(ValueChanged<int> created)? viewForTesting;

  @override
  State<EpubViewportReader> createState() => _EpubViewportReaderState();
}

class _EpubViewportReaderState extends State<EpubViewportReader> {
  MethodChannel? _channel;
  Timer? _guard;
  bool _ready = false;
  bool _failed = false;

  /// Jumps sent. A position reported before the last one arrived is obsolete.
  int _jumps = 0;
  String? _sentLook;
  late EpubViewportLook _look;

  @override
  void initState() {
    super.initState();
    widget.controller._state = this;
    _guard = Timer(const Duration(seconds: 10), () => _fail('timeout'));
  }

  @override
  void didUpdateWidget(EpubViewportReader old) {
    super.didUpdateWidget(old);
    if (old.look.paper != widget.look.paper) {
      unawaited(
        _channel
            ?.invokeMethod<void>('paper', widget.look.paper.toSigned(32))
            .catchError((Object _) {}),
      );
    }
    assert(identical(old.book, widget.book), 'Use a new key for a new book.');
    if (!identical(old.controller, widget.controller)) {
      if (identical(old.controller._state, this)) old.controller._state = null;
      widget.controller._state = this;
    }
  }

  void _fail(String reason) {
    if (_failed || !mounted) return;
    _failed = true;
    _guard?.cancel();
    widget.onFailed(reason);
  }

  void _send(String message) {
    final channel = _channel;
    if (channel == null || _failed) return;
    unawaited(
      channel
          .invokeMethod<void>('send', message)
          .catchError((Object _) => _fail('channel')),
    );
  }

  void _created(int id) {
    if (!mounted) return;
    _channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/$id')
      ..setMethodCallHandler(_receive);
    widget.book.fontMessages.forEach(_send);
    _sentLook = widget.book.lookMessage(_look);
    _send(widget.book.openMessage(_look, widget.initial));
  }

  Future<void> _receive(MethodCall call) async {
    if (!mounted || _failed) return;
    if (call.method == 'gone') return _fail('gone');
    final Object? data;
    try {
      data = jsonDecode(call.arguments as String);
    } catch (_) {
      return _fail('message');
    }
    switch (data) {
      case final Map<String, Object?> data when data['type'] == 'ready':
        _guard?.cancel();
        if (_ready) return;
        setState(() => _ready = true);
        final loaded = data['fonts'];
        final refused = widget.book.fontAliases.where(
          (alias) => loaded is! List || !loaded.contains(alias),
        );
        widget.onFonts?.call(widget.book.missingFonts + refused.length);
      case {'type': 'need', 'chapter': final int chapter}:
        final message = widget.book.chapterMessage(chapter);
        if (message != null) _send(message);
      case {
        'type': 'place',
        'seq': final int seq,
        'chapter': final int chapter,
        'block': final int block,
        'offset': final int offset,
        'mode': final String mode,
        'page': final int? page,
        'pages': final int? pages,
      }:
        if (!_ready || seq != _jumps) return;
        final anchor = widget.book.anchorAt(chapter, block, offset);
        if (anchor == null) return;
        widget.onPlace((
          anchor: anchor,
          fraction: widget.book.fractionAt(chapter, block, offset),
          mode: mode == 'pages'
              ? EpubViewportMode.pages
              : EpubViewportMode.scroll,
          page: page,
          pages: pages,
        ));
      case {'type': 'tap', 'x': final num x, 'y': final num y}:
        widget.onTap?.call(Offset(x.toDouble(), y.toDouble()));
      case {'type': 'edge', 'direction': final int direction}:
        widget.onEdge?.call(direction);
      case {'type': 'failed', 'reason': final String reason}:
        _fail(reason);
    }
  }

  @override
  void dispose() {
    _guard?.cancel();
    _channel?.setMethodCallHandler(null);
    if (identical(widget.controller._state, this)) {
      widget.controller._state = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _look = widget.look.copyWith(
        width: constraints.maxWidth,
        scale: MediaQuery.textScalerOf(context).scale,
      );
      if (_channel != null) {
        final message = widget.book.lookMessage(_look);
        if (message != _sentLook) {
          _sentLook = message;
          _send(message);
        }
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          widget.viewForTesting?.call(_created) ??
              AndroidView(
                viewType: 'com.clara.miauboxd/epub_viewport_view',
                creationParams: widget.look.paper.toSigned(32),
                creationParamsCodec: const StandardMessageCodec(),
                // The document owns swipes, scrolling and text selection.
                gestureRecognizers: {
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
                onPlatformViewCreated: _created,
              ),
          // Only while the book opens; never again after that.
          if (!_ready)
            ColoredBox(
              key: const ValueKey('epub-viewport-cover'),
              color: Color(widget.look.paper),
            ),
        ],
      );
    },
  );
}

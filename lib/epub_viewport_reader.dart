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
  bool navigation,
  bool confirmed,
});

typedef EpubViewportCapture = ({EpubAnchor anchor, double fraction});

/// A bounded diagnostic, not a trace: neither EPUB text nor arbitrary
/// renderer strings may appear in the QA notice.
String epubViewportFailureDiagnostic({
  required bool platformCreated,
  required bool chapterRequested,
  required bool ready,
  required String reason,
}) {
  final stage = ready
      ? 'leitura'
      : chapterRequested
      ? 'capitulo'
      : platformCreated
      ? 'inicializacao'
      : 'plataforma';
  const reasons = {
    'timeout',
    'channel',
    'gone',
    'message',
    'boot',
    'open',
    'look',
    'chapter',
    'place',
  };
  return '$stage/${reasons.contains(reason) ? reason : "outro"}';
}

class EpubViewportController {
  _EpubViewportReaderState? _state;

  Future<EpubViewportCapture?> capturePlace() async => _state?._capturePlace();

  void turn(int delta) {
    final state = _state;
    if (state == null || !state._ready || state._capture != null) return;
    state._send(
      EpubViewportBook.turnMessage(
        delta.sign,
        animate: state._look.animateTurns,
      ),
    );
  }

  void go(EpubAnchor at) {
    final state = _state;
    // Before the book is on screen there is nothing to leave.
    if (state == null || !state._ready || state._capture != null) return;
    final message = state.widget.book.goMessage(at, seq: state._seq + 1);
    if (message == null) return;
    state._seq++;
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
    this.confirmInitial = false,
    this.onFonts,
    this.onFailureDiagnostic,
    this.onTap,
    this.onEdge,
    this.viewForTesting,
  });

  final EpubViewportBook book;
  final EpubViewportLook look;
  final EpubViewportController controller;
  final EpubAnchor initial;
  final bool confirmInitial;
  final ValueChanged<EpubViewportPlace> onPlace;

  /// The caller decides what to show instead; text is never hidden silently.
  final ValueChanged<String> onFailed;
  final ValueChanged<String>? onFailureDiagnostic;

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
  bool _chapterRequested = false;

  /// Jumps and looks sent. A position reported before the last one was applied
  /// is obsolete.
  int _seq = 0;

  int _captureId = 0;
  Completer<EpubViewportCapture?>? _capture;

  Future<EpubViewportCapture?> _capturePlace() async {
    final channel = _channel;
    if (!_ready || _failed || channel == null || _capture != null) {
      return null;
    }
    final id = ++_captureId;
    final pending = Completer<EpubViewportCapture?>();
    _capture = pending;
    unawaited(
      channel
          .invokeMethod<void>(
            'send',
            jsonEncode({'type': 'capture', 'id': id, 'seq': _seq}),
          )
          .catchError((Object _) {
            if (!pending.isCompleted) pending.complete(null);
          }),
    );
    try {
      return await pending.future.timeout(
        const Duration(milliseconds: 400),
        onTimeout: () => null,
      );
    } finally {
      _capture = null;
    }
  }

  /// The page reports its first position before Android has drawn it.
  (int, EpubViewportPlace)? _early;

  /// The renderer accepts at most this many characters in a chapter, and no
  /// page is empty.
  static const _maxPages = 1500000;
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
    widget.onFailureDiagnostic?.call(
      epubViewportFailureDiagnostic(
        platformCreated: _channel != null,
        chapterRequested: _chapterRequested,
        ready: _ready,
        reason: reason,
      ),
    );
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
    _send(
      widget.book.openMessage(
        _look,
        widget.initial,
        confirmInitial: widget.confirmInitial,
      ),
    );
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
    final navigation = data is Map && data['navigation'] == true;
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
        final early = _early;
        _early = null;
        if (early != null && early.$1 == _seq) widget.onPlace(early.$2);
      case {'type': 'need', 'chapter': final int chapter}:
        final message = widget.book.chapterMessage(chapter);
        if (message != null) {
          _chapterRequested = true;
          _send(message);
        }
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
        if (seq != _seq) return;
        final shown = EpubViewportMode.values.asNameMap()[mode];
        final numbered = switch ((shown, page, pages)) {
          (EpubViewportMode.pages, final int page, final int pages) =>
            page >= 0 && page < pages && pages <= _maxPages,
          (EpubViewportMode.scroll, null, null) => true,
          _ => false,
        };
        // Pages can become scrolling when a line does not fit, never the reverse.
        if (!numbered ||
            (shown != _look.mode && shown != EpubViewportMode.scroll)) {
          return;
        }
        final anchor = widget.book.anchorAt(chapter, block, offset);
        if (anchor == null) return;
        final place = (
          anchor: anchor,
          fraction: widget.book.fractionAt(chapter, block, offset),
          mode: shown!,
          page: page,
          pages: pages,
          navigation: navigation,
          confirmed: data['confirmed'] == true,
        );
        if (_ready) {
          widget.onPlace(place);
        } else {
          _early = (seq, place);
        }
      case {
        'type': 'captured',
        'id': final int id,
        'seq': final int seq,
        'at': final Object? at,
      }:
        final pending = _capture;
        if (pending == null ||
            pending.isCompleted ||
            id != _captureId ||
            seq != _seq) {
          return;
        }
        if (at case {
          'chapter': final int chapter,
          'block': final int block,
          'offset': final int offset,
        }) {
          final anchor = widget.book.anchorAt(chapter, block, offset);
          if (anchor != null) {
            pending.complete((
              anchor: anchor,
              fraction: widget.book.fractionAt(chapter, block, offset),
            ));
            return;
          }
        }
        pending.complete(null);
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
    final pending = _capture;
    if (pending != null && !pending.isCompleted) pending.complete(null);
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
          _send(widget.book.lookMessage(_look, seq: ++_seq));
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

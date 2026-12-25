import 'dart:js_interop';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';

import 'epub_renderer_snapshot.dart';
import 'epub_renderer_snapshot_web.dart';

@JS('miauMountIsolatedEpub')
external JSFunction _mount(
  JSObject element,
  JSObject snapshot,
  JSFunction ready,
  JSFunction fallback,
  JSFunction userScroll,
  JSFunction singleTap,
);

@JS('document')
external _BrowserDocument get _document;

@JS()
extension type _BrowserDocument._(JSObject _) implements JSObject {
  external JSObject? get head;
  external _Script createElement(String tag);
}

@JS()
extension type _Head._(JSObject _) implements JSObject {
  external JSObject appendChild(JSObject node);
}

@JS()
extension type _Script._(JSObject _) implements JSObject {
  external set src(String value);
  external set type(String value);
  external set onload(JSFunction value);
  external set onerror(JSFunction value);
}

bool _loaded = false;

Widget buildIsolatedEpubWebSection(
  BuildContext context,
  EpubRendererSnapshot snapshot,
  Widget fallback,
  VoidCallback onUserScroll,
  ValueChanged<Offset> onSingleTap,
) => _IsolatedSection(
  snapshot: snapshot,
  fallback: fallback,
  onUserScroll: onUserScroll,
  onSingleTap: onSingleTap,
);

class _IsolatedSection extends StatefulWidget {
  const _IsolatedSection({
    required this.snapshot,
    required this.fallback,
    required this.onUserScroll,
    required this.onSingleTap,
  });
  final EpubRendererSnapshot snapshot;
  final Widget fallback;
  final VoidCallback onUserScroll;
  final ValueChanged<Offset> onSingleTap;

  @override
  State<_IsolatedSection> createState() => _IsolatedSectionState();
}

class _IsolatedSectionState extends State<_IsolatedSection> {
  JSFunction? _close;
  JSObject? _element;
  bool _ready = false;
  int _generation = 0;

  @override
  void didUpdateWidget(_IsolatedSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.snapshot;
    final b = widget.snapshot;
    if (a.target != b.target ||
        a.theme != b.theme ||
        !listEquals(a.runs, b.runs) ||
        a.faces.length != b.faces.length ||
        a.faces.asMap().entries.any((entry) {
          final other = b.faces[entry.key];
          return entry.value.permission != other.permission ||
              !listEquals(entry.value.bytes, other.bytes);
        })) {
      _begin();
    }
  }

  void _begin() {
    final generation = ++_generation;
    _close?.callAsFunction();
    _close = null;
    _ready = false;
    final element = _element;
    if (element == null) return;
    void start() {
      if (!mounted || generation != _generation) return;
      try {
        _close = _mount(
          element,
          epubSnapshotForWeb(widget.snapshot),
          (() {
            if (mounted && generation == _generation) {
              setState(() => _ready = true);
            }
          }).toJS,
          (() {
            if (mounted && generation == _generation && _ready) {
              setState(() => _ready = false);
            }
          }).toJS,
          (() {
            if (mounted && generation == _generation && _ready) {
              widget.onUserScroll();
            }
          }).toJS,
          ((double x, double y) {
            if (mounted && generation == _generation && _ready) {
              widget.onSingleTap(Offset(x, y));
            }
          }).toJS,
        );
      } catch (_) {
        // A blocked module, missing browser facility, or invalid face stays
        // on the existing reader without changing its marker.
      }
    }

    if (_loaded) {
      start();
      return;
    }
    final head = _document.head;
    if (head == null) return;
    final asset = _document.createElement('script')
      ..type = 'module'
      ..src = 'epub_font_session/bootstrap.mjs'
      ..onload = (() {
        _loaded = true;
        start();
      }).toJS
      ..onerror = (() {}).toJS;
    _Head._(head).appendChild(asset);
  }

  @override
  void dispose() {
    _generation++;
    _close?.callAsFunction();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      ExcludeSemantics(
        excluding: _ready,
        child: IgnorePointer(ignoring: _ready, child: widget.fallback),
      ),
      IgnorePointer(
        ignoring: !_ready,
        child: HtmlElementView.fromTagName(
          tagName: 'div',
          onElementCreated: (element) {
            if (!mounted) return;
            _element = element as JSObject;
            _begin();
          },
        ),
      ),
    ],
  );
}

part of 'local_epub.dart';

typedef EpubAnchor = ({int chapter, int paragraph, int offset});

/// Interpret only the structural subset produced by KOReader for EPUBs.
/// No XPath evaluation, archive path or executable code comes from the server.
EpubAnchor? resolveKoSyncAnchor(
  (Uint8List, List<(String, int)?>, String) input,
) {
  final (bytes, spine, pointer) = input;
  if (pointer.length > 2048 || spine.isEmpty) return null;
  final match = RegExp(
    r'^/body(?:\[1\])?/DocFragment(?:\[([1-9]\d{0,3})\])?/body(?:\[1\])?/(.+)/text\(\)(?:\[([1-9]\d{0,5})\])?\.(\d{1,8})$',
  ).firstMatch(pointer);
  if (match == null) return null;
  final n = int.parse(match[1] ?? '1');
  if (n > spine.length) return null;
  final entry = spine[n - 1];
  if (entry == null) return null;
  final trace = _AnchorTrace(
    match[2]!.split('/'),
    int.parse(match[3] ?? '1'),
    int.parse(match[4]!),
  );
  try {
    // Replay only the selected XHTML through the same sanitizer, with no
    // external CSS or fonts. Styles do not change the paragraph boundaries.
    _chapter(
      _EpubZip(bytes).read(entry.$1),
      entry.$1,
      (_) => null,
      (_, _, _) => null,
      trace,
    );
  } catch (_) {
    return null;
  }
  final hit = trace.hit;
  if (hit == null) return null;
  return (chapter: entry.$2, paragraph: hit.$1, offset: hit.$2);
}

class _AnchorTrace {
  _AnchorTrace(this.path, this.textIndex, this.offset);
  final List<String> path;
  final int textIndex;
  final int offset;
  XmlNode? node;
  int? pending;
  (int, int)? hit;

  void resolve(XmlElement body) {
    if (path.length > 64) return;
    final step = RegExp(
      r'^([a-zA-Z][a-zA-Z0-9_-]{0,63})(?:\[([1-9]\d{0,5})\])?$',
    );
    var parent = body;
    for (final component in path) {
      final match = step.firstMatch(component);
      if (match == null) return;
      final name = match[1]!.toLowerCase();
      final index = int.parse(match[2] ?? '1');
      final child = parent.childElements
          .where((e) => e.name.local.toLowerCase() == name)
          .elementAtOrNull(index - 1);
      if (child == null) return;
      parent = child;
    }
    node = parent.children
        .where((child) => child is XmlText || child is XmlCDATA)
        .elementAtOrNull(textIndex - 1);
  }

  bool observes(Object? candidate, int paragraph) => identical(candidate, node);

  void observe(XmlNode candidate, String prefix, String text, int paragraph) =>
      record(prefix, text);

  void record(String prefix, String text) {
    // crengine positions are Unicode code points, not UTF-16 code units.
    final normalized = text.replaceAll(RegExp(r'[\t\r\n ]+'), ' ');
    if (offset > normalized.runes.length) return;
    final leading =
        prefix + String.fromCharCodes(normalized.runes.take(offset));
    final clean = leading.replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trimLeft();
    pending = clean.runes.length;
  }

  void reset() => pending = null;

  void flush(int paragraph, String line) {
    final at = pending;
    if (at != null) hit = (paragraph, at.clamp(0, line.runes.length - 1));
  }
}

/// Convert a sanitized bookmark to a KOReader structural XPointer. The
/// original XHTML and exact spine occurrence are authoritative. No guess is
/// returned if whitespace normalization cannot be inverted and verified.
String? encodeKoSyncAnchor(
  (Uint8List, List<(String, int)?>, EpubAnchor) input,
) {
  final (bytes, spine, target) = input;
  if (target.chapter < 0 || target.paragraph < 0 || target.offset < 0) {
    return null;
  }
  final matches = spine.indexed
      .where((entry) => entry.$2?.$2 == target.chapter)
      .toList();
  if (matches.length != 1) return null;
  final (index, entry) = matches.single;
  final path = entry!.$1;
  final trace = _ReverseAnchorTrace(target, index + 1);
  try {
    _chapter(
      _EpubZip(bytes).read(path),
      path,
      (_) => null,
      (_, _, _) => null,
      trace,
    );
    final pointer = trace.pointer;
    if (pointer == null || pointer.length > 2048) return null;
    return resolveKoSyncAnchor((bytes, spine, pointer)) == target
        ? pointer
        : null;
  } catch (_) {
    return null;
  }
}

class _ReverseAnchorTrace extends _AnchorTrace {
  _ReverseAnchorTrace(this.target, this.fragment) : super(const [], 1, 0);
  final EpubAnchor target;
  final int fragment;
  XmlElement? _body;
  String? _candidate;
  String? pointer;
  int _observed = 0;

  @override
  void resolve(XmlElement body) => _body = body;

  @override
  bool observes(Object? candidate, int paragraph) =>
      paragraph == target.paragraph &&
      candidate is XmlNode &&
      _observed < 512 &&
      _candidate == null &&
      pointer == null;

  @override
  void observe(XmlNode candidate, String prefix, String text, int paragraph) {
    _observed++;
    if (prefix.length + text.length > 128 * 1024) {
      _observed = 512;
      return;
    }
    final normalized = text.replaceAll(RegExp(r'[\t\r\n ]+'), ' ');
    final runes = normalized.runes.toList(growable: false);
    int mapped(int offset) =>
        (prefix + String.fromCharCodes(runes.take(offset)))
            .replaceAll(RegExp(r'[\s\u00a0]+'), ' ')
            .trimLeft()
            .runes
            .length;
    if (mapped(0) > target.offset || mapped(runes.length) < target.offset) {
      return;
    }
    var low = 0;
    var high = runes.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (mapped(mid) < target.offset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    if (low >= runes.length || mapped(low) != target.offset) return;
    final body = _body;
    if (body == null) return;
    _candidate = _pointerPath(body, candidate, low);
  }

  String? _pointerPath(XmlElement body, XmlNode targetNode, int offset) {
    final parent = targetNode.parent;
    if (parent is! XmlElement || identical(parent, body)) return null;
    final textNodes = parent.children
        .where((n) => n is XmlText || n is XmlCDATA)
        .toList();
    final textIndex = textNodes.indexWhere((n) => identical(n, targetNode)) + 1;
    if (textIndex < 1 || textIndex > 999999 || offset > 99999999) return null;
    final segments = <String>[];
    XmlElement element = parent;
    while (!identical(element, body)) {
      if (segments.length >= 64) return null;
      final name = element.name.local.toLowerCase();
      if (!RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(name)) return null;
      final ancestor = element.parent;
      if (ancestor is! XmlElement) return null;
      final siblings = ancestor.childElements
          .where((e) => e.name.local.toLowerCase() == name)
          .toList();
      final index = siblings.indexWhere((e) => identical(e, element)) + 1;
      if (index < 1 || index > 999999) return null;
      segments.add('$name[$index]');
      element = ancestor;
    }
    if (segments.isEmpty) return null;
    return '/body[1]/DocFragment[$fragment]/body[1]/'
        '${segments.reversed.join('/')}/text()[$textIndex].$offset';
  }

  @override
  void reset() => _candidate = null;

  @override
  void flush(int paragraph, String line) {
    if (paragraph == target.paragraph &&
        target.offset < line.runes.length &&
        _candidate != null) {
      pointer = _candidate;
    }
    _candidate = null;
  }
}

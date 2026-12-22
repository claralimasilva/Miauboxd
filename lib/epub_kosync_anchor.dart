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
    r'^/body/DocFragment(?:\[([1-9]\d{0,3})\])?/body/(.+)/text\(\)(?:\[([1-9]\d{0,5})\])?\.(\d{1,8})$',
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

  void record(String prefix, String text) {
    // crengine positions are Unicode code points, not UTF-16 code units.
    final normalized = text.replaceAll(RegExp(r'[\t\r\n ]+'), ' ');
    if (offset > normalized.runes.length) return;
    final leading =
        prefix + String.fromCharCodes(normalized.runes.take(offset));
    final clean = leading.replaceAll(RegExp(r'[\s\u00a0]+'), ' ').trimLeft();
    pending = clean.runes.length;
  }

  void flush(int paragraph, String line) {
    final at = pending;
    if (at != null) hit = (paragraph, at.clamp(0, line.runes.length - 1));
  }
}

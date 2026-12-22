import 'package:html/parser.dart' as html;

/// Normalize human-readable catalog metadata without rendering source HTML.
/// Keep paragraphs (and meaningful plain-text line breaks), decode entities,
/// and remove non-content nodes. This is not used for URLs or identity fields.
String cleanCatalogSynopsis(Object? value) {
  if (value is! String || value.trim().isEmpty || value.trim() == 'N/A') {
    return '';
  }
  final withBreaks = value
      .replaceAll(RegExp(r'<\s*br\b[^>]*>', caseSensitive: false), '\n')
      .replaceAll(
        RegExp(r'</\s*(?:p|div|li|h[1-6])\s*>', caseSensitive: false),
        '\n\n',
      );
  final fragment = html.parseFragment(withBreaks);
  for (final element in fragment.querySelectorAll(
    'script, style, template, noscript',
  )) {
    element.remove();
  }
  return (fragment.text ?? '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(RegExp(r'[\t\u00a0\u202f ]+'), ' ')
      .split('\n')
      .map((line) => line.trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

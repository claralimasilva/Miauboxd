/// Parses a bounded CSS subset into inert, typed values. No browser or URLs.
class LocalBookCss {
  static const maxSheetBytes = 24 * 1024;
  static final _comments = RegExp(r'/\*.*?\*/', dotAll: true);
  static final _rules = RegExp(r'\s*(?:@[^{};]*;|([^{}]+)\{)');
  static final _name = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,47}$');

  static List<(String, int, Map<String, Object>)> parse(String sheet) {
    if (sheet.length > maxSheetBytes) return const [];
    sheet = sheet.replaceAll(_comments, '');
    final rules = <(String, int, Map<String, Object>)>[];
    var cursor = 0;
    while (cursor < sheet.length && rules.length < 96) {
      final match = _rules.matchAsPrefix(sheet, cursor);
      if (match == null) break;
      cursor = match.end;
      final prelude = match[1]?.trim();
      if (prelude == null) continue;
      var depth = 1;
      final start = cursor;
      while (cursor < sheet.length && depth != 0) {
        final unit = sheet.codeUnitAt(cursor++);
        if (unit == 123) depth++;
        if (unit == 125) depth--;
      }
      if (depth != 0) break;
      final value = declarations(sheet.substring(start, cursor - 1));
      if (value.isEmpty) continue;
      for (final component in prelude.split(',').take(16)) {
        final selector = component.trim().split('.');
        if (selector.length > 2) continue;
        final hasTag = selector.first.isNotEmpty;
        if ((!hasTag && selector.length == 1) ||
            (hasTag && !_name.hasMatch(selector.first)) ||
            (selector.length == 2 && !_name.hasMatch(selector.last))) {
          continue;
        }
        selector[0] = selector.first.toLowerCase();
        final weight = (hasTag ? 1 : 0) + (selector.length == 2 ? 10 : 0);
        rules.add((selector.join('.'), weight, value));
        if (rules.length == 96) break;
      }
    }
    return rules;
  }

  static Map<String, Object> resolve(
    List<(String, int, Map<String, Object>)> rules,
    String tag,
    String? classes,
    String? inline,
    Map<String, Object> inherited,
  ) {
    if (rules.isEmpty && inline == null && inherited.isEmpty) return const {};
    final result = <String, Object>{...inherited}
      ..remove('margin-top')
      ..remove('margin-bottom')
      ..remove('margin-left')
      ..remove('margin-right');
    final names = <String>{tag};
    if (classes != null && classes.length < 1024) {
      for (final c in classes.split(RegExp(r'\s+')).take(32)) {
        if (_name.hasMatch(c)) names.addAll(['.$c', '$tag.$c']);
      }
    }
    final precedence = <String, int>{};
    for (final (selector, weight, value) in rules) {
      if (!names.contains(selector)) continue;
      for (final entry in value.entries) {
        if ((precedence[entry.key] ?? 0) <= weight) {
          result[entry.key] = entry.value;
          precedence[entry.key] = weight;
        }
      }
    }
    if (inline != null) result.addAll(declarations(inline));
    return result;
  }

  static Map<String, Object> declarations(String input) {
    if (input.length > 4096 || input.contains('{') || input.contains('}')) {
      return const {};
    }
    final result = <String, Object>{};
    for (final line in input.replaceAll(_comments, '').split(';').take(48)) {
      final separator = line.indexOf(':');
      if (separator < 0) continue;
      final key = line.substring(0, separator).trim().toLowerCase();
      final raw = line.substring(separator + 1).trim().toLowerCase();
      if (raw.length > 120) continue;
      final value = switch (key) {
        'color' || 'background-color' => _color(raw),
        'font-family' =>
          raw
              .split(',')
              .map((part) => part.trim())
              .where(const {'serif', 'sans-serif', 'monospace'}.contains)
              .firstOrNull,
        'text-align' =>
          const {
                'left',
                'right',
                'center',
                'justify',
                'start',
                'end',
              }.contains(raw)
              ? raw
              : null,
        'line-height' => _lineHeight(raw),
        'text-indent' => _length(raw, 36),
        'margin-top' ||
        'margin-bottom' ||
        'margin-left' ||
        'margin-right' => _length(raw, 24),
        _ => null,
      };
      if (value != null) result[key] = value;
    }
    return result;
  }

  static double? _lineHeight(String value) {
    final match = RegExp(
      r'^([0-9]{1,3}(?:\.[0-9]{1,3})?)(em|%)?$',
    ).firstMatch(value);
    if (match == null) return null;
    final number = double.parse(match[1]!);
    return (match[2] == '%' ? number / 100 : number).clamp(1.2, 2.2).toDouble();
  }

  static double? _length(String value, double max) {
    final match = RegExp(
      r'^([0-9]{1,4}(?:\.[0-9]{1,3})?)(px|em|rem)?$',
    ).firstMatch(value);
    if (match == null) return null;
    final number = double.parse(match[1]!);
    if (number != 0 && match[2] == null) return null;
    return (match[2] == 'px' ? number : number * 16).clamp(0.0, max).toDouble();
  }

  static int? _color(String value) {
    const named = {
      'black': 0xFF000000,
      'white': 0xFFFFFFFF,
      'red': 0xFFFF0000,
      'green': 0xFF008000,
      'blue': 0xFF0000FF,
      'gray': 0xFF808080,
      'grey': 0xFF808080,
      'navy': 0xFF000080,
      'maroon': 0xFF800000,
      'purple': 0xFF800080,
    };
    if (RegExp(r'^#[0-9a-f]{6}$').hasMatch(value)) {
      return int.parse('ff' + value.substring(1), radix: 16);
    }
    if (RegExp(r'^#[0-9a-f]{3}$').hasMatch(value)) {
      final expanded = value.substring(1).split('').map((c) => '$c$c').join();
      return int.parse('ff$expanded', radix: 16);
    }
    return named[value];
  }
}

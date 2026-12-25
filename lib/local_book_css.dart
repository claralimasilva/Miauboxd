typedef LocalBookRelativeLength = ({double amount, bool percent});

/// Parses a bounded CSS subset into inert, typed values. No browser or URLs.
class LocalBookCss {
  static const maxSheetBytes = 24 * 1024;
  // Ordered compatible alternatives for EPUB font selection.
  static const fontFallbacksKey = 'miau-font-fallbacks';
  static final _comments = RegExp(r'/\*.*?\*/', dotAll: true);
  static final _rules = RegExp(r'\s*(?:@[^{};]*;|([^{}]+)\{)');
  static final _name = RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{0,47}$');

  static Iterable<(String, String)> _blocks(String sheet) sync* {
    if (sheet.length > maxSheetBytes) return;
    sheet = sheet
        .replaceFirst(RegExp(r'^\uFEFF'), '')
        .replaceAll(_comments, '');
    var cursor = 0;
    while (cursor < sheet.length) {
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
      yield (prelude, sheet.substring(start, cursor - 1));
    }
  }

  static const _genericFamilies = {'serif', 'sans-serif', 'monospace'};

  static String? _faceName(String raw) {
    var value = raw.trim();
    if (value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"))) {
      value = value.substring(1, value.length - 1);
    }
    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9 _-]{0,63}$').hasMatch(value)) return null;
    return value.toLowerCase();
  }

  // Only bundled SFNT candidates are returned. Local names and other source
  // formats are ignored, leaving the next source in the same rule available.
  static Iterable<(String, List<String>, int)> embeddedFaces(
    String sheet,
  ) sync* {
    for (final (selector, body) in _blocks(sheet).take(96)) {
      if (selector.toLowerCase() != '@font-face' ||
          body.length > 1024 ||
          body.contains('{') ||
          body.contains('}')) {
        continue;
      }
      final fields = <String, String>{};
      var invalid = false;
      for (final part in body.split(';')) {
        if (part.trim().isEmpty) continue;
        final colon = part.indexOf(':');
        if (colon <= 0) {
          invalid = true;
          break;
        }
        final key = part.substring(0, colon).trim().toLowerCase();
        if (!const {
              'font-family',
              'src',
              'font-style',
              'font-weight',
            }.contains(key) ||
            fields.containsKey(key)) {
          invalid = true;
          break;
        }
        fields[key] = part.substring(colon + 1).trim();
      }
      final weight = _fontWeight(
        fields['font-weight']?.toLowerCase() ?? 'normal',
      );
      if (invalid ||
          !const {
            null,
            'normal',
          }.contains(fields['font-style']?.toLowerCase()) ||
          weight == null ||
          (weight != 400 && weight != 700)) {
        continue;
      }
      final name = _faceName(fields['font-family'] ?? '');
      if (name == null || _genericFamilies.contains(name)) continue;
      final source = RegExp(
        r"""^url\(\s*(?:"([^"\\]+)"|'([^'\\]+)'|([^\s"'()\\]+))\s*\)(?:\s+format\(\s*(?:"(truetype|opentype)"|'(truetype|opentype)'|(truetype|opentype))\s*\))?$""",
        caseSensitive: false,
      );
      final hrefs = <String>[];
      for (final item
          in (fields['src'] ?? '')
              .split(RegExp(r',\s*(?=(?:url|local)\()', caseSensitive: false))
              .take(8)) {
        final match = source.firstMatch(item.trim());
        final href = match?[1] ?? match?[2] ?? match?[3];
        if (href != null && href.length <= 220) hrefs.add(href);
      }
      if (hrefs.isNotEmpty) yield (name, hrefs, weight);
    }
  }

  static List<(String, int, Map<String, Object>)> parse(
    String sheet, {
    Map<String, String> fonts = const {},
    bool includeFontFallbacks = false,
  }) {
    final rules = <(String, int, Map<String, Object>)>[];
    for (final (prelude, body) in _blocks(sheet)) {
      final value = declarations(
        body,
        fonts: fonts,
        includeFontFallbacks: includeFontFallbacks,
      );
      if (rules.length == 96) break;
      if (value.isEmpty) continue;
      for (final component in prelude.split(',').take(16)) {
        final pieces = component
            .replaceAll('>', ' > ')
            .trim()
            .split(RegExp(r'\s+'));
        if (pieces.where((piece) => piece != '>').length > 3 ||
            pieces.first == '>' ||
            pieces.last == '>') {
          continue;
        }
        final selectors = <String>[];
        var weight = 0;
        for (final piece in pieces) {
          if (piece == '>') {
            if (selectors.lastOrNull == '>') break;
            selectors.add(piece);
            continue;
          }
          final selector = piece.split('.');
          if (selector.length > 2) break;
          final hasTag = selector.first.isNotEmpty;
          if ((!hasTag && selector.length == 1) ||
              (hasTag && !_name.hasMatch(selector.first)) ||
              (selector.length == 2 && !_name.hasMatch(selector.last))) {
            break;
          }
          selector[0] = selector.first.toLowerCase();
          weight += (hasTag ? 1 : 0) + (selector.length == 2 ? 10 : 0);
          selectors.add(selector.join('.'));
        }
        if (selectors.length != pieces.length) continue;
        rules.add((selectors.join(' '), weight, value));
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
    Map<String, Object> inherited, {
    Map<String, String> fonts = const {},
    List<Set<String>> ancestors = const [],
    bool includeFontFallbacks = false,
  }) {
    if (rules.isEmpty && inline == null && inherited.isEmpty) return const {};
    final result = <String, Object>{...inherited}
      ..remove('margin-top')
      ..remove('margin-bottom')
      ..remove('margin-left')
      ..remove('margin-right');
    final names = selectorNames(tag, classes);
    final precedence = <String, int>{};
    for (final (selector, weight, value) in rules) {
      final selectors = selector.split(' ');
      if (!names.contains(selectors.last)) continue;
      var ancestor = 0;
      var matches = true;
      var direct = false;
      for (final wanted in selectors.reversed.skip(1)) {
        if (wanted == '>') {
          direct = true;
          continue;
        }
        while (!direct &&
            ancestor < ancestors.length &&
            !ancestors[ancestor].contains(wanted)) {
          ancestor++;
        }
        if (ancestor == ancestors.length ||
            !ancestors[ancestor].contains(wanted)) {
          matches = false;
          break;
        }
        ancestor++;
        direct = false;
      }
      if (!matches) continue;
      for (final entry in value.entries) {
        if ((precedence[entry.key] ?? 0) <= weight) {
          result[entry.key] = entry.value;
          precedence[entry.key] = weight;
        }
      }
    }
    if (inline != null) {
      result.addAll(
        declarations(
          inline,
          fonts: fonts,
          includeFontFallbacks: includeFontFallbacks,
        ),
      );
    }
    // Resolve relative font-size against the *parent* once, after cascade.
    final ownSize = result['font-size'];
    if (ownSize is LocalBookRelativeLength) {
      final inheritedSize = inherited['font-size'];
      final parentSize = inheritedSize is double ? inheritedSize : 1.0;
      result['font-size'] = (parentSize * ownSize.amount)
          .clamp(0.5, 3.0)
          .toDouble();
    }
    return result;
  }

  static Set<String> selectorNames(String tag, String? classes) {
    final names = <String>{tag};
    if (classes != null && classes.length < 1024) {
      for (final c in classes.split(RegExp(r'\s+')).take(32)) {
        if (_name.hasMatch(c)) names.addAll(['.$c', '$tag.$c']);
      }
    }
    return names;
  }

  static Map<String, Object> declarations(
    String input, {
    Map<String, String> fonts = const {},
    bool includeFontFallbacks = false,
  }) {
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
      if (key == 'margin') {
        final lengths = raw
            .split(RegExp(r'\s+'))
            .map(_marginLength)
            .toList();
        if (lengths.isEmpty || lengths.length > 4 || lengths.contains(null)) {
          continue;
        }
        result['margin-top'] = lengths.first!;
        result['margin-right'] = (lengths.length > 1
            ? lengths[1]
            : lengths.first)!;
        result['margin-bottom'] = (lengths.length > 2
            ? lengths[2]
            : lengths.first)!;
        result['margin-left'] = (lengths.length > 3
            ? lengths[3]
            : result['margin-right'])!;
        continue;
      }
      final value = switch (key) {
        'color' || 'background-color' => _color(raw),
        'font-family' =>
          raw
              .split(',')
              .map(_faceName)
              .whereType<String>()
              .map(
                (name) => _genericFamilies.contains(name) ? name : fonts[name],
              )
              .whereType<String>()
              .firstOrNull,
        'font-weight' => _fontWeight(raw),
        'font-size' => _fontSize(raw),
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
        'margin-right' => _marginLength(raw),
        _ => null,
      };
      if (value != null) {
        result[key] = value;
        if (includeFontFallbacks && key == 'font-family') {
          final alternatives = <String>[];
          // Keep the generic terminal fallback after any bundled choices.
          for (final family
              in raw.split(',').map(_faceName).whereType<String>()) {
            if (_genericFamilies.contains(family)) {
              alternatives.add(family);
              break;
            }
            final alias = fonts[family];
            if (alias != null && !alternatives.contains(alias)) {
              alternatives.add(alias);
            }
          }
          result[fontFallbacksKey] = alternatives;
        }
      }
    }
    return result;
  }

  static int? _fontWeight(String value) => switch (value) {
    'normal' || '400' => 400,
    'bold' || '700' => 700,
    '100' ||
    '200' ||
    '300' ||
    '500' ||
    '600' ||
    '800' ||
    '900' => int.parse(value),
    _ => null,
  };

  static double? _lineHeight(String value) {
    final match = RegExp(r'^([0-9]{1,3}(?:\.[0-9]{1,3})?)(em|%)?$')
        .firstMatch(value);
    if (match == null) return null;
    final number = double.parse(match[1]!);
    final ratio = match[2] == '%' ? number / 100 : number;
    return ratio < 1.0 ? 1.2 : ratio.clamp(1.0, 2.2).toDouble();
  }

  // Keep these lengths inert, not CSS strings. Percent margins are relative
  // to containing-block width; em margins use the element's actual font size.
  static LocalBookRelativeLength? _relative(String value) {
    final match = RegExp(r'^([0-9]{1,3}(?:\.[0-9]{1,3})?)(em|%)$')
        .firstMatch(value);
    if (match == null) return null;
    final percent = match[2] == '%';
    final amount = double.parse(match[1]!) / (percent ? 100 : 1);
    return (amount: amount, percent: percent);
  }

  static LocalBookRelativeLength? _fontSize(String value) {
    final length = _relative(value);
    if (length == null || length.amount < 0.5 || length.amount > 3) {
      return null;
    }
    return length;
  }

  static Object? _marginLength(String value) {
    final length = _relative(value);
    if (length == null) return _length(value, 24);
    if (length.amount > (length.percent ? 0.5 : 4.0)) return null;
    return length;
  }

  static double resolveMargin(
    Object? value, {
    required double fontSize,
    required double contentWidth,
    required double limit,
    double fallback = 0,
  }) {
    final pixels = switch (value) {
      LocalBookRelativeLength length =>
        length.amount * (length.percent ? contentWidth : fontSize),
      num number => number.toDouble(),
      _ => fallback,
    };
    return pixels.clamp(0.0, limit).toDouble();
  }

  static double? _length(String value, double max) {
    final match = RegExp(r'^([0-9]{1,4}(?:\.[0-9]{1,3})?)(px|em|rem)?$')
        .firstMatch(value);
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
      return int.parse('ff${value.substring(1)}', radix: 16);
    }
    if (RegExp(r'^#[0-9a-f]{3}$').hasMatch(value)) {
      final expanded = value.substring(1).split('').map((c) => '$c$c').join();
      return int.parse('ff$expanded', radix: 16);
    }
    return named[value];
  }
}

import 'dart:convert';
import 'dart:math' as math;

import 'epub_renderer_snapshot.dart';
import 'local_book_css.dart';
import 'local_epub.dart';

/// Messages for the single-document EPUB renderer in `assets/epub_viewport`,
/// used only by the isolated reader route. It only carries text and
/// style values already cleaned by [LocalEpub], never EPUB markup or paths.
enum EpubViewportMode { pages, scroll }

class EpubViewportLook {
  const EpubViewportLook({
    this.mode = EpubViewportMode.pages,
    this.font = 18,
    this.leading,
    this.side = 18,
    this.top = 24,
    this.bottom = 32,
    this.ink = 0xff000000,
    this.paper = 0xffffffff,
    this.dark = false,
    this.bookStyle = true,
    this.scale = _unscaled,
    this.width = 360,
  });

  final EpubViewportMode mode;
  final double font, side, top, bottom;

  /// Chosen line spacing; null keeps the book's own.
  final double? leading;
  final int ink, paper;
  final bool dark;

  /// The book's fonts, colours and alignment. Turning it off leaves plain text.
  final bool bookStyle;

  /// The system text scaler, which is not linear on Android.
  final double Function(double) scale;

  /// Page width, only for the book margins written in percent.
  final double width;

  static double _unscaled(double value) => value;

  EpubViewportLook copyWith({
    EpubViewportMode? mode,
    double? font,
    double? Function()? leading,
    double? side,
    int? ink,
    int? paper,
    bool? dark,
    bool? bookStyle,
    double Function(double)? scale,
    double? width,
  }) => EpubViewportLook(
    mode: mode ?? this.mode,
    font: font ?? this.font,
    leading: leading == null ? this.leading : leading(),
    side: side ?? this.side,
    top: top,
    bottom: bottom,
    ink: ink ?? this.ink,
    paper: paper ?? this.paper,
    dark: dark ?? this.dark,
    bookStyle: bookStyle ?? this.bookStyle,
    scale: scale ?? this.scale,
    width: width ?? this.width,
  );
}

class EpubViewportBook {
  EpubViewportBook._(
    this.book,
    this._styles,
    this._blockStyles,
    this._aliases,
    this.missingFonts,
    this._before,
  );

  static const _maxFontBytes = 3 * 1024 * 1024;

  factory EpubViewportBook(LocalEpub book) {
    final styles = <(LocalEpubBlock, Map<String, Object>)>[];
    final known = <String, int>{};
    final blockStyles = <List<int>>[];
    final use = <String, int>{};
    final before = <int>[0];
    for (final chapter in book.chapters) {
      final row = <int>[];
      var length = 0;
      for (final (i, text) in chapter.paragraphs.indexed) {
        final css = chapter.css[i];
        final keys = css.keys.toList()..sort();
        final key =
            '${chapter.blocks[i].name}|'
            '${[for (final k in keys) '$k=${css[k]}'].join(';')}';
        row.add(
          known.putIfAbsent(key, () {
            styles.add((chapter.blocks[i], css));
            return styles.length - 1;
          }),
        );
        if (css['font-family'] case final String family
            when family.startsWith('miau-')) {
          use.update(
            family,
            (n) => n + text.length,
            ifAbsent: () => text.length,
          );
        }
        length += text.length;
      }
      blockStyles.add(row);
      before.add(before.last + length);
    }
    // Fonts are sent once for the whole book, the most used ones first.
    final ordered = use.keys.toList()
      ..sort((a, b) => use[b]!.compareTo(use[a]!));
    final aliases = <String, String>{};
    var room = _maxFontBytes;
    for (final family in ordered) {
      final asset = book.temporaryFonts[family];
      if (asset == null || aliases.length == 6 || asset.bytes.length > room) {
        continue;
      }
      room -= asset.bytes.length;
      aliases[family] = 'MiauFace${aliases.length + 1}';
    }
    return EpubViewportBook._(
      book,
      styles,
      blockStyles,
      aliases,
      ordered.where((family) => !aliases.containsKey(family)).length,
      before,
    );
  }

  final LocalEpub book;
  final List<(LocalEpubBlock, Map<String, Object>)> _styles;
  final List<List<int>> _blockStyles;
  final Map<String, String> _aliases;
  final List<int> _before;

  /// Fonts the book uses but the renderer will not receive.
  final int missingFonts;
  int get fontCount => _aliases.length;

  /// One message per font, sent a single time when the book opens.
  Iterable<String> get fontMessages sync* {
    for (final MapEntry(:key, :value) in _aliases.entries) {
      final EpubTemporaryAsset font = book.temporaryFonts[key]!;
      yield jsonEncode({
        'type': 'font',
        'alias': value,
        'permission': font.permission,
        'data': base64Encode(font.bytes),
      });
    }
  }

  String openMessage(EpubViewportLook look, EpubAnchor at) => jsonEncode({
    'type': 'open',
    'count': book.chapters.length,
    'at': _place(at),
    ..._look(look),
  });

  String lookMessage(EpubViewportLook look) =>
      jsonEncode({'type': 'look', ..._look(look)});

  String goMessage(EpubAnchor at) =>
      jsonEncode({'type': 'go', 'at': _place(at)});

  static String turnMessage(int delta, {bool animate = true}) =>
      jsonEncode({'type': 'turn', 'delta': delta, 'animate': animate});

  String? chapterMessage(int index) {
    if (index < 0 || index >= book.chapters.length) return null;
    final chapter = book.chapters[index];
    return jsonEncode({
      'type': 'chapter',
      'index': index,
      'blocks': [
        for (final (i, text) in chapter.paragraphs.indexed)
          [
            text,
            switch (chapter.blocks[i]) {
              LocalEpubBlock.prose || LocalEpubBlock.verse => 0,
              LocalEpubBlock.heading => 1,
              LocalEpubBlock.quotation => 2,
              LocalEpubBlock.listItem => 3,
            },
            _blockStyles[index][i],
          ],
      ],
    });
  }

  /// Browser offsets are UTF-16; [EpubAnchor] counts code points, which is
  /// what the KOReader pointer conversion already expects.
  EpubAnchor? anchorAt(int chapter, int block, int utf16) {
    if (chapter < 0 || chapter >= book.chapters.length) return null;
    final paragraphs = book.chapters[chapter].paragraphs;
    if (block < 0 || block >= paragraphs.length) return null;
    final text = paragraphs[block];
    if (utf16 < 0 || utf16 >= text.length) return null;
    return (
      chapter: chapter,
      paragraph: block,
      offset: text.substring(0, utf16).runes.length,
    );
  }

  double fractionAt(int chapter, int block, int utf16) {
    final paragraphs = book.chapters[chapter].paragraphs;
    var at = _before[chapter] + utf16;
    for (var i = 0; i < block; i++) {
      at += paragraphs[i].length;
    }
    return _before.last == 0 ? 0 : at / _before.last;
  }

  Map<String, Object> _place(EpubAnchor at) {
    final chapter = at.chapter.clamp(0, book.chapters.length - 1);
    final paragraphs = book.chapters[chapter].paragraphs;
    final block = at.paragraph.clamp(0, paragraphs.length - 1);
    final utf16 = chapter == at.chapter && block == at.paragraph
        ? String.fromCharCodes(paragraphs[block].runes.take(at.offset)).length
        : 0;
    return {'chapter': chapter, 'block': block, 'offset': utf16};
  }

  Map<String, Object> _look(EpubViewportLook look) => {
    'mode': look.mode.name,
    'theme': {
      'side': look.side,
      'top': look.top,
      'bottom': look.bottom,
      'leading': look.leading ?? 1.65,
      'ink': look.ink,
      'paper': look.paper,
      'dark': look.dark,
    },
    'styles': [for (final (block, css) in _styles) _style(look, block, css)],
  };

  Map<String, Object?> _style(
    EpubViewportLook look,
    LocalEpubBlock block,
    Map<String, Object> css,
  ) {
    final heading = block == LocalEpubBlock.heading;
    final prose = block == LocalEpubBlock.prose;
    final size = look
        .scale(
          look.font * ((css['font-size'] as double?) ?? (heading ? 1.25 : 1)),
        )
        .clamp(6.0, 200.0);
    final content = math.max(0.0, look.width - 2 * look.side);
    double margin(String edge, double limit, [double fallback = 0]) =>
        LocalBookCss.resolveLength(
          css['margin-$edge'],
          fontSize: size,
          contentWidth: content,
          limit: limit,
          fallback: fallback,
        );
    final family = css['font-family'] as String?;
    final generic = [
      family,
      ...?css[LocalBookCss.fontFallbacksKey] as List<String>?,
    ].where(EpubRendererSnapshot.genericFamilies.contains).firstOrNull;
    final italic = const {'italic', 'oblique'}.contains(css['font-style']);
    final (ink, paper) = _colors(look, css);
    final below = margin('bottom', 96, look.font * .65);
    return {
      'size': size,
      'weight': (css['font-weight'] as int?) ?? (heading ? 700 : 400),
      'face': look.bookStyle ? _aliases[family] : null,
      'generic': look.bookStyle ? generic : null,
      'italic': italic,
      'align': look.bookStyle ? css['text-align'] : null,
      'indent': LocalBookCss.resolveLength(
        css['text-indent'],
        fontSize: size,
        contentWidth: content,
        limit: content / 4,
      ),
      'top': margin('top', 96),
      'right': prose ? 0.0 : margin('right', 12),
      'bottom': prose ? math.max(below, look.font * .25) : below,
      'left': prose ? 0.0 : margin('left', 12),
      'leading': look.leading == null
          ? (css['line-height'] as num?)?.toDouble().clamp(1.0, 2.2)
          : null,
      'ink': ink,
      'paper': paper,
    };
  }

  /// Book colours only on light paper and only when they stay readable.
  static (int?, int?) _colors(EpubViewportLook look, Map<String, Object> css) {
    final ink = css['color'] as int?;
    final paper = css['background-color'] as int?;
    if (!look.bookStyle || look.dark || (ink == null && paper == null)) {
      return (null, null);
    }
    double light(int argb) {
      double part(int shift) {
        final v = (argb >> shift & 255) / 255;
        return v <= .03928
            ? v / 12.92
            : math.pow((v + .055) / 1.055, 2.4).toDouble();
      }

      return .2126 * part(16) + .7152 * part(8) + .0722 * part(0) + .05;
    }

    final a = light(ink ?? look.ink), b = light(paper ?? look.paper);
    return math.max(a, b) / math.min(a, b) >= 4.5 ? (ink, paper) : (null, null);
  }
}

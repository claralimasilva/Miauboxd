import 'dart:convert';
import 'dart:math' as math;

import 'epub_renderer_snapshot.dart';
import 'local_book_css.dart';
import 'local_epub.dart';

/// Messages for the single-document EPUB renderer in `assets/epub_viewport`,
/// used only by the isolated reader route. It only carries text and
/// style values already cleaned by [LocalEpub], never EPUB markup or paths.
enum EpubViewportMode { pages, scroll }

const epubViewportLanguages = <String, String>{
  'auto': 'Idioma do livro',
  'pt-BR': 'Português (Brasil)',
  'pt-PT': 'Português (Portugal)',
  'en-US': 'Inglês (EUA)',
  'en-GB': 'Inglês (Reino Unido)',
  'es': 'Espanhol',
  'fr': 'Francês',
  'de': 'Alemão',
  'it': 'Italiano',
};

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
    this.justifyProse = false,
    this.hyphenate = false,
    this.language = 'auto',
    this.animateTurns = true,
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
  final bool justifyProse, animateTurns, hyphenate;
  final String language;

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
    double? top,
    double? bottom,
    int? ink,
    int? paper,
    bool? dark,
    bool? bookStyle,
    bool? justifyProse,
    bool? animateTurns,
    bool? hyphenate,
    String? language,
    double Function(double)? scale,
    double? width,
  }) => EpubViewportLook(
    mode: mode ?? this.mode,
    font: font ?? this.font,
    leading: leading == null ? this.leading : leading(),
    side: side ?? this.side,
    top: top ?? this.top,
    bottom: bottom ?? this.bottom,
    ink: ink ?? this.ink,
    paper: paper ?? this.paper,
    dark: dark ?? this.dark,
    bookStyle: bookStyle ?? this.bookStyle,
    justifyProse: justifyProse ?? this.justifyProse,
    hyphenate: hyphenate ?? this.hyphenate,
    language: language ?? this.language,
    animateTurns: animateTurns ?? this.animateTurns,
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
    final styles = <(LocalEpubBlock, Map<String, Object>, bool)>[];
    final known = <String, int>{};
    final blockStyles = <List<int>>[];
    final use = <String, int>{};
    final originals = <String>{};
    final before = <int>[0];
    for (final (index, chapter) in book.chapters.indexed) {
      final row = <int>[];
      var length = 0;
      for (final (i, text) in chapter.paragraphs.indexed) {
        final css = chapter.css[i];
        final label = book.viewportLabels[index] ?? chapter.title;
        final titleLike =
            i == 0 &&
            label.trim().isNotEmpty &&
            text.trim().toLowerCase() == label.trim().toLowerCase();
        final keys = css.keys.toList()..sort();
        final key =
            '${chapter.blocks[i].name}|$titleLike|'
            '${[for (final k in keys) '$k=${css[k]}'].join(';')}';
        row.add(
          known.putIfAbsent(key, () {
            styles.add((chapter.blocks[i], css, titleLike));
            return styles.length - 1;
          }),
        );
        final chain = _families(css).toList();
        if (chain.firstOrNull case final first?
            when first.startsWith('miau-')) {
          originals.add(first);
        }
        if (chain.where(book.temporaryFonts.containsKey).firstOrNull
            case final family?) {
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
      originals.where((family) => !aliases.containsKey(family)).length,
      before,
    );
  }

  /// The families asked for by the book, in its own order of preference.
  static Iterable<String> _families(Map<String, Object> css) => [
    ?css['font-family'] as String?,
    ...?css[LocalBookCss.fontFallbacksKey] as List<String>?,
  ];

  final LocalEpub book;

  String chapterLabel(int index) {
    if (index < 0 || index >= book.chapters.length) return '';
    final navigation = book.viewportLabels[index];
    if (navigation != null && navigation.trim().isNotEmpty) return navigation;
    final heading = book.chapters[index].title.trim();
    // An identical title in the book or another section does not establish
    // a chapter name. Preserve the spine position but label it as a section.
    if (heading.isNotEmpty &&
        heading.toLowerCase() != book.title.trim().toLowerCase() &&
        book.chapters
                .where(
                  (chapter) =>
                      chapter.title.trim().toLowerCase() ==
                      heading.toLowerCase(),
                )
                .length ==
            1) {
      return heading;
    }
    return 'Seção ${index + 1}';
  }

  String? languageFor(EpubViewportLook look) => look.language == 'auto'
      ? book.viewportLanguage
      : epubViewportLanguages.containsKey(look.language)
      ? safeEpubLanguage(look.language)
      : null;

  final List<(LocalEpubBlock, Map<String, Object>, bool)> _styles;
  final List<List<int>> _blockStyles;
  final Map<String, String> _aliases;
  final List<int> _before;

  /// Fonts the book asks for first but the renderer will not receive: refused
  /// by the parser or over the limits.
  final int missingFonts;
  int get fontCount => _aliases.length;

  /// Fonts the page has to confirm once loaded.
  Iterable<String> get fontAliases => _aliases.values;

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
    'at': _place(at) ?? _place((chapter: 0, paragraph: 0, offset: 0))!,
    ..._look(look),
  });

  String lookMessage(EpubViewportLook look, {int? seq}) =>
      jsonEncode({'type': 'look', 'seq': ?seq, ..._look(look)});

  /// Null when [at] does not exist in this book. [seq] comes back with every
  /// position reported after this jump.
  String? goMessage(EpubAnchor at, {int seq = 0}) => switch (_place(at)) {
    final place? => jsonEncode({'type': 'go', 'at': place, 'seq': seq}),
    null => null,
  };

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
    // The second half of a surrogate pair is not a character.
    if (utf16 > 0 &&
        text.codeUnitAt(utf16) & 0xfc00 == 0xdc00 &&
        text.codeUnitAt(utf16 - 1) & 0xfc00 == 0xd800) {
      return null;
    }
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

  Map<String, Object>? _place(EpubAnchor at) {
    final (:chapter, :paragraph, :offset) = at;
    if (chapter < 0 || chapter >= book.chapters.length) return null;
    final paragraphs = book.chapters[chapter].paragraphs;
    if (paragraph < 0 || paragraph >= paragraphs.length) return null;
    final text = paragraphs[paragraph];
    if (offset < 0 || offset >= text.runes.length) return null;
    return {
      'chapter': chapter,
      'block': paragraph,
      'offset': String.fromCharCodes(text.runes.take(offset)).length,
    };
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
      'animateTurns': look.animateTurns,
      'language': languageFor(look),
      'hyphenate': look.hyphenate,
    },
    'styles': [
      for (final (block, css, titleLike) in _styles)
        _style(look, block, css, titleLike),
    ],
  };

  Map<String, Object?> _style(
    EpubViewportLook look,
    LocalEpubBlock block,
    Map<String, Object> css,
    bool titleLike,
  ) {
    final heading = block == LocalEpubBlock.heading;
    final prose = block == LocalEpubBlock.prose;
    final bodyProse = prose && !titleLike;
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
    final families = _families(css);
    final generic = families
        .where(EpubRendererSnapshot.genericFamilies.contains)
        .firstOrNull;
    final face = families.map((name) => _aliases[name]).nonNulls.firstOrNull;
    final italic = const {'italic', 'oblique'}.contains(css['font-style']);
    final (ink, paper) = _colors(look, css);
    final below = margin('bottom', 96, look.font * .65);
    return {
      'size': size,
      'weight': (css['font-weight'] as int?) ?? (heading ? 700 : 400),
      'face': look.bookStyle ? face : null,
      'generic': look.bookStyle ? generic : null,
      'italic': italic,
      // The explicit override applies only to prose, not headings, lists,
      // verses or quotations; other book styling and font faces stay intact.
      'align': look.justifyProse && bodyProse
          ? 'justify'
          : look.justifyProse &&
                (heading || titleLike) &&
                css['text-align'] == 'justify'
          ? 'start'
          : look.bookStyle
          ? css['text-align']
          : null,
      'prose': bodyProse,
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

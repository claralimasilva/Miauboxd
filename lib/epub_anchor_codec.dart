part of 'local_epub.dart';

const _maxAnchorComponent = 99999999;

/// A fragment of a sanitized paragraph, with the same rune start used by
/// the reader's split paragraphs. Supply the original text, without layout
/// additions such as indentation, list markers or inserted line breaks.
typedef EpubAnchorBlock = ({
  int chapter,
  int paragraph,
  int startRune,
  String text,
});

/// Both components describe a position in the supplied block list.
typedef EpubBlockPosition = ({int blockIndex, int utf16Offset});

/// Local bookmarks for one parsed EPUB. V2 uses the same zero-based
/// chapter, paragraph and rune coordinates as an EpubAnchor resolved from an
/// XPointer. Offsets identify a rune within the paragraph (end is exclusive).
class EpubAnchorCodec {
  const EpubAnchorCodec(this.book);

  final LocalEpub book;

  static final _v1 = RegExp(r'^epub-v1:([0-9]{1,8})$');
  static final _v2 = RegExp(
    r'^epub-v2:(0|[1-9][0-9]{0,7}):(0|[1-9][0-9]{0,7}):(0|[1-9][0-9]{0,7})$',
  );

  /// A legacy page index is returned separately, since it carries no exact
  /// text coordinate and depends on the pagination used when saving it.
  ({EpubAnchor? anchor, int? legacyPage})? decode(String value) {
    final legacy = _v1.firstMatch(value);
    if (legacy != null && legacy.end == value.length) {
      return (anchor: null, legacyPage: int.parse(legacy[1]!));
    }
    final match = _v2.firstMatch(value);
    if (match == null || match.end != value.length) return null;
    final anchor = (
      chapter: int.parse(match[1]!),
      paragraph: int.parse(match[2]!),
      offset: int.parse(match[3]!),
    );
    return _isValid(anchor) ? (anchor: anchor, legacyPage: null) : null;
  }

  String? encode(EpubAnchor anchor) {
    if (!_isValid(anchor)) return null;
    return 'epub-v2:${anchor.chapter}:${anchor.paragraph}:${anchor.offset}';
  }

  /// Converts a UTF-16 offset in a block to a unique semantic position.
  EpubAnchor? fromBlock(
    List<EpubAnchorBlock> blocks,
    EpubBlockPosition position,
  ) {
    final (blockIndex: index, utf16Offset: offset) = position;
    if (index < 0 || index >= blocks.length) return null;
    final block = blocks[index];
    if (offset >= block.text.length || !_isRuneBoundary(block.text, offset)) {
      return null;
    }
    final anchor = (
      chapter: block.chapter,
      paragraph: block.paragraph,
      offset: block.startRune + block.text.substring(0, offset).runes.length,
    );
    return toBlock(blocks, anchor) == position ? anchor : null;
  }

  /// Resolves against the supplied blocks. Overlapping or duplicated blocks
  /// covering this rune make the destination ambiguous.
  EpubBlockPosition? toBlock(List<EpubAnchorBlock> blocks, EpubAnchor anchor) {
    final paragraph = _paragraph(anchor.chapter, anchor.paragraph);
    if (paragraph == null || !_isValidOffset(anchor.offset)) return null;
    final offset = _utf16Offset(paragraph, anchor.offset);
    if (offset == null) return null;

    EpubBlockPosition? position;
    for (final (index, block) in blocks.indexed) {
      if (block.chapter != anchor.chapter ||
          block.paragraph != anchor.paragraph ||
          block.startRune < 0 ||
          block.startRune > anchor.offset ||
          anchor.offset - block.startRune >= block.text.length) {
        continue;
      }
      final start = block.startRune == anchor.offset
          ? offset
          : _utf16Offset(paragraph, block.startRune);
      if (start == null || offset - start >= block.text.length) continue;
      if (!paragraph.startsWith(block.text, start) ||
          !_isRuneBoundary(paragraph, start + block.text.length) ||
          position != null) {
        return null;
      }
      position = (blockIndex: index, utf16Offset: offset - start);
    }
    return position;
  }

  bool _isValid(EpubAnchor anchor) {
    final paragraph = _paragraph(anchor.chapter, anchor.paragraph);
    return paragraph != null &&
        _isValidOffset(anchor.offset) &&
        _utf16Offset(paragraph, anchor.offset) != null;
  }

  String? _paragraph(int chapter, int paragraph) {
    if (chapter < 0 ||
        chapter > _maxAnchorComponent ||
        chapter >= book.chapters.length) {
      return null;
    }
    final paragraphs = book.chapters[chapter].paragraphs;
    if (paragraph < 0 ||
        paragraph > _maxAnchorComponent ||
        paragraph >= paragraphs.length) {
      return null;
    }
    return paragraphs[paragraph];
  }

  static bool _isValidOffset(int offset) =>
      offset >= 0 && offset <= _maxAnchorComponent;

  static int? _utf16Offset(String text, int runeOffset) {
    if (runeOffset < 0 || runeOffset >= text.length) return null;
    final iterator = RuneIterator(text);
    for (var rune = 0; iterator.moveNext(); rune++) {
      if (rune == runeOffset) return iterator.rawIndex;
    }
    return null;
  }

  static bool _isRuneBoundary(String text, int offset) {
    if (offset < 0 || offset > text.length) return false;
    if (offset == text.length) return true;
    final unit = text.codeUnitAt(offset);
    return unit < 0xDC00 || unit > 0xDFFF;
  }
}

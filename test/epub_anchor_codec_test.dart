import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_anchor_codec.dart';
import 'package:miauboxd/local_epub.dart';

import 'local_epub_test.dart' show epub;

void main() {
  final bytes = epub(
    firstChapter:
        '<html><body>\n  <ul><li>   A😀e\u0301</li><li>Outro</li></ul>\n'
        '<p>  Ab😀é Ab😀é<br/>  Depois</p></body></html>',
  );
  final book = LocalEpub.parse(bytes);
  final codec = EpubAnchorCodec(book);
  const blocks = <EpubAnchorBlock>[
    (chapter: 0, paragraph: 0, startRune: 0, text: 'A😀e\u0301'),
    (chapter: 0, paragraph: 2, startRune: 0, text: 'Ab😀é '),
    (chapter: 0, paragraph: 2, startRune: 5, text: 'Ab😀é'),
  ];

  test('v2 stores the same rune coordinates as XPointer', () {
    expect(book.chapters.first.paragraphs, [
      'A😀e\u0301',
      'Outro',
      'Ab😀é Ab😀é',
      'Depois',
    ]);
    const pointer = '/body[1]/DocFragment[1]/body[1]/ul[1]/li[1]/text()[1].3';
    final anchor = resolveKoSyncAnchor((bytes, book.spine, pointer));
    expect(anchor, (chapter: 0, paragraph: 0, offset: 2));
    expect(codec.encode(anchor!), 'epub-v2:0:0:2');
    final decoded = codec.decode('epub-v2:0:0:2')!;
    expect(decoded.anchor, anchor);
    expect(decoded.legacyPage, isNull);
    expect(encodeKoSyncAnchor((bytes, book.spine, decoded.anchor!)), pointer);
    expect(codec.toBlock(blocks, decoded.anchor!), (
      blockIndex: 0,
      utf16Offset: 3,
    ));
    expect(
      codec.encode((chapter: 1, paragraph: 0, offset: 0)),
      'epub-v2:1:0:0',
    );
  });

  test(
    'v1 keeps the legacy page index without giving it a text coordinate',
    () {
      for (final (value, page) in [
        ('epub-v1:0', 0),
        ('epub-v1:00000542', 542),
        ('epub-v1:99999999', 99999999),
      ]) {
        expect(codec.decode(value), (anchor: null, legacyPage: page));
      }
    },
  );

  test('round trips every rune across adjacent blocks and repeated text', () {
    const cases = [
      (block: 0, paragraph: 0, runes: [0, 1, 2, 3], utf16: [0, 1, 3, 4]),
      (block: 1, paragraph: 2, runes: [0, 1, 2, 3, 4], utf16: [0, 1, 2, 4, 5]),
      (block: 2, paragraph: 2, runes: [5, 6, 7, 8], utf16: [0, 1, 2, 4]),
    ];
    for (final row in cases) {
      for (final (index, rune) in row.runes.indexed) {
        final position = (blockIndex: row.block, utf16Offset: row.utf16[index]);
        final anchor = (chapter: 0, paragraph: row.paragraph, offset: rune);
        expect(codec.fromBlock(blocks, position), anchor);
        expect(codec.decode(codec.encode(anchor)!)?.anchor, anchor);
        expect(codec.toBlock(blocks, anchor), position);
      }
    }
  });

  test('rejects offsets in a surrogate pair or at a block end', () {
    for (final position in [
      (blockIndex: 0, utf16Offset: -1),
      (blockIndex: 0, utf16Offset: 2),
      (blockIndex: 0, utf16Offset: 5),
      (blockIndex: 1, utf16Offset: 6),
      (blockIndex: 2, utf16Offset: 3),
      (blockIndex: 2, utf16Offset: 5),
      (blockIndex: 3, utf16Offset: 0),
    ]) {
      expect(codec.fromBlock(blocks, position), isNull, reason: '$position');
    }
  });

  test('rejects ambiguous or modified block mappings and absent fragments', () {
    const anchor = (chapter: 0, paragraph: 2, offset: 5);
    const start = (blockIndex: 2, utf16Offset: 0);
    const overlap = (chapter: 0, paragraph: 2, startRune: 4, text: ' Ab');
    const indented = (chapter: 0, paragraph: 2, startRune: 5, text: '  Ab😀é');
    const listMarker = (
      chapter: 0,
      paragraph: 0,
      startRune: 0,
      text: '• A😀e\u0301',
    );
    const splitSurrogate = (
      chapter: 0,
      paragraph: 2,
      startRune: 5,
      text: 'Ab\uD83D',
    );
    for (final candidates in [
      [...blocks, blocks[2]],
      [...blocks, overlap],
      [...blocks.take(2), indented],
      [...blocks.take(2), splitSurrogate],
      blocks.take(2).toList(),
    ]) {
      expect(codec.toBlock(candidates, anchor), isNull);
      expect(codec.fromBlock(candidates, start), isNull);
    }
    expect(
      codec.fromBlock([listMarker], (blockIndex: 0, utf16Offset: 2)),
      isNull,
    );
    expect(
      codec.toBlock(blocks, (chapter: 0, paragraph: 3, offset: 0)),
      isNull,
    );
  });

  test('rejects malformed, approximate and out of range bookmarks', () {
    for (final value in [
      '',
      '42',
      '25%',
      'scroll:18px',
      'epub-v1:-1',
      'epub-v1:100000000',
      'epub-v1:1\n',
      'epub-v2:0:0',
      'epub-v2:-1:0:0',
      'epub-v2:0:0:00',
      'epub-v2:0:0:1.0',
      'epub-v2:0:0:100000000',
      'epub-v2:0:0:0\n',
      'epub-v2:9:0:0',
      'epub-v2:0:4:0',
      'epub-v2:0:0:4',
      'epub-v3:0:0:0',
    ]) {
      expect(codec.decode(value), isNull, reason: value);
    }
    for (final anchor in [
      (chapter: -1, paragraph: 0, offset: 0),
      (chapter: 0, paragraph: -1, offset: 0),
      (chapter: 0, paragraph: 0, offset: -1),
      (chapter: 0, paragraph: 0, offset: 4),
      (chapter: 0, paragraph: 0, offset: 100000000),
    ]) {
      expect(codec.encode(anchor), isNull, reason: '$anchor');
    }
  });
}

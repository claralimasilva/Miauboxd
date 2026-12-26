import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_comic_import.dart';

// Single-color, locally generated images.
final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAADAAIDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAb/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAABAf/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCaAEVJ/9k=',
);
final _webp = base64Decode(
  'UklGRjgAAABXRUJQVlA4ICwAAABwAQCdASoCAAMAAUAmJaACdAFAAAD+7/3Dh25sjDX/37S//v2l//ftL/UIAA==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'imports one explicit chapter and sorts actual JPEG, PNG and WebP pages',
    () async {
      final bytes = _zip([
        _Member('pages/10.webp', _webp),
        _Member('pages/', const [], mode: 0x41ed),
        _Member('pages/2.jpg', _jpeg, deflate: true, descriptor: true),
        _Member('pages/001.PNG', _png(), deflate: true),
        _Member('pages/10000000000000000000000000.png', _png()),
      ]);
      final chapter = await _import(bytes);
      expect(chapter.workId, 'work-1');
      expect(chapter.chapterId, 'chapter-7');
      expect(chapter.pages.map((page) => page.name), [
        'pages/001.PNG',
        'pages/2.jpg',
        'pages/10.webp',
        'pages/10000000000000000000000000.png',
      ]);
      expect(chapter.pages.map((page) => page.format), [
        LocalComicImageFormat.png,
        LocalComicImageFormat.jpeg,
        LocalComicImageFormat.webp,
        LocalComicImageFormat.png,
      ]);
      expect(
        chapter.pages.map((page) => (page.width, page.height)),
        everyElement((2, 3)),
      );
      expect(chapter.pages[1].bytes, _jpeg);
      expect(() => chapter.pages[1].bytes[0] = 0, throwsUnsupportedError);
    },
  );

  test(
    'rejects unknown chapter, invalid filename and stream size mismatch',
    () async {
      final bytes = _zip([_Member('1.png', _png())]);
      await expectLater(_import(bytes, chapterId: ' '), throwsFormatException);
      await expectLater(
        _import(bytes, fileName: 'book.exe'),
        throwsFormatException,
      );
      await expectLater(
        _import(bytes, fileSize: 48 * 1024 * 1024 + 1),
        throwsFormatException,
      );
      await expectLater(
        _import(bytes, fileSize: bytes.length - 1),
        throwsFormatException,
      );
      await expectLater(
        _import(bytes, fileSize: bytes.length + 1),
        throwsFormatException,
      );
    },
  );

  test(
    'rejects unsafe relative paths and duplicate or conflicting names',
    () async {
      final page = _png();
      for (final name in [
        '../1.png',
        'pages/./1.png',
        'pages//1.png',
        '/1.png',
        'C:/1.png',
        r'pages\1.png',
        'pages./1.png',
        'pages/CON.png',
        '1\u0000.png',
      ]) {
        await expectLater(
          _import(_zip([_Member(name, page)])),
          throwsFormatException,
          reason: name,
        );
      }
      for (final names in [
        ['1.png', '1.png'],
        ['1.png', '1.PNG'],
        ['1.png', '1.png/2.png'],
        ['1.png', '1.png/'],
      ]) {
        await expectLater(
          _import(
            _zip([
              _Member(names[0], page),
              _Member(names[1], names[1].endsWith('/') ? const [] : page),
            ]),
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('rejects unsupported entries, symlinks and encryption', () async {
    final page = _png();
    for (final member in [
      _Member('metadata.xml', [1]),
      _Member('run.js', [1]),
      _Member('nested.cbz', _zip([_Member('1.png', page)])),
      _Member('2.png', _zip([_Member('1.png', page)])),
      _Member('2.png', page, mode: 0xa1ff),
      _Member('2.png', page, mode: 0x61a4),
      _Member('2.png', page, flags: 1),
      _Member('2.png', page, flags: 0x40),
      _Member('2.png', page, localName: '3.png'),
    ]) {
      await expectLater(
        _import(_zip([_Member('1.png', page), member])),
        throwsFormatException,
        reason: member.name,
      );
    }
  });

  test('rejects malformed ZIP layout, headers, descriptors and CRC', () async {
    final page = _png();
    final valid = _zip([_Member('1.png', page)]);
    final wrongCrc = Uint8List.fromList(valid)..[35] ^= 1;
    final wrongDisk = Uint8List.fromList(valid)..[valid.length - 18] = 1;
    final compressed = ZLibCodec(raw: true).encode(page);
    final invalid = [
      valid.sublist(0, valid.length - 1),
      [...valid, 0],
      [0, ...valid],
      wrongCrc,
      wrongDisk,
      _zip([_Member('1.png', page, centralOffset: 1)]),
      _zip([_Member('1.png', page), _Member('2.png', page, centralOffset: 0)]),
      _zip([
        _Member(
          '1.png',
          page,
          deflate: true,
          descriptor: true,
          descriptorCrc: 0,
        ),
      ]),
      _zip([
        _Member(
          '1.png',
          page,
          deflate: true,
          compressedBytes: [...compressed, 0],
        ),
      ]),
      _zip([
        _Member(
          '1.png',
          page,
          deflate: true,
          compressedBytes: compressed.sublist(0, compressed.length - 1),
        ),
      ]),
    ];
    for (final bytes in invalid) {
      await expectLater(_import(bytes), throwsFormatException);
    }
  });

  test(
    'bounds expansion even when a DEFLATE entry lies about its size',
    () async {
      final page = _png();
      final overLimit = _Member(
        '1.png',
        page,
        deflate: true,
        expandedSize: 12 * 1024 * 1024 + 1,
      );
      final falseSize = _Member(
        '1.png',
        page,
        deflate: true,
        compressedBytes: ZLibCodec(raw: true).encode(Uint8List(1024 * 1024)),
      );
      final total = List.generate(
        6,
        (i) => _Member(
          '$i.png',
          page,
          deflate: true,
          expandedSize: 12 * 1024 * 1024,
        ),
      );
      for (final members in [
        [overLimit],
        [falseSize],
        total,
      ]) {
        await expectLater(_import(_zip(members)), throwsFormatException);
      }
    },
  );

  test(
    'limits page count, side length and pixel count before image decode',
    () async {
      final page = _png();
      final cases = [
        List.generate(257, (i) => _Member('$i.png', page)),
        List.generate(512, (i) => _Member('dir$i/', const []))
          ..add(_Member('1.png', page)),
        [_Member('1.png', _png(width: 8193))],
        [_Member('1.png', _png(width: 8192, height: 8192))],
      ];
      for (final members in cases) {
        await expectLater(_import(_zip(members)), throwsFormatException);
      }
    },
  );

  test('rejects aggregate pixel budget before decoding any page', () async {
    // 22 individually allowed 12MP headers exceed 256MP in aggregate.
    // The tiny placeholder IDATs are intentionally not valid for these
    // dimensions: the distinct aggregate error proves preflight ran first.
    final members = List.generate(
      22,
      (i) => _Member('$i.png', _png(width: 4000, height: 3000)),
    );
    expect(_zip(members).length, lessThan(4096));
    await expectLater(
      _import(_zip(members)),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'O capítulo ultrapassa o limite de pixels.',
        ),
      ),
    );
  });

  test('PNG critical chunk order and empty IDAT are checked', () async {
    final page = _png();
    final header = page.sublist(0, 33);
    final rest = page.sublist(33);
    final emptyData = _pngChunk('IDAT', []);
    final metadata = _pngChunk('tEXt', [107, 0, 118]);
    final palette = _pngChunk('PLTE', [0, 0, 0]);
    final contiguous = [...header, ...emptyData, ...rest];
    expect(
      (await _import(_zip([_Member('1.png', contiguous)]))).pages,
      hasLength(1),
    );
    final validPalette = [...header, ...palette, ...rest];
    expect(
      (await _import(_zip([_Member('1.png', validPalette)]))).pages,
      hasLength(1),
    );
    for (final invalid in [
      [...header, ...emptyData, ...metadata, ...rest],
      [...header, ..._pngChunk('ABCD', []), ...rest],
      [...header, ...palette, ...palette, ...rest],
      [...header, ...page.sublist(8, 33), ...rest],
      [...header, for (var i = 0; i < 8192; i++) ...emptyData, ...rest],
    ]) {
      await expectLater(
        _import(_zip([_Member('1.png', invalid)])),
        throwsFormatException,
      );
    }
  });

  test('WebP reconstruction chunks cannot follow the image', () async {
    final extended = _webpChunk('VP8X', [0x30, 0, 0, 0, 1, 0, 0, 2, 0, 0]);
    final frame = _webp.sublist(12);
    for (final chunks in [
      [
        ...extended,
        ...frame,
        ..._webpChunk('ICCP', [0, 0]),
      ],
      [
        ...extended,
        ...frame,
        ..._webpChunk('ALPH', [0]),
      ],
      _webpChunk('VP8L', [0x2f, 1, 0x80, 0, 0x20]),
    ]) {
      await expectLater(
        _import(_zip([_Member('1.webp', _webpContainer(chunks))])),
        throwsFormatException,
      );
    }
  });

  test(
    'checks actual image type, pixel data and static image containers',
    () async {
      final brokenWebp = Uint8List.fromList(_webp)
        ..fillRange(20, _webp.length, 0);
      final fakeJpeg = [0xff, 0xd8, 0xff, 0xda, 0, 2, 0, 0xff, 0xd9];
      final cases = [
        _Member('1.jpg', _png()),
        _Member('1.jpg', fakeJpeg),
        _Member('1.png', _png(pixels: [1, 2])),
        _Member('1.png', _png(animated: true)),
        _Member('1.png', [..._png(), 0]),
        _Member('1.webp', brokenWebp),
        _Member('1.webp', _animatedWebp()),
        _Member('1.jpg', [..._jpeg, ..._jpeg]),
      ];
      for (final member in cases) {
        await expectLater(
          _import(_zip([member])),
          throwsFormatException,
          reason: member.name,
        );
      }
    },
  );
}

Future<LocalComicChapter> _import(
  List<int> bytes, {
  String fileName = 'chapter.CBZ',
  String chapterId = 'chapter-7',
  int? fileSize,
}) => importLocalComicChapter(
  workId: 'work-1',
  chapterId: chapterId,
  fileName: fileName,
  readStream: Stream.fromIterable([bytes.sublist(0, 10), bytes.sublist(10)]),
  fileSize: fileSize ?? bytes.length,
);

class _Member {
  _Member(
    this.name,
    this.bytes, {
    this.mode = 0,
    this.flags = 0,
    this.deflate = false,
    this.descriptor = false,
    this.localName,
    this.centralOffset,
    this.descriptorCrc,
    this.compressedBytes,
    this.expandedSize,
  });

  final String name;
  final List<int> bytes;
  final int mode;
  final int flags;
  final bool deflate;
  final bool descriptor;
  final String? localName;
  final int? centralOffset;
  final int? descriptorCrc;
  final List<int>? compressedBytes;
  final int? expandedSize;
}

List<int> _le16(int value) => [value & 255, (value >> 8) & 255];
List<int> _le32(int value) => [..._le16(value), ..._le16(value >> 16)];
List<int> _be32(int value) => _le32(value).reversed.toList();

// Minimal ZIP writer for synthetic fixtures, including deliberate disagreement
// between headers. Each fixture contains only in-memory test data.
Uint8List _zip(List<_Member> members) {
  final local = BytesBuilder();
  final central = BytesBuilder();
  for (final member in members) {
    final offset = local.length;
    final name = utf8.encode(member.name);
    final localName = utf8.encode(member.localName ?? member.name);
    final flags = 0x800 | member.flags | (member.descriptor ? 8 : 0);
    final method = member.deflate ? 8 : 0;
    final body =
        member.compressedBytes ??
        (member.deflate
            ? ZLibCodec(raw: true).encode(member.bytes)
            : member.bytes);
    final crc = getCrc32(member.bytes);
    final size = member.expandedSize ?? member.bytes.length;

    local.add([
      ..._le32(0x04034b50),
      ..._le16(20),
      ..._le16(flags),
      ..._le16(method),
      ..._le32(0),
      ..._le32(member.descriptor ? 0 : crc),
      ..._le32(member.descriptor ? 0 : body.length),
      ..._le32(member.descriptor ? 0 : size),
      ..._le16(localName.length),
      ..._le16(0),
      ...localName,
      ...body,
      if (member.descriptor) ...[
        ..._le32(0x08074b50),
        ..._le32(member.descriptorCrc ?? crc),
        ..._le32(body.length),
        ..._le32(size),
      ],
    ]);
    central.add([
      ..._le32(0x02014b50),
      ..._le16(0x314),
      ..._le16(20),
      ..._le16(flags),
      ..._le16(method),
      ..._le32(0),
      ..._le32(crc),
      ..._le32(body.length),
      ..._le32(size),
      ..._le16(name.length),
      ..._le16(0),
      ..._le16(0),
      ..._le16(0),
      ..._le16(0),
      ..._le32(member.mode << 16),
      ..._le32(member.centralOffset ?? offset),
      ...name,
    ]);
  }
  final centralOffset = local.length;
  final centralLength = central.length;
  local.add(central.takeBytes());
  local.add([
    ..._le32(0x06054b50),
    ..._le32(0),
    ..._le16(members.length),
    ..._le16(members.length),
    ..._le32(centralLength),
    ..._le32(centralOffset),
    ..._le16(0),
  ]);
  return local.takeBytes();
}

List<int> _pngChunk(String kind, List<int> payload) {
  final contents = [...ascii.encode(kind), ...payload];
  return [..._be32(payload.length), ...contents, ..._be32(getCrc32(contents))];
}

List<int> _webpChunk(String kind, List<int> payload) => [
  ...ascii.encode(kind),
  ..._le32(payload.length),
  ...payload,
  if (payload.length.isOdd) 0,
];

List<int> _webpContainer(List<int> chunks) => [
  ...ascii.encode('RIFF'),
  ..._le32(4 + chunks.length),
  ...ascii.encode('WEBP'),
  ...chunks,
];

List<int> _png({
  int width = 2,
  int height = 3,
  List<int>? pixels,
  bool animated = false,
}) {
  return [
    137,
    80,
    78,
    71,
    13,
    10,
    26,
    10,
    ..._pngChunk('IHDR', [..._be32(width), ..._be32(height), 8, 2, 0, 0, 0]),
    if (animated) ..._pngChunk('acTL', [..._be32(1), ..._be32(0)]),
    ..._pngChunk('IDAT', zlib.encode(pixels ?? List.filled(21, 0))),
    ..._pngChunk('IEND', []),
  ];
}

List<int> _animatedWebp() => [
  ...ascii.encode('RIFF'),
  ..._le32(_webp.length - 8 + 18),
  ...ascii.encode('WEBPVP8X'),
  ..._le32(10),
  2,
  0,
  0,
  0,
  1,
  0,
  0,
  2,
  0,
  0,
  ..._webp.sublist(12),
];

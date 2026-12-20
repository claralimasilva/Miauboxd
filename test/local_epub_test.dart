import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';

const container = '''
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OPS/package.opf"
    media-type="application/oebps-package+xml"/></rootfiles>
</container>
''';

String package([
  String firstHref = 'text/caf%C3%A9.xhtml',
  bool hasNav = false,
]) =>
    '''
<package xmlns="http://www.idpf.org/2007/opf"
    xmlns:dc="http://purl.org/dc/elements/1.1/">
  <metadata><dc:title>Café &amp; céu</dc:title></metadata>
  <manifest>
    ${hasNav ? '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>' : ''}
    <item id="first" href="$firstHref" media-type="application/xhtml+xml"/>
    <item id="second" href="text/second.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="first"/><itemref idref="second"/></spine>
</package>
''';

Uint8List epub({
  bool drm = false,
  String? nav,
  String firstHref = 'text/caf%C3%A9.xhtml',
  String extra = '',
  String? stylesheet,
  String firstChapter = '''
  <html xmlns="http://www.w3.org/1999/xhtml"><body>
    <h1>Capítulo 1</h1><p>Olá&nbsp;mundo é <b>bonito</b>.</p>
    <script>texto perigoso</script><p><a href="https://example.org">fim</a></p>
  </body></html>
  ''',
}) {
  final a = Archive()
    ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
    ..addFile(ArchiveFile.string('META-INF/container.xml', container))
    ..addFile(
      ArchiveFile.string('OPS/package.opf', package(firstHref, nav != null)),
    )
    ..addFile(
      ArchiveFile.string(
        'OPS/text/second.xhtml',
        '<html><head><title>Depois</title></head><body><p>Segunda parte</p></body></html>',
      ),
    )
    ..addFile(ArchiveFile.string('OPS/text/café.xhtml', firstChapter));
  if (stylesheet != null) {
    a.addFile(ArchiveFile.string('OPS/styles/page.css', stylesheet));
  }
  if (nav != null) a.addFile(ArchiveFile.string('OPS/nav.xhtml', nav));
  if (drm) a.addFile(ArchiveFile.string('META-INF/encryption.xml', '<x/>'));
  if (extra.isNotEmpty) a.addFile(ArchiveFile.string(extra, 'extra'));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

void main() {
  test('reads only local bundled CSS and safe inline values', () {
    final book = LocalEpub.parse(
      epub(
        stylesheet: 'body { font-family: serif; } .colored { color: #204; }',
        firstChapter: '''
        <html><head>
          <link rel="stylesheet" href="../styles/page.css"/>
          <link rel="stylesheet" href="https://example.invalid/book.css"/>
          <link rel="stylesheet" href="../../../outside.css"/>
        </head><body>
          <p class="colored" style="text-align: center; margin-left: 999px; background-image: url(bad)">Texto</p>
        </body></html>
      ''',
      ),
    );
    expect(book.chapters.first.css.single, {
      'font-family': 'serif',
      'color': 0xFF220044,
      'text-align': 'center',
      'margin-left': 24.0,
    });
  });

  test('extracts only a declared local raster image as the cover', () {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/sWQAAAAASUVORK5CYII=',
    );
    Uint8List withCover(String property, String href) {
      final manifest = package().replaceFirst(
        '  </manifest>',
        '<item id="cover" href="$href" media-type="image/png" $property/>'
            '</manifest>',
      );
      final archive = Archive()
        ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
        ..addFile(ArchiveFile.string('META-INF/container.xml', container))
        ..addFile(ArchiveFile.string('OPS/package.opf', manifest))
        ..addFile(ArchiveFile('OPS/cover.png', png.length, png));
      return Uint8List.fromList(ZipEncoder().encode(archive));
    }

    const cover = 'properties="cover-image"';
    expect(
      LocalEpub.readEmbeddedCover(withCover(cover, 'cover.png')),
      orderedEquals(png),
    );
    expect(LocalEpub.readEmbeddedCover(withCover('', 'cover.png')), isNull);
    expect(
      LocalEpub.readEmbeddedCover(
        withCover(cover, 'https://example.invalid/cover.png'),
      ),
      isNull,
    );
  });

  test('counts only declared numeric EPUB page-list destinations', () {
    String nav(String links) =>
        '''
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body><nav epub:type="page-list"><ol>$links</ol></nav></body></html>
''';
    const first = '<li><a href="text/caf%C3%A9.xhtml#one">1</a></li>';
    const second = '<li><a href="text/second.xhtml#two">2</a></li>';
    expect(LocalEpub.parse(epub(nav: nav(first + second))).numberedPages, 2);
    expect(LocalEpub.parse(epub()).numberedPages, isNull);
    expect(LocalEpub.parse(epub(nav: nav(second))).numberedPages, isNull);
    expect(
      LocalEpub.parse(
        epub(
          nav: nav(
            first +
                second.replaceFirst(
                  'text/second.xhtml#two',
                  'https://example.invalid/book#two',
                ),
          ),
        ),
      ).numberedPages,
      isNull,
    );
    expect(
      LocalEpub.parse(
        epub(
          nav: nav(
            first +
                second.replaceFirst(
                  'text/second.xhtml#two',
                  'text/caf%C3%A9.xhtml#one',
                ),
          ),
        ),
      ).numberedPages,
      isNull,
    );
  });

  test('keeps only semantic formatting for readable blocks', () {
    final book = LocalEpub.parse(
      epub(
        firstChapter: '''
      <html><body>
        <h1>Começo</h1>
        <blockquote><p>Uma citação</p></blockquote>
        <ul><li>Um item</li></ul>
        <pre>Trecho pré-formatado</pre>
        <p>Prosa</p>
        <style>@import url(https://example.invalid/)</style>
      </body></html>
    ''',
      ),
    );
    expect(book.chapters.first.blocks, [
      LocalEpubBlock.heading,
      LocalEpubBlock.quotation,
      LocalEpubBlock.listItem,
      LocalEpubBlock.verse,
      LocalEpubBlock.prose,
    ]);
    expect(book.chapters.first.paragraphs.last, 'Prosa');
  });

  test('spine order, UTF-8, readable XHTML and no active content', () {
    final book = LocalEpub.parse(epub());
    expect(book.title, 'Café & céu');
    expect(book.chapters.map((chapter) => chapter.title), [
      'Capítulo 1',
      'Depois',
    ]);
    expect(book.chapters.first.paragraphs, [
      'Capítulo 1',
      'Olá mundo é bonito.',
      'fim',
    ]);
    expect(book.chapters.last.paragraphs, ['Segunda parte']);
    expect(
      () => book.chapters.first.paragraphs.clear(),
      throwsUnsupportedError,
    );
  });

  test(
    'rejects DRM, escaping paths, remote spine and external entity declarations',
    () {
      expect(() => LocalEpub.parse(epub(drm: true)), throwsFormatException);
      expect(
        () => LocalEpub.parse(epub(extra: '../fora')),
        throwsFormatException,
      );
      expect(
        () => LocalEpub.parse(epub(firstHref: '../../fora')),
        throwsFormatException,
      );
      expect(
        () =>
            LocalEpub.parse(epub(firstHref: 'https://example.org/book.xhtml')),
        throwsFormatException,
      );
      expect(
        () => LocalEpub.parse(
          epub(firstChapter: '<!ENTITY ee SYSTEM "file:///test">'),
        ),
        throwsFormatException,
      );
    },
  );

  test('rejects malformed files, oversized chapters and altered checksum', () {
    expect(() => LocalEpub.parse(Uint8List(22)), throwsFormatException);
    expect(
      () => LocalEpub.parse(
        epub(firstChapter: '<html><body>${'x' * 2100000}</body></html>'),
      ),
      throwsFormatException,
    );
    final bytes = epub();
    for (var i = 0; i < bytes.length - 46; i++) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4b &&
          bytes[i + 2] == 0x01 &&
          bytes[i + 3] == 0x02) {
        bytes[i + 16] ^= 1;
        break;
      }
    }
    expect(() => LocalEpub.parse(bytes), throwsFormatException);
  });
}

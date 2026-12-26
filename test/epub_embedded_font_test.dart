// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_embedded_font.dart';
import 'package:miauboxd/epub_renderer_host_android.dart';
import 'package:miauboxd/epub_renderer_snapshot.dart';
import 'package:miauboxd/local_book_css.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show container;

// Synthetic TrueType from fontTools FontBuilder: blank space and one
// triangular glyph. No font from a copyrighted book or system assets.
final _font = base64Decode(
  'AAEAAAAKAIAAAwAgT1MvMkT8RDUAAAEoAAAAYGNtYXAAdABcAAABkAAAADxnbHlm//v9bwAAAdQAAAAYaGVhZDAJF2IAAACsAAAANmhoZWEFFgH2AAAA5AAAACRobXR4AlgAAAAAAYgAAAAIbG9jYQAAAAwAAAHMAAAACG1heHAABQAFAAABCAAAACBuYW1lapTzogAAAewAAAFWcG9zdAAIACQAAANEAAAAKAABAAAAAQAA1o38aV8PPPUAAQPoAAAAAOdOad4AAAAA505p3gAyAAACJgLGAAAAAwACAAAAAAAAAAEAAAMg/zgAAAJYAAAAZAH0AAEAAAAAAAAAAAAAAAAAAAABAAEAAAADAAMAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwJYAZAABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAAACAAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACWAAAAAAAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAKAAAAAYABAABAAIAIABB//8AAAAgAEH////h/8EAAQAAAAAAAAAAAAAAAAAMAAEAMgAAAiYCxgACAAAzIQMyAfT6AsYAAAAACgB+AAEAAAAAAAEADAAAAAEAAAAAAAIABwAMAAEAAAAAAAMADgATAAEAAAAAAAQAFAAhAAEAAAAAAAYAEwA1AAMAAQQJAAEAGABIAAMAAQQJAAIADgBgAAMAAQQJAAMAHABuAAMAAQQJAAQAKACKAAMAAQQJAAYAJgCyTWlhdSBGaXh0dXJlUmVndWxhck1pYXUgZml4dHVyZSAxTWlhdSBGaXh0dXJlIFJlZ3VsYXJNaWF1Rml4dHVyZS1SZWd1bGFyAE0AaQBhAHUAIABGAGkAeAB0AHUAcgBlAFIAZQBnAHUAbABhAHIATQBpAGEAdQAgAGYAaQB4AHQAdQByAGUAIAAxAE0AaQBhAHUAIABGAGkAeAB0AHUAcgBlACAAUgBlAGcAdQBsAGEAcgBNAGkAYQB1AEYAaQB4AHQAdQByAGUALQBSAGUAZwB1AGwAYQByAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAADAAAAAwAk',
);

// A second synthetic glyph design, marked as an embeddable bold face.
final _titleFont = base64Decode(
  'AAEAAAAKAIAAAwAgT1MvMkYoRIcAAAEoAAAAYGNtYXAAdABcAAABkAAAADxnbHlmJicy1gAAAdQAAAAYaGVhZC/aSYQAAACsAAAANmhoZWEFSAIoAAAA5AAAACRobXR4AooAAAAAAYgAAAAIbG9jYQAAAAwAAAHMAAAACG1heHAABQAGAAABCAAAACBuYW1lunqYQQAAAewAAAFBcG9zdAAIACQAAAMwAAAAKAABAAAAAQAA56njOF8PPPUAAwPoAAAAAOdOgw0AAAAA506DDQAAAAACJgKKAAEAAwACAAAAAAAAAAEAAAMg/zgAAAKKAAAAZAImAAEAAAAAAAAAAAAAAAAAAAABAAEAAAADAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwKKArwABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAPz8/PwAgACAAQQMg/zgAAAMgAMgAAAAAAAAAAAAAAAAAAAAgAAACigAAAAAAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAKAAAAAYABAABAAIAIABB//8AAAAgAEH////h/8EAAQAAAAAAAAAAAAAAAAAMAAEAAAAAAiYCigADAAAxESERAiYCiv12AAAACgB+AAEAAAAAAAEACgAAAAEAAAAAAAIABAAKAAEAAAAAAAMAFgAOAAEAAAAAAAQADwAkAAEAAAAAAAYADgAzAAMAAQQJAAEAFABBAAMAAQQJAAIACABVAAMAAQQJAAMALABdAAMAAQQJAAQAHgCJAAMAAQQJAAYAHACnTWlhdSBPdXRyYUJvbGRNaWF1IGhlYWRpbmcgZml4dHVyZSAyTWlhdSBPdXRyYSBCb2xkTWlhdU91dHJhLUJvbGQATQBpAGEAdQAgAE8AdQB0AHIAYQBCAG8AbABkAE0AaQBhAHUAIABoAGUAYQBkAGkAbgBnACAAZgBpAHgAdAB1AHIAZQAgADIATQBpAGEAdQAgAE8AdQB0AHIAYQAgAEIAbwBsAGQATQBpAGEAdQBPAHUAdAByAGEALQBCAG8AbABkAAAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAwAAAAMAJA==',
);

Uint8List _book({
  Uint8List? font,
  Uint8List? titleFont,
  String? src,
  bool declared = true,
  bool encrypted = false,
  bool legacyStyles = false,
  bool withTitles = false,
  bool paragraphTitle = false,
  bool nestedTitle = false,
  String? stylesheetMedia,
}) {
  final archive = Archive()
    ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
    ..addFile(ArchiveFile.string('META-INF/container.xml', container))
    ..addFile(
      ArchiveFile.string('OPS/package.opf', '''
      <package><manifest>
        <item id="ch" href="ch.xhtml" media-type="application/xhtml+xml"/>
        <item id="css" href="styles/ch.css" media-type="text/css"/>
        ${declared ? '<item id="font" href="Fonts/Title.ttf" media-type="${legacyStyles ? 'application/font-sfnt' : 'font/ttf'}"/>' : ''}
        ${withTitles ? '<item id="title-font" href="Fonts/Heading.ttf" media-type="font/ttf"/>' : ''}
      </manifest><spine><itemref idref="ch"/></spine></package>
    '''),
    )
    ..addFile(
      ArchiveFile.string('OPS/ch.xhtml', '''
      <html><head><link rel="stylesheet" href="styles/ch.css"
        ${stylesheetMedia == null ? '' : 'media="$stylesheetMedia"'} /></head>
      <body class="leitura">
        ${withTitles ? (paragraphTitle ? '<p class="letraTitulo">AAAA AAA</p>' : '<h2><span class="letraTitulo">AAAA AAA</span></h2>') : ''}
        <p>AAAA</p>
        ${nestedTitle ? '<p class="capitulo"><span>AA AAAA</span></p>' : ''}
        ${withTitles ? '<div role="heading" class="letraTitulo">AAA AAA</div>' : ''}
      </body></html>
    '''),
    )
    ..addFile(
      ArchiveFile.string('OPS/styles/ch.css', '''
      @font-face {font-family: "Miau Fixture"; src: ${src ?? "url('../Fonts/Title.ttf') format('truetype')"};}
      ${legacyStyles ? 'body.leitura p' : 'p'} { font-family: 'Miau Fixture', serif; margin: 0 24px; }
      ${withTitles ? "@font-face { font-family: 'Miau Outra'; font-weight: 700; src: url('../Fonts/Heading.ttf'); } body.leitura .letraTitulo { font-family: 'Miau Outra', serif; font-weight: 700; }" : ''}
      ${nestedTitle ? """
      @font-face { font-family: ReaderTitle; font-weight: 700;
        src: url('../Fonts/Missing.ttf'), url('../Fonts/Heading.ttf') format('truetype'); }
      p.capitulo > span { font-family: ReaderTitle, monospace; font-weight: bold; }
      """ : ''}
    '''),
    )
    ..addFile(ArchiveFile.bytes('OPS/Fonts/Title.ttf', font ?? _font));
  if (withTitles) {
    archive.addFile(
      ArchiveFile.bytes('OPS/Fonts/Heading.ttf', titleFont ?? _titleFont),
    );
  }
  if (encrypted) {
    archive.addFile(ArchiveFile.string('META-INF/encryption.xml', '<x/>'));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

(LocalEpub, LocalEpub, String) _previewBooks() {
  Uint8List permit(Uint8List source, int permission) {
    final bytes = Uint8List.fromList(source);
    final data = ByteData.sublistView(bytes);
    for (var i = 0; i < data.getUint16(4); i++) {
      final entry = 12 + i * 16;
      if (data.getUint32(entry) == 0x4f532f32) {
        data.setUint16(data.getUint32(entry + 8) + 8, permission);
        return bytes;
      }
    }
    throw StateError('Missing synthetic OS/2');
  }

  // Include two chapters so initialLocation epub-v1:1 verifies section
  // retention when enabling and disabling preview inside menu A.
  final bodyBytes = permit(_font, 0);
  final titleBytes = permit(_titleFont, 4);
  final shortProse = List.filled(20, 'AAAA').join(' ');
  final longProse = List.filled(150, 'AAAA').join(' ');
  final archive = Archive()
    ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
    ..addFile(ArchiveFile.string('META-INF/container.xml', container))
    ..addFile(
      ArchiveFile.string('OPS/package.opf', '''
<package><manifest>
  <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  <item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
  <item id="css" href="styles/ch.css" media-type="text/css"/>
  <item id="body-font" href="Fonts/Body.ttf" media-type="font/ttf"/>
  <item id="title-font" href="Fonts/Heading.ttf" media-type="font/ttf"/>
</manifest><spine><itemref idref="ch1"/><itemref idref="ch2"/></spine></package>
'''),
    )
    ..addFile(
      ArchiveFile.string('OPS/styles/ch.css', '''
@font-face { font-family: "BodyFace"; src: url("../Fonts/Body.ttf"); }
@font-face { font-family: "TitleFace"; font-weight: 700;
  src: url("../Fonts/Missing.ttf"), url("../Fonts/Heading.ttf"); }
p { font-family: "BodyFace", serif; text-align: justify; text-indent: 20px; }
p.titcap { text-align: center; text-indent: 0; font-size: 2.25em;
  margin-top: 17%; margin-bottom: 2em; line-height: 1; }
p.titcap > span { font-family: "TitleFace", monospace; font-weight: 700; }
'''),
    )
    ..addFile(
      ArchiveFile.string(
        'OPS/ch1.xhtml',
        '<html><head><link rel="stylesheet" href="styles/ch.css"/></head>'
            '<body><p>$shortProse</p></body></html>',
      ),
    )
    ..addFile(
      ArchiveFile.string(
        'OPS/ch2.xhtml',
        '<html><head><link rel="stylesheet" href="styles/ch.css"/></head>'
            '<body><p class="titcap"><span>AAAA AAA</span></p><p>$longProse</p></body></html>',
      ),
    )
    ..addFile(ArchiveFile.bytes('OPS/Fonts/Body.ttf', bodyBytes))
    ..addFile(ArchiveFile.bytes('OPS/Fonts/Heading.ttf', titleBytes));
  final epubBytes = Uint8List.fromList(ZipEncoder().encode(archive));
  final normalBook = LocalEpub.parse(epubBytes);
  final previewBook = LocalEpub.parseAttachmentForAndroidPreview((
    'book.epub',
    epubBytes,
  ));
  // FS0 body bytes are shared, never duplicated, and FS4 title face stays
  // out of native embeddedFonts.
  final bodyAlias = 'miau-file-${sha256.convert(bodyBytes)}';
  return (normalBook, previewBook, bodyAlias);
}

// A synthetic nonlinear scale: larger headings grow by a smaller factor,
// just as Android accessibility scaling can do. The legacy scalar is not used.
class _NonlinearReaderScaler extends TextScaler {
  const _NonlinearReaderScaler();

  @override
  double scale(double fontSize) =>
      fontSize <= 24 ? fontSize * 2 : 48 + (fontSize - 24) * 1.25;

  @override
  double get textScaleFactor => 2;
}

void main() {
  test('shared chapter styles preserve inheritance and allowed fallback', () {
    final archive = Archive()
      ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
      ..addFile(ArchiveFile.string('META-INF/container.xml', container));
    final manifest = StringBuffer();
    final css = StringBuffer();
    final fonts = <Uint8List>[];
    for (var i = 0; i < 7; i++) {
      // Padded synthetic SFNTs exercise byte budgeting, not engine rendering.
      final bytes = Uint8List(i == 1 ? _font.length + 1 : 900000)
        ..setRange(0, _font.length, _font);
      bytes[bytes.length - 1] = i;
      if (i == 1) {
        final data = ByteData.sublistView(bytes);
        for (var table = 0; table < data.getUint16(4); table++) {
          final entry = 12 + table * 16;
          if (data.getUint32(entry) == 0x4f532f32) {
            // Restricted primary must never be registered.
            data.setUint16(data.getUint32(entry + 8) + 8, 2);
          }
        }
      }
      fonts.add(bytes);
      archive.addFile(ArchiveFile.bytes('OPS/Fonts/Face$i.ttf', bytes));
      manifest.write(
        '<item id="f$i" href="Fonts/Face$i.ttf" media-type="font/ttf"/>',
      );
      css.write(
        '@font-face { font-family: Face$i; src: url("Fonts/Face$i.ttf"); }',
      );
    }
    css
      ..write(
        'p.main { font-family: Face1, Face5, serif; } '
        'h2 { font-family: Face6; }',
      )
      ..write('html { font-family: Face0; }')
      ..write('p.hidden { font-family: Face2; }')
      ..write('p.extra { font-family: Face4; }');
    archive
      ..addFile(
        ArchiveFile.string('OPS/package.opf', '''
<package><manifest>
<item id="front" href="front.xhtml" media-type="application/xhtml+xml"/>
<item id="ch" href="ch.xhtml" media-type="application/xhtml+xml"/>
<item id="css" href="style.css" media-type="text/css"/>
$manifest
</manifest><spine><itemref idref="front"/><itemref idref="ch"/></spine></package>
'''),
      )
      ..addFile(ArchiveFile.string('OPS/style.css', css.toString()))
      ..addFile(
        ArchiveFile.string(
          'OPS/front.xhtml',
          '<html><head><link rel="stylesheet" href="style.css"/></head>'
              '<body><div hidden="hidden"><p class="hidden">AAAA</p></div>'
              '<p>AAAA</p></body></html>',
        ),
      )
      ..addFile(
        ArchiveFile.string(
          'OPS/ch.xhtml',
          '<html><head><link rel="stylesheet" href="style.css"/></head>'
              '<body><p class="main">AAAA</p><h2>AAAA</h2>'
              '<p class="extra">AAAA</p></body></html>',
        ),
      );
    final book = LocalEpub.parse(
      Uint8List.fromList(ZipEncoder().encode(archive)),
    );
    String alias(int i) => 'miau-file-${sha256.convert(fonts[i])}';
    expect(book.chapters.length, 2);
    expect(book.chapters.first.css.single['font-family'], alias(0));
    final chapter = book.chapters.last;
    expect(chapter.css[0]['font-family'], alias(5));
    expect(chapter.css[1]['font-family'], alias(6));
    expect(chapter.css[2]['font-family'], alias(4));
    expect(chapter.css.first[LocalBookCss.fontFallbacksKey], ['serif']);
    expect(book.embeddedFonts.keys, unorderedEquals([0, 4, 5, 6].map(alias)));
    final loadedBytes = book.embeddedFonts.values.fold<int>(
      0,
      (sum, bytes) => sum + bytes.length,
    );
    expect(loadedBytes, 3600000);
    expect(loadedBytes, lessThanOrEqualTo(4 * 1024 * 1024));
  });

  testWidgets(
    'Android preview keeps only FS8 native fallback for chapter labels',
    (tester) async {
      Uint8List permit(Uint8List source, int permission) {
        final bytes = Uint8List.fromList(source);
        final data = ByteData.sublistView(bytes);
        for (var i = 0; i < data.getUint16(4); i++) {
          final entry = 12 + i * 16;
          if (data.getUint32(entry) == 0x4f532f32) {
            data.setUint16(data.getUint32(entry + 8) + 8, permission);
            return bytes;
          }
        }
        throw StateError('Missing synthetic OS/2');
      }

      final number = permit(_font, 4);
      final title = permit(_titleFont, 4);
      final body = permit(_font, 8);
      Uint8List fixture(Uint8List titleBytes) {
        final archive = Archive()
          ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
          ..addFile(ArchiveFile.string('META-INF/container.xml', container));
        final manifest = StringBuffer();
        final css = StringBuffer();
        final faces = <String, Uint8List>{
          // The number/title/body declarations come ninth or later. Only
          // faces used by this chapter may spend the font-byte budget.
          for (var i = 0; i < 8; i++) 'Unused$i': _font,
          'Number': number,
          'Title': titleBytes,
          'Body': body,
        };
        for (final face in faces.entries) {
          final name = face.key;
          final path = 'Fonts/$name.ttf';
          archive.addFile(ArchiveFile.bytes('OPS/$path', face.value));
          manifest.write(
            '<item id="$name" href="$path" media-type="font/ttf"/>',
          );
          css.write(
            '@font-face { font-family: $name; font-weight: normal; '
            'src: url("$path"); }',
          );
        }
        css.write(
          'p { font-family: Body, serif; } '
          'p.numcap { font-family: Number, serif; } '
          'p.titcap { font-family: Title, serif; }',
        );
        archive
          ..addFile(
            ArchiveFile.string('OPS/package.opf', '''
<package><manifest>
<item id="ch" href="ch.xhtml" media-type="application/xhtml+xml"/>
<item id="css" href="style.css" media-type="text/css"/>
$manifest
</manifest><spine><itemref idref="ch"/></spine></package>
'''),
          )
          ..addFile(ArchiveFile.string('OPS/style.css', css.toString()))
          ..addFile(
            ArchiveFile.string(
              'OPS/ch.xhtml',
              '<html><head><link rel="stylesheet" href="style.css"/></head>'
                  '<body><p class="numcap">A</p><p class="titcap">AAAA AAA</p>'
                  '<p>AAAA</p></body></html>',
            ),
          );
        return Uint8List.fromList(ZipEncoder().encode(archive));
      }

      final legacy = LocalEpub.parse(fixture(title));
      expect(legacy.temporaryFonts, isEmpty);
      final bodyAlias = 'miau-file-${sha256.convert(body)}';
      expect(legacy.embeddedFonts.keys, [bodyAlias]);
      expect(legacy.chapters.single.css.map((s) => s['font-family']), [
        'serif',
        'serif',
        bodyAlias,
      ]);

      final isolated = LocalEpub.parse(
        fixture(title),
        isolatedTemporaryFonts: true,
      );
      expect(isolated.embeddedFonts, isEmpty);
      expect(isolated.chapters.single.blocks, [
        LocalEpubBlock.prose,
        LocalEpubBlock.prose,
        LocalEpubBlock.prose,
      ]);
      final snapshot = EpubReadingPage.snapshotForIsolatedRenderer(
        isolated,
        0,
      )!;
      expect(snapshot.faces.map((face) => face.permission), [4, 4, 8]);
      expect(snapshot.faces.map((face) => face.weight), [400, 400, 400]);
      expect(snapshot.runs.map((run) => run.tag), ['p', 'p', 'p']);
      expect(snapshot.runs.map((run) => run.alias).toSet().length, 3);
      expect(snapshot.runs.every((run) => run.alias != null), isTrue);

      final hybrid = LocalEpub.parseAttachmentForAndroidPreview((
        'fixture.epub',
        fixture(title),
      ));
      expect(hybrid.embeddedFonts.keys, [bodyAlias]);
      expect(
        identical(
          hybrid.embeddedFonts[bodyAlias],
          hybrid.temporaryFonts[bodyAlias]!.bytes,
        ),
        isTrue,
      );
      final hybridSnapshot = EpubReadingPage.snapshotForIsolatedRenderer(
        hybrid,
        0,
        strictAndroidPreview: true,
      )!;
      expect(hybridSnapshot.faces.map((face) => face.permission), [4, 4, 8]);
      expect(hybridSnapshot.runs.map((run) => run.alias).toSet().length, 3);
      expect(
        EpubReadingPage.snapshotForIsolatedRenderer(
          hybrid,
          0,
          strictAndroidPreview: true,
          temporaryAssets: {...hybrid.temporaryFonts}..remove(bodyAlias),
        ),
        isNull,
      );

      // Simulate the host declining this section; the actual Flutter fallback
      // must still request the same native FS8 body alias, never an FS4 face.
      SharedPreferences.setMockInitialValues({});
      final requested = <String>[];
      var fallbackSeen = false;
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Teste',
            book: hybrid,
            initialLocation: 'epub-v1:0',
            onChange: (_, _) async {},
            strictAndroidPreview: true,
            experimentalIsolatedHost: (_, snapshot, fallback, _, _) {
              fallbackSeen = true;
              expect(snapshot.faces.map((face) => face.permission), [4, 4, 8]);
              return fallback;
            },
            registerFontForTesting: (alias, bytes) async {
              requested.add(alias);
              expect(bytes, orderedEquals(body));
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(fallbackSeen, isTrue);
      expect(requested.toSet(), {bodyAlias});
      expect(
        tester.widget<Text>(find.text('AAAA')).style?.fontFamily,
        bodyAlias,
      );
      for (final label in ['A', 'AAAA AAA']) {
        expect(
          tester.widget<Text>(find.text(label)).style?.fontFamily,
          isNot(startsWith('miau-temp-')),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());

      final restricted = LocalEpub.parse(
        fixture(permit(_titleFont, 2)),
        isolatedTemporaryFonts: true,
      );
      final restrictedSnapshot = EpubReadingPage.snapshotForIsolatedRenderer(
        restricted,
        0,
      )!;
      expect(restrictedSnapshot.runs[1].alias, isNull);
      expect(restrictedSnapshot.faces.map((face) => face.permission), [4, 8]);
    },
  );

  test(
    'styled paragraph keeps its temporary title face and its prose role',
    () {
      Uint8List permit(Uint8List source, int permission) {
        final bytes = Uint8List.fromList(source);
        final data = ByteData.sublistView(bytes);
        for (var i = 0; i < data.getUint16(4); i++) {
          final entry = 12 + i * 16;
          if (data.getUint32(entry) == 0x4f532f32) {
            data.setUint16(data.getUint32(entry + 8) + 8, permission);
            return bytes;
          }
        }
        throw StateError('Missing synthetic OS/2');
      }

      final fixture = _book(
        font: permit(_font, 8),
        titleFont: permit(_titleFont, 4),
        withTitles: true,
        paragraphTitle: true,
      );
      final book = LocalEpub.parse(fixture, isolatedTemporaryFonts: true);
      final snapshot = EpubReadingPage.snapshotForIsolatedRenderer(book, 0)!;
      expect(book.chapters.first.blocks.first, LocalEpubBlock.prose);
      expect(snapshot.runs.first.tag, 'p');
      expect(snapshot.runs.first.weight, 700);
      expect(snapshot.runs[1].weight, 400);
      expect(snapshot.runs.first.alias, isNot(snapshot.runs[1].alias));
      expect(snapshot.faces.map((face) => face.permission), [4, 8]);
      final off = LocalEpub.parse(fixture);
      expect(off.temporaryFonts, isEmpty);
      expect(off.chapters.first.css.first['font-family'], 'serif');
    },
  );

  test(
    'routes permitted non-installable EPUB faces only to isolated assets',
    () {
      Uint8List withPermission(int permission) {
        final bytes = Uint8List.fromList(_font);
        final table = ByteData.sublistView(bytes);
        for (var i = 0; i < table.getUint16(4); i++) {
          final entry = 12 + i * 16;
          if (table.getUint32(entry) == 0x4f532f32) {
            table.setUint16(table.getUint32(entry + 8) + 8, permission);
            return bytes;
          }
        }
        throw StateError('Missing synthetic OS/2');
      }

      for (final permission in [4, 8]) {
        final fixture = _book(font: withPermission(permission));
        final isolated = LocalEpub.parse(fixture, isolatedTemporaryFonts: true);
        expect(isolated.embeddedFonts, isEmpty);
        final alias = isolated.temporaryFonts.keys.single;
        expect(isolated.temporaryFonts[alias]!.permission, permission);
        expect(isolated.chapters.first.css.first['font-family'], alias);
        final section = EpubReadingPage.snapshotForIsolatedRenderer(
          isolated,
          0,
        )!;
        expect(section.faces.single.permission, permission);
        expect(section.runs.first.alias, section.faces.single.alias);
        expect(LocalEpub.parse(fixture).temporaryFonts, isEmpty);
      }
      for (final blocked in [2, 0x0104, 0x0208]) {
        final isolated = LocalEpub.parse(
          _book(font: withPermission(blocked)),
          isolatedTemporaryFonts: true,
        );
        expect(isolated.temporaryFonts, isEmpty);
        expect(isolated.embeddedFonts, isEmpty);
      }
    },
  );

  test(
    'accepts scoped screen styles and a declared legacy SFNT media type',
    () {
      final book = LocalEpub.parse(
        _book(legacyStyles: true, stylesheetMedia: 'all'),
      );
      final css = book.chapters.single.css.single;
      expect(css['font-family'], book.embeddedFonts.keys.single);
      expect(css['margin-bottom'], 0);
      expect(css['margin-left'], 24);
      expect(
        LocalEpub.parse(_book(legacyStyles: true, stylesheetMedia: 'print'))
            .embeddedFonts,
        isEmpty,
      );
    },
  );

  test(
    'uses only bounded, open manifest font assets with case-sensitive paths',
    () {
      final book = LocalEpub.parse(_book());
      final alias = book.embeddedFonts.keys.single;
      expect(alias, startsWith('miau-file-'));
      expect(book.chapters.single.css.single['font-family'], alias);
      expect(book.embeddedFonts[alias], _font);
      for (final bytes in [
        _book(src: "url('https://example.invalid/Title.ttf')"),
        _book(src: "url('../fonts/title.ttf')"),
        _book(src: "url('/OPS/Fonts/Title.ttf')"),
        _book(src: "url('../../../OPS/Fonts/Title.ttf')"),
        _book(src: "url('../Fonts/Title.ttf?changed')"),
        _book(src: "url('../Fonts/Title.ttf#frag')"),
        _book(src: "local('Miau Fixture'), url('../Fonts/Missing.ttf')"),
        _book(declared: false),
        _book(font: Uint8List(24)),
        _book(font: Uint8List(1024 * 1024 + 1)),
      ]) {
        final fallback = LocalEpub.parse(bytes);
        expect(fallback.embeddedFonts, isEmpty);
        expect(fallback.chapters.single.css.single['font-family'], 'serif');
      }
      expect(
        () => LocalEpub.parse(_book(encrypted: true)),
        throwsFormatException,
      );
    },
  );

  test(
    'rejects malformed ranges, wrong SFNT and forbidden embedding flags',
    () {
      final copy = Uint8List.fromList(_font);
      final table = ByteData.sublistView(copy);
      for (var i = 0; i < table.getUint16(4); i++) {
        final entry = 12 + i * 16;
        if (table.getUint32(entry) == 0x4f532f32) {
          table.setUint16(table.getUint32(entry + 8) + 8, 0x0002);
        }
      }
      expect(isEmbeddableEpubFont(copy, openType: false), isFalse);
      expect(isEmbeddableEpubFont(_font, openType: true), isFalse);
      expect(
        isEmbeddableEpubFont(
          Uint8List.sublistView(_font, 0, 80),
          openType: false,
        ),
        isFalse,
      );
      expect(
        LocalBookCss.embeddedFaces(
          '@media screen { @font-face {font-family:X; src:url(foo.ttf)} }',
        ),
        isEmpty,
      );
    },
  );

  testWidgets(
    'book font returns after override without writing reading position',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(390, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final book = LocalEpub.parse(
        _book(legacyStyles: true, stylesheetMedia: 'all'),
      );
      final alias = book.embeddedFonts.keys.single;
      final written = <(String, int?)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Teste',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (location, percent) async =>
                written.add((location, percent)),
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.pumpAndSettle();
      });
      await tester.pumpAndSettle();
      String? family() =>
          tester.widget<Text>(find.text('AAAA')).style?.fontFamily;
      expect(family(), alias);
      await showEpubControls(tester);
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Padrão do livro'));
      await tester.tap(find.text('Padrão do livro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Monoespaçada').last);
      await tester.pumpAndSettle();
      expect(family(), 'monospace');
      await tester.tap(find.text('Monoespaçada'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Padrão do livro').last);
      await tester.pumpAndSettle();
      expect(family(), alias);
      final style = find.text('Estilo do livro');
      await tester.ensureVisible(style);
      await tester.tap(style);
      await tester.pumpAndSettle();
      expect(find.text('AAAA'), findsOneWidget);
      expect(family(), isNot(alias));
      expect(written, isEmpty);
    },
  );
  test('nested chapter title keeps CSS fallback when both sources fail', () {
    final book = LocalEpub.parse(
      _book(withTitles: true, nestedTitle: true, titleFont: Uint8List(24)),
    );
    final chapter = book.chapters.single;
    expect(chapter.paragraphs[2], 'AA AAAA');
    expect(chapter.css[2]['font-family'], 'monospace');
    expect(chapter.css[2]['font-weight'], 700);
    expect(chapter.css[1]['font-family'], book.embeddedFonts.keys.single);
  });

  testWidgets(
    'chapter titles select their own local face without changing prose',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final book = LocalEpub.parse(
        _book(legacyStyles: true, withTitles: true, nestedTitle: true),
      );
      final bodyFamily = 'miau-file-${sha256.convert(_font)}';
      final titleFamily = 'miau-file-${sha256.convert(_titleFont)}';
      expect(
        book.embeddedFonts.keys,
        unorderedEquals([bodyFamily, titleFamily]),
      );
      final chapter = book.chapters.single;
      expect(chapter.title, 'AAAA AAA');
      expect(chapter.blocks, [
        LocalEpubBlock.heading,
        LocalEpubBlock.prose,
        LocalEpubBlock.prose,
        LocalEpubBlock.heading,
      ]);
      expect(chapter.css.map((style) => style['font-family']), [
        titleFamily,
        bodyFamily,
        titleFamily,
        titleFamily,
      ]);
      expect(chapter.css.first['font-weight'], 700);

      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            home: EpubReadingPage(
              title: 'Teste',
              book: book,
              initialLocation: 'epub-v1:0',
              onChange: (_, _) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      TextStyle? style(String text) =>
          tester.widget<Text>(find.text(text)).style;
      // Start the widget, preferences and engine FontLoader in the real
      // async zone, not in fake time followed by a wall-clock sleep.
      await tester.runAsync(() async {
        await open();
        final deadline = Stopwatch()..start();
        while ((style('AAAA AAA')?.fontFamily != titleFamily ||
                style('AAAA')?.fontFamily != bodyFamily) &&
            deadline.elapsed < const Duration(seconds: 2)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pumpAndSettle();
        }
      });
      await tester.pumpAndSettle();
      expect(
        style('AAAA AAA')?.fontFamily,
        titleFamily,
        reason:
            'Requested file faces: ${book.embeddedFonts.keys}; '
            "body rendered as ${style('AAAA')?.fontFamily}; "
            "second heading rendered as ${style('AAA AAA')?.fontFamily}.",
      );
      expect(style('AAAA AAA')?.fontWeight, FontWeight.bold);
      expect(style('AAAA')?.fontFamily, bodyFamily);
      double glyphAdvance(String text) {
        final rich = find.descendant(
          of: find.text(text),
          matching: find.byType(RichText),
        );
        final paragraph = tester.renderObject<RenderParagraph>(rich);
        final box = paragraph
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 1),
            )
            .first;
        final effectiveStyle = paragraph.text.style!;
        final size = paragraph.textScaler.scale(effectiveStyle.fontSize!);
        // The fixture's advance is in em units; the selection box also
        // includes the app's inherited letter spacing in logical pixels.
        return (box.right - box.left - (effectiveStyle.letterSpacing ?? 0)) /
            size;
      }

      expect(glyphAdvance('AAAA AAA'), closeTo(0.65, 0.025));
      expect(glyphAdvance('AAAA'), closeTo(0.60, 0.025));
      expect(glyphAdvance('AA AAAA'), closeTo(0.65, 0.025));
      expect(style('AA AAAA')?.fontWeight, FontWeight.bold);
      expect(style('AA AAAA')?.fontFamilyFallback, ['monospace']);
      await tester.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({
        'epub_reader_appearance_v1': '{"originalFonts":false}',
      });
      await open();
      expect(style('AAAA AAA')?.fontFamily, isNot(titleFamily));
      expect(style('AAAA')?.fontFamily, isNot(bodyFamily));
      await tester.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({
        'epub_reader_appearance_v1': '{"family":"monospace"}',
      });
      await tester.runAsync(() async {
        await open();
        final deadline = Stopwatch()..start();
        while ((style('AAAA AAA')?.fontFamily != 'monospace' ||
                style('AAAA')?.fontFamily != 'monospace') &&
            deadline.elapsed < const Duration(seconds: 2)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pumpAndSettle();
        }
      });
      await tester.pumpAndSettle();
      expect(style('AAAA AAA')?.fontFamily, 'monospace');
      expect(style('AAAA')?.fontFamily, 'monospace');
    },
  );
  testWidgets('the heading face does not wait for a pending body face', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final book = LocalEpub.parse(_book(legacyStyles: true, withTitles: true));
    final bodyFamily = 'miau-file-${sha256.convert(_font)}';
    final titleFamily = 'miau-file-${sha256.convert(_titleFont)}';
    final body = Completer<bool>();
    final title = Completer<bool>();
    final requested = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Teste',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (_, _) async {},
          registerFontForTesting: (alias, bytes) {
            expect(bytes, orderedEquals(book.embeddedFonts[alias]!));
            requested.add(alias);
            return alias == titleFamily ? title.future : body.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requested, unorderedEquals([bodyFamily, titleFamily]));
    TextStyle? style(String text) => tester.widget<Text>(find.text(text)).style;
    expect(style('AAAA AAA')?.fontFamily, isNot(titleFamily));
    expect(style('AAAA')?.fontFamily, isNot(bodyFamily));
    title.complete(true);
    await tester.pumpAndSettle();
    expect(style('AAAA AAA')?.fontFamily, titleFamily);
    expect(style('AAAA AAA')?.fontWeight, FontWeight.bold);
    expect(style('AAAA')?.fontFamily, isNot(bodyFamily));
    body.complete(true);
    await tester.pumpAndSettle();
    expect(style('AAAA')?.fontFamily, bodyFamily);
    expect(style('AAAA AAA')?.fontFamily, titleFamily);
  });

  testWidgets(
    'Android repeat of the exact confirmed KOSync target reopens once',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const codec = StandardMethodCodec();
      final opens = <(int, Object?)>[];
      final generations = <int>{};
      final target = (block: 0, utf16: 0);
      final state = ValueNotifier<(int, EpubSectionTarget?)>((0, target));
      addTearDown(state.dispose);
      var userScrolls = 0;
      MethodChannel channel(int generation) =>
          MethodChannel('com.clara.miauboxd/epub_font_view/${95 + generation}');
      for (final generation in [0, 1, 2]) {
        final native = channel(generation);
        messenger.setMockMethodCallHandler(native, (call) async {
          if (call.method == 'open') opens.add((generation, call.arguments));
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(native, null));
      }
      EpubRendererSnapshot section(EpubSectionTarget? position) =>
          EpubRendererSnapshot.build(
            [
              (
                text: 'A fixture',
                role: EpubSnapshotRole.prose,
                assetKey: 'fixture',
                weight: 400,
                style: null,
              ),
            ],
            {'fixture': (bytes: Uint8List(24), permission: 4)},
            target: position,
          )!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<(int, EpubSectionTarget?)>(
              valueListenable: state,
              builder: (context, request, _) => buildIsolatedEpubAndroidSection(
                context,
                section(request.$2),
                const SizedBox.shrink(),
                () => userScrolls++,
                (_) {},
                explicitTargetRevision: request.$1,
                platformViewForTesting: (generation, open) {
                  if (generations.add(generation)) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => open(95 + generation),
                    );
                  }
                  return SizedBox(key: ValueKey('repeat-view-$generation'));
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(opens.length, 1);
      Future<void> event(int generation, String method) async {
        await messenger.handlePlatformMessage(
          channel(generation).name,
          codec.encodeMethodCall(MethodCall(method)),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      await event(0, 'ready');
      await event(0, 'userScroll');
      expect(userScrolls, 1);

      // No intermediate rebuild cleared the previous target. The coordinate
      // is identical, but the explicit consent epoch is a new request.
      state.value = (1, target);
      await tester.pumpAndSettle();
      expect(opens.length, 2);
      expect((opens[1].$2 as Map)['target'], {'block': 0, 'utf16': 0});
      expect(generations, {0, 1});
      await event(1, 'ready');
      await event(1, 'userScroll');
      expect(userScrolls, 2);
      state.value = (1, null);
      await tester.pumpAndSettle();
      expect(opens.length, 2);
      expect(generations, {0, 1});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Android preview reflows in place after user scroll and A sliders',
    (tester) async {
      final (normalBook, previewBook, _) = _previewBooks();
      SharedPreferences.setMockInitialValues({
        'epub_reader_appearance_v1': '{"font":24,"originalFonts":true}',
      });
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('com.clara.miauboxd/epub_font_view/91');
      const codec = StandardMethodCodec();
      final commands = <MethodCall>[];
      final writes = <String>[];
      final openedGenerations = <int>{};
      Completer<bool>? pendingReflow;
      messenger.setMockMethodCallHandler(channel, (call) async {
        commands.add(call);
        if (call.method == 'reflow' && pendingReflow != null) {
          return pendingReflow.future;
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: EpubReadingPage(
            title: 'Livro',
            book: normalBook,
            initialLocation: 'epub-v1:1',
            onChange: (location, _) async => writes.add(location),
            loadAndroidPreviewBook: () async => previewBook,
            registerFontForTesting: (_, _) async => true,
            androidPreviewHostForTesting:
                (context, snapshot, fallback, scroll, tap, status) {
                  return buildIsolatedEpubAndroidSection(
                    context,
                    snapshot,
                    fallback,
                    scroll,
                    tap,
                    onStatus: status,
                    platformViewForTesting: (generation, open) {
                      if (openedGenerations.add(generation)) {
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => open(91),
                        );
                      }
                      return GestureDetector(
                        key: ValueKey('fixture-view-$generation'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => tap(const Offset(.5, .5)),
                      );
                    },
                  );
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(commands.where((c) => c.method == 'open').length, 1);
      Future<void> nativeEvent(String method) async {
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(MethodCall(method)),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      await nativeEvent('ready');
      await nativeEvent('userScroll');
      await showEpubControls(tester);
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      final margin = find.byKey(const ValueKey('Margem lateral'));
      await tester.ensureVisible(margin);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(margin);
      await tester.tapAt(Offset(bounds.right - 40, bounds.center.dy));
      await tester.pumpAndSettle();
      final reflows = commands.where((c) => c.method == 'reflow').toList();
      expect(reflows, isNotEmpty);
      final payload = reflows.last.arguments as Map;
      expect(payload.keys, unorderedEquals(['theme', 'parts']));
      expect(
        (payload['parts'] as List).every(
          (part) => (part as Map).keys.every(
            (key) => key == 'style' || key == 'effectiveSize',
          ),
        ),
        isTrue,
      );
      expect((payload['theme'] as Map)['effectiveBodySize'], 48.0);
      expect(commands.where((c) => c.method == 'open').length, 1);
      expect(openedGenerations, {0});
      expect(writes, isEmpty);

      // Refusal to measure a visible glyph leaves the native surface open;
      // no fallback/remount or fabricated progress is triggered by the slider.
      pendingReflow = Completer<bool>();
      final font = find.byWidgetPredicate(
        (w) => w is Slider && w.min == 14 && w.max == 34,
      );
      await tester.ensureVisible(font);
      await tester.pumpAndSettle();
      final fontBounds = tester.getRect(font);
      await tester.tapAt(Offset(fontBounds.right - 45, fontBounds.center.dy));
      await tester.pumpAndSettle();
      expect(
        commands.where((c) => c.method == 'reflow').length,
        greaterThan(reflows.length),
      );
      expect(commands.where((c) => c.method == 'open').length, 1);
      expect(openedGenerations, {0});
      final close = find.byTooltip('Fechar aparência');
      await tester.ensureVisible(close);
      await tester.pumpAndSettle();
      await tester.tap(close);
      await tester.pumpAndSettle();
      pendingReflow.complete(false);
      pendingReflow = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('fixture-view-0')), findsOneWidget);
      expect(writes, isEmpty);
    },
  );

  testWidgets(
    'enabling and disabling original fonts in menu A persists the preference and preserves custom appearance and position',
    (tester) async {
      final (normalBook, previewBook, bodyAlias) = _previewBooks();
      expect(previewBook.embeddedFonts.keys, [bodyAlias]);
      expect(
        identical(
          previewBook.embeddedFonts[bodyAlias],
          previewBook.temporaryFonts[bodyAlias]!.bytes,
        ),
        isTrue,
      );

      const savedAppearance =
          '{"appearance":"sepia","font":24,"spacing":1.8,"spacingOverride":true,'
          '"fileColors":false,"leftAlign":true,"sideMargin":28,"topMargin":16,'
          '"bottomMargin":40,"originalFonts":false}';
      SharedPreferences.setMockInitialValues({
        'epub_reader_appearance_v1': savedAppearance,
      });

      final written = <(String, int?)>[];
      final snapshots = <dynamic>[];
      var previewLoads = 0;
      final scaler = ValueNotifier<TextScaler>(TextScaler.noScaling);
      final reject = ValueNotifier<bool>(false);
      addTearDown(scaler.dispose);
      addTearDown(reject.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => ValueListenableBuilder<TextScaler>(
            valueListenable: scaler,
            builder: (context, scale, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: scale),
              child: child!,
            ),
          ),
          home: EpubReadingPage(
            title: 'Livro',
            book: normalBook,
            initialLocation: 'epub-v1:1',
            onChange: (location, percent) async =>
                written.add((location, percent)),
            loadAndroidPreviewBook: () async {
              previewLoads++;
              return previewBook;
            },
            androidPreviewHostForTesting:
                (_, snapshot, fallback, _, _, status) {
                  if (snapshot.faces.length == 2) {
                    snapshots.add(snapshot);
                    return ValueListenableBuilder<bool>(
                      valueListenable: reject,
                      builder: (context, failed, _) {
                        status(
                          failed
                              ? 'Renderizador recusou as fontes; leitura normal mantida.'
                              : 'Fontes confirmadas neste trecho.',
                        );
                        return failed
                            ? fallback
                            : const SizedBox(
                                key: ValueKey('isolated-preview-active'),
                              );
                      },
                    );
                  }
                  return fallback;
                },
            registerFontForTesting: (_, _) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      // An explicit opt-out persists across reader opens.
      expect(previewLoads, 0);
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsNothing,
      );

      final readingSection = find.byKey(const PageStorageKey('epub-text-1'));
      final readingScroll = find
          .descendant(of: readingSection, matching: find.byType(Scrollable))
          .first;
      final prose = find.descendant(
        of: readingSection,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data ?? widget.textSpan?.toPlainText() ?? '').contains(
                'AAAA AAAA AAAA AAAA AAAA',
              ),
        ),
      );
      expect(prose, findsOneWidget);
      // Relative title size and margins can make a fixed drag stop inside
      // the title. Establish that the prose actually starts above the
      // reading viewport before exercising the renderer swap.
      await tester.drag(readingSection, const Offset(0, -350));
      await tester.pumpAndSettle();
      for (
        var attempt = 0;
        attempt < 5 &&
            tester.getTopLeft(prose).dy >
                tester.getTopLeft(readingSection).dy - 8;
        attempt++
      ) {
        await tester.drag(readingSection, const Offset(0, -160));
        await tester.pumpAndSettle();
      }
      expect(
        tester.getTopLeft(prose).dy,
        lessThanOrEqualTo(tester.getTopLeft(readingSection).dy - 8),
        reason: 'The native reader must have reached the prose block.',
      );
      final nativeOffset = tester
          .state<ScrollableState>(readingScroll)
          .position
          .pixels;
      expect(nativeOffset, greaterThan(0));
      await showEpubControls(tester);
      expect(find.text('Trecho 2 de 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();

      final sheetScroll = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(SingleChildScrollView),
      );
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Fonte original do EPUB',
      );
      await tester.dragUntilVisible(toggle, sheetScroll, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(previewLoads, 1);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsOneWidget,
      );
      expect(snapshots, isNotEmpty);
      expect(snapshots.last.target, (block: 1, utf16: 0));
      expect(find.text('Fontes confirmadas neste trecho.'), findsOneWidget);
      reject.value = true;
      await tester.pumpAndSettle();
      expect(
        find.text('Renderizador recusou as fontes; leitura normal mantida.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsNothing,
      );
      reject.value = false;
      await tester.pumpAndSettle();
      scaler.value = const TextScaler.linear(2);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsOneWidget,
      );
      expect(snapshots.last.textSizes, (body: 48.0, heading: 60.0));
      expect(snapshots.last.runs[0].tag, 'p');
      expect(snapshots.last.runs[0].effectiveSize, 108.0);
      expect(snapshots.last.runs[1].effectiveSize, 48.0);
      expect(snapshots.last.runs[0].style?.topMargin, closeTo(44.88, .01));
      expect(snapshots.last.runs[0].style?.bottomMargin, 96.0);
      expect(snapshots.last.runs[0].alias, isNotNull);
      expect(snapshots.last.faces.map((f) => f.permission), [4, 0]);

      scaler.value = const _NonlinearReaderScaler();
      await tester.pumpAndSettle();
      // Flutter 3.50.3 compares MediaQueryData with the legacy estimate.
      // Model the platform accessibility event as well: the estimate stays
      // at 2, but the actual nonlinear scaling curve changed.
      final beforeScaleEvent = snapshots.length;
      tester.binding.handleTextScaleFactorChanged();
      await tester.pumpAndSettle();
      expect(snapshots.length, greaterThan(beforeScaleEvent));
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsOneWidget,
      );
      expect(snapshots.last.textSizes, (body: 48.0, heading: 55.5));
      expect(snapshots.last.runs[0].effectiveSize, 85.5);
      expect(snapshots.last.runs[1].effectiveSize, 48.0);
      expect(snapshots.last.target, (block: 1, utf16: 0));

      scaler.value = TextScaler.noScaling;
      await tester.pumpAndSettle();
      expect(
        find.text('O título deste trecho usa uma fonte incorporada.'),
        findsNothing,
      );
      final activeSnapshot = snapshots.last;
      expect(activeSnapshot.target, (block: 1, utf16: 0));
      expect(activeSnapshot.faces.map((f) => f.permission), [4, 0]);
      expect(activeSnapshot.runs[0].alias, isNotNull);
      expect(activeSnapshot.runs[0].weight, 700);
      expect(activeSnapshot.runs[0].genericFamily, 'monospace');
      expect(activeSnapshot.runs[0].style?.align, 'center');
      expect(activeSnapshot.runs[1].alias, isNotNull);
      expect(activeSnapshot.runs[1].style?.align, 'left');
      expect(activeSnapshot.runs[1].style?.indent, 20);
      expect(activeSnapshot.theme?.fontSize, 24);
      expect(activeSnapshot.theme?.lineHeight, 1.8);
      expect(activeSnapshot.theme?.sideMargin, 28);
      expect(activeSnapshot.theme?.topMargin, 16);
      expect(activeSnapshot.theme?.paper, 0xFFF5E8CB);

      // Manual font override still yields to the user's explicit choice.
      await tester.dragUntilVisible(
        find.text('Padrão do livro'),
        sheetScroll,
        const Offset(0, -120),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Padrão do livro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Monoespaçada').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsNothing,
      );

      // Restore auto font, then turn off preview in menu A without changing
      // reading position or saved preferences.
      final manualFont = find.text('Monoespaçada');
      await tester.ensureVisible(manualFont);
      await tester.pumpAndSettle();
      await tester.tap(manualFont.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Padrão do livro').hitTestable().last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsOneWidget,
      );

      await tester.dragUntilVisible(toggle, sheetScroll, const Offset(0, 120));
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(
        find.byKey(const ValueKey('isolated-preview-active')),
        findsNothing,
      );
      final prefs = await SharedPreferences.getInstance();
      final preferences = jsonDecode(
        prefs.getString('epub_reader_appearance_v1')!,
      );
      expect(preferences['originalFonts'], isFalse);
      expect(preferences['appearance'], 'sepia');
      expect(preferences['sideMargin'], 28);
      expect(written, isEmpty);
      expect(
        tester.state<ScrollableState>(readingScroll).position.pixels,
        closeTo(nativeOffset, 1),
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle.hitTestable());
      await tester.pumpAndSettle();
      expect(previewLoads, 2);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      final disposedSnapshotCount = snapshots.length;
      tester.binding.handleTextScaleFactorChanged();
      await tester.pumpAndSettle();
      expect(snapshots.length, disposedSnapshotCount);
      expect(tester.takeException(), isNull);
      expect(written, isEmpty);
    },
  );

  for (final move in ['scroll', 'turn']) {
    testWidgets(
      'delayed original fonts do not replace a moved reader ($move)',
      (tester) async {
        final (normalBook, previewBook, _) = _previewBooks();
        SharedPreferences.setMockInitialValues({
          'epub_reader_appearance_v1': '{"font":24,"spacing":1.8}',
        });
        final pending = Completer<LocalEpub>();
        var previewLoads = 0;
        var hostMounts = 0;
        final written = <String>[];
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            home: EpubReadingPage(
              title: 'Livro',
              book: normalBook,
              initialLocation: 'epub-v1:1',
              onChange: (location, _) async => written.add(location),
              loadAndroidPreviewBook: () {
                previewLoads++;
                return pending.future;
              },
              androidPreviewHostForTesting: (_, _, _, _, _, _) {
                hostMounts++;
                return const SizedBox(key: ValueKey('delayed-font-host'));
              },
              registerFontForTesting: (_, _) async => true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(previewLoads, 1);
        expect(hostMounts, 0);
        final nativePage = find.byKey(const PageStorageKey('epub-text-1'));
        final readingScroll = find
            .descendant(of: nativePage, matching: find.byType(Scrollable))
            .first;
        double? offset;
        if (move == 'scroll') {
          await tester.drag(nativePage, const Offset(0, -350));
          await tester.pumpAndSettle();
          offset = tester.state<ScrollableState>(readingScroll).position.pixels;
          expect(offset, greaterThan(0));
        } else {
          await showEpubControls(tester);
          await tester.tap(find.byTooltip('Página anterior'));
          await tester.pumpAndSettle();
          expect(written, contains('epub-v1:0'));
        }
        pending.complete(previewBook);
        await tester.pumpAndSettle();
        expect(hostMounts, 0);
        expect(find.byKey(const ValueKey('delayed-font-host')), findsNothing);
        if (offset != null) {
          expect(
            tester.state<ScrollableState>(readingScroll).position.pixels,
            closeTo(offset, 1),
          );
          expect(written, isEmpty);
        } else {
          expect(find.text('Trecho 1 de 2'), findsOneWidget);
          expect(written.last, 'epub-v1:0');
        }
      },
    );
  }
}

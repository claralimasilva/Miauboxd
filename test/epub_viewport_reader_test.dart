import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/epub_anchor_codec.dart';
import 'package:miauboxd/epub_viewport_book.dart';
import 'package:miauboxd/epub_viewport_page.dart';
import 'package:miauboxd/epub_viewport_reader.dart';
import 'package:miauboxd/epub_viewport_route.dart';
import 'package:miauboxd/kosync_progress_preview.dart';
import 'package:miauboxd/kosync_viewport_session.dart';
import 'package:miauboxd/local_book_css.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

LocalEpub _epub(List<String> bodies) => LocalEpub.parse(_bytes(bodies));

Uint8List _bytes(
  List<String> bodies, {
  String css = '',
  String language = '',
  String toc = '',
  String ncx = '',
}) {
  final archive = Archive();
  void add(String name, String text) =>
      archive.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="b.opf" '
        'media-type="application/oebps-package+xml"/></rootfiles></container>',
  );
  final ids = [for (var i = 0; i < bodies.length; i++) i];
  add(
    'b.opf',
    '<package><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '${language.isEmpty ? "" : "<dc:language>$language</dc:language>"}'
        '</metadata><manifest>'
        '${toc.isEmpty ? "" : '<item id="nav" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/>'}'
        '${ncx.isEmpty ? "" : '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'}'
        '${[for (final i in ids) '<item id="c$i" href="c$i.xhtml" media-type="application/xhtml+xml"/>'].join()}'
        '</manifest><spine${ncx.isEmpty ? "" : ' toc="ncx"'}>${[for (final i in ids) '<itemref idref="c$i"/>'].join()}</spine></package>',
  );
  if (toc.isNotEmpty) {
    add(
      'toc.xhtml',
      '<html xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc">$toc</nav></body></html>',
    );
  }
  if (ncx.isNotEmpty) add('toc.ncx', '<ncx><navMap>$ncx</navMap></ncx>');
  for (final i in ids) {
    add(
      'c$i.xhtml',
      '<html><head><style>$css</style></head><body>${bodies[i]}</body></html>',
    );
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final book = EpubViewportBook(
    _epub([
      '<h1>Título</h1><p>Um 🐈 gato.</p><script>x()</script><p>Fim.</p>',
      '<p>Segundo <b>capítulo</b>.</p>',
    ]),
  );

  test('mensagens levam só texto e estilos do parser', () {
    final chapter = jsonDecode(book.chapterMessage(0)!) as Map;
    expect(
      [for (final b in chapter['blocks'] as List) (b as List)[0]],
      ['Título', 'Um 🐈 gato.', 'Fim.'],
    );
    expect(book.chapterMessage(2), isNull);
    expect(book.fontMessages, isEmpty);
  });

  test('rótulos do sumário preservam o front matter e o idioma do livro', () {
    final labeled = EpubViewportBook(
      LocalEpub.parseForViewport(
        _bytes(
          [
            '<p>Folha inicial.</p>',
            '<p>Dedicatória.</p>',
            '<h1>Prefácio</h1><p>Texto anterior.</p>',
            '<p id="titulo">Capítulo 1</p><p>Texto do capítulo.</p>',
            '<h1>Capítulo 2</h1><p>Outro texto.</p>',
            '<p>Sem título.</p>',
          ],
          language: 'pt-br',
          toc:
              '<ol><li><a href="c0.xhtml">Folha inicial</a></li>'
              '<li><a href="c1.xhtml">Dedicatória</a></li>'
              '<li><a href="c2.xhtml">Prefácio</a></li>'
              '<li><a href="c3.xhtml#titulo">Capítulo 1</a></li>'
              '<li><a href="c4.xhtml">Capítulo 2</a></li>'
              '<li><a href="c5.xhtml#a">Parte A</a></li>'
              '<li><a href="c5.xhtml#b">Parte B</a></li></ol>',
          css: 'p{text-align:justify}',
        ),
      ),
    );
    expect(List.generate(6, labeled.chapterLabel), [
      'Folha inicial',
      'Dedicatória',
      'Prefácio',
      'Capítulo 1',
      'Capítulo 2',
      'Seção 6',
    ]);
    expect(labeled.book.viewportLanguage, 'pt-BR');
    final look = const EpubViewportLook(
      justifyProse: true,
      hyphenate: true,
      top: 8,
      bottom: 44,
    );
    final message = jsonDecode(labeled.lookMessage(look)) as Map;
    expect(message['theme'], containsPair('language', 'pt-BR'));
    expect(message['theme'], containsPair('hyphenate', true));
    expect(message['theme'], containsPair('top', 8));
    expect(message['theme'], containsPair('bottom', 44));
    final chapter = jsonDecode(labeled.chapterMessage(3)!) as Map;
    final blocks = chapter['blocks'] as List;
    final styles = message['styles'] as List;
    final authored =
        jsonDecode(labeled.lookMessage(const EpubViewportLook())) as Map;
    expect(
      (authored['styles'] as List)[(blocks[0] as List)[2]],
      containsPair('align', 'justify'),
    );
    expect(styles[(blocks[0] as List)[2]], containsPair('align', 'start'));
    expect(styles[(blocks[0] as List)[2]], containsPair('prose', false));
    expect(styles[(blocks[1] as List)[2]], containsPair('align', 'justify'));
    expect(styles[(blocks[1] as List)[2]], containsPair('prose', true));
    final overridden = jsonDecode(
      labeled.lookMessage(look.copyWith(language: 'en-GB')),
    ) as Map;
    expect(overridden['theme'], containsPair('language', 'en-GB'));
    expect(safeEpubLanguage('https://example.invalid'), isNull);
    expect(safeEpubLanguage('und'), isNull);
  });

  test('fragmentos de TOC precisam existir no início sem duplicação', () {
    final parsed = LocalEpub.parseForViewport(
      _bytes(
        [
          '<section id="inicio"><h1>Primeira linha</h1><p>Corpo.</p></section>',
          '<p id="verdadeiro">Primeiro texto.</p>',
          '<p>Primeiro texto.</p><h2 id="meio">Heading real</h2>',
          '<p id="duplicado">Primeiro.</p><p id="duplicado">Segundo.</p>',
          '<p id="fora">Texto local.</p>',
          '<p id="a">Texto inicial.</p><p>Outro.</p>',
        ],
        toc:
            '<ol>'
            '<li><a href="c0.xhtml#inicio">Capítulo 1</a></li>'
            '<li><a href="c1.xhtml#inexistente">Rótulo inexistente</a></li>'
            '<li><a href="c2.xhtml#meio">Rótulo no meio</a></li>'
            '<li><a href="c3.xhtml#duplicado">Rótulo duplicado</a></li>'
            '<li><a href="https://example.invalid/c4.xhtml#fora">Rótulo externo</a></li>'
            '<li><a href="c5.xhtml#a">Capítulo 6</a></li></ol>',
      ),
    );
    expect(parsed.viewportLabels, {0: 'Capítulo 1', 5: 'Capítulo 6'});
    final viewport = EpubViewportBook(parsed);
    expect(viewport.chapterLabel(0), 'Capítulo 1');
    expect(viewport.chapterLabel(1), 'Seção 2');
    expect(viewport.chapterLabel(2), 'Heading real');
    expect(viewport.chapterLabel(3), 'Seção 4');
    expect(viewport.chapterLabel(4), 'Seção 5');
    expect(viewport.chapterLabel(5), 'Capítulo 6');
  });

  test('NCX explícito nomeia apenas uma seção inequívoca', () {
    final oldBook = EpubViewportBook(
      LocalEpub.parseForViewport(
        _bytes(
          ['<p>Introdução.</p>', '<p>Um capítulo.</p>', '<p>Fim.</p>'],
          ncx:
              '<navPoint><navLabel><text>Introdução</text></navLabel><content src="c0.xhtml"/></navPoint>'
              '<navPoint><navLabel><text>Capítulo 1</text></navLabel><content src="c1.xhtml"/></navPoint>'
              '<navPoint><navLabel><text>Outro</text></navLabel><content src="c2.xhtml#a"/></navPoint>'
              '<navPoint><navLabel><text>Fim</text></navLabel><content src="c2.xhtml#b"/></navPoint>',
        ),
      ),
    );
    expect(List.generate(3, oldBook.chapterLabel), [
      'Introdução',
      'Capítulo 1',
      'Seção 3',
    ]);
  });

  test('justification changes only prose and preserves original formats', () {
    final styled = EpubViewportBook(
      LocalEpub.parseForViewport(
        _bytes(
          [
            '<h1>Capítulo</h1><p>Um parágrafo.</p><blockquote>Uma citação.</blockquote>',
          ],
          css: 'h1{text-align:center}p{text-align:left}blockquote{text-align:right}',
        ),
      ),
    );
    final list = (jsonDecode(
      styled.lookMessage(
        const EpubViewportLook(justifyProse: true, animateTurns: false),
      ),
    ) as Map);
    final styles = (list['styles'] as List).cast<Map>();
    expect(styles.map((s) => s['align']), ['center', 'justify', 'right']);
    expect((list['theme'] as Map)['animateTurns'], isFalse);
    final original =
        jsonDecode(styled.lookMessage(const EpubViewportLook())) as Map;
    expect((original['styles'] as List).map((s) => (s as Map)['align']), [
      'center',
      'left',
      'right',
    ]);
    expect((original['theme'] as Map)['animateTurns'], isTrue);
  });

  test('posição converte entre UTF-16 e pontos de código', () {
    // "Um 🐈 g": the cat is one code point and two UTF-16 units.
    final anchor = book.anchorAt(0, 1, 6)!;
    expect(anchor, (chapter: 0, paragraph: 1, offset: 5));
    expect((jsonDecode(book.goMessage(anchor)!) as Map)['at'], {
      'chapter': 0,
      'block': 1,
      'offset': 6,
    });
    expect(book.anchorAt(0, 9, 0), isNull);
    // Between the two halves of the cat.
    expect(book.anchorAt(0, 1, 4), isNull);
    expect(book.anchorAt(0, 1, 3), isNotNull);
    expect(book.anchorAt(0, 1, 11), isNull);
    for (final bad in const [
      (chapter: 2, paragraph: 0, offset: 0),
      (chapter: -1, paragraph: 0, offset: 0),
      (chapter: 0, paragraph: 3, offset: 0),
      (chapter: 0, paragraph: 1, offset: 10),
      (chapter: 0, paragraph: 1, offset: -1),
    ]) {
      expect(book.goMessage(bad), isNull, reason: '$bad');
      final open = jsonDecode(book.openMessage(const EpubViewportLook(), bad));
      expect((open as Map)['at'], {'chapter': 0, 'block': 0, 'offset': 0});
    }
    expect(book.fractionAt(0, 0, 0), 0);
    expect(book.fractionAt(1, 0, 0), closeTo(21 / 38, .001));
  });

  testWidgets('uma única vista serve o livro inteiro', (tester) async {
    final sent = <Map<String, Object?>>[];
    const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/7');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      sent.add(jsonDecode(call.arguments as String) as Map<String, Object?>);
      return null;
    });
    Future<void> reply(Map<String, Object?> message) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('message', jsonEncode(message)),
        ),
        (_) {},
      );
      await tester.pump();
    }

    final controller = EpubViewportController();
    final places = <EpubViewportPlace>[];
    final failures = <String>[];
    final diagnostics = <String>[];
    var created = 0;
    Widget reader(EpubViewportLook look) => MediaQuery(
      data: const MediaQueryData(),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: EpubViewportReader(
          book: book,
          look: look,
          controller: controller,
          onPlace: places.add,
          onFailed: failures.add,
          onFailureDiagnostic: diagnostics.add,
          viewForTesting: (done) => _View(() {
            created++;
            done(7);
          }),
        ),
      ),
    );
    final cover = find.byKey(const ValueKey('epub-viewport-cover'));
    await tester.pumpWidget(reader(const EpubViewportLook()));
    await tester.pump();
    expect(sent.map((m) => m['type']), ['open']);
    expect(cover, findsOneWidget);
    await reply({'type': 'need', 'chapter': 0});
    await reply({'type': 'ready', 'fonts': <String>[]});
    expect(cover, findsNothing);

    controller.turn(1);
    await reply({'type': 'need', 'chapter': 1});
    await reply({
      'type': 'place',
      'seq': 0,
      'chapter': 1,
      'block': 0,
      'offset': 0,
      'mode': 'pages',
      'page': 0,
      'pages': 1,
    });
    await tester.pumpWidget(reader(const EpubViewportLook(font: 24)));
    await tester.pumpWidget(reader(const EpubViewportLook(font: 24)));
    await tester.pump();
    expect(sent.map((m) => m['type']), [
      'open',
      'chapter',
      'turn',
      'chapter',
      'look',
    ]);
    expect(places.single.anchor, (chapter: 1, paragraph: 0, offset: 0));
    expect(created, 1);
    expect(cover, findsNothing);
    // Only what was reported after the last jump counts.
    controller.go((chapter: 9, paragraph: 0, offset: 0));
    expect(sent.last['type'], 'look');
    expect(sent.last['seq'], 1);
    controller.go((chapter: 0, paragraph: 1, offset: 0));
    expect(sent.last['type'], 'go');
    expect(sent.last['seq'], 2);
    Map<String, Object?> place(int seq, int offset) => {
      'type': 'place',
      'seq': seq,
      'chapter': 0,
      'block': 1,
      'offset': offset,
      'mode': 'pages',
      'page': 0,
      'pages': 1,
    };
    await reply(place(0, 0));
    await reply(place(1, 0));
    await reply(place(2, 4));
    for (final bad in <Map<String, Object?>>[
      {'mode': 'livro'},
      {'page': -1},
      {'page': 1},
      {'page': null},
      {'pages': 0},
      {'pages': 1500001},
      {'mode': 'scroll'},
      {'page': .5},
    ]) {
      await reply({...place(2, 0), ...bad});
    }
    expect(places, hasLength(1));
    await reply({
      ...place(2, 0),
      'mode': 'scroll',
      'page': null,
      'pages': null,
    });
    expect(places.last.mode, EpubViewportMode.scroll);
    await reply(place(2, 5));
    expect(places.last.anchor, (chapter: 0, paragraph: 1, offset: 4));
    await reply({'type': 'failed', 'reason': 'chapter'});
    expect(failures, ['chapter']);
    expect(diagnostics, ['leitura/chapter']);
  });

  test('diagnóstico do leitor contém apenas etapas e motivos fixos', () {
    String code(bool created, bool requested, bool ready, String reason) =>
        epubViewportFailureDiagnostic(
          platformCreated: created,
          chapterRequested: requested,
          ready: ready,
          reason: reason,
        );
    expect(code(false, false, false, 'timeout'), 'plataforma/timeout');
    expect(code(true, false, false, 'open'), 'inicializacao/open');
    expect(code(true, true, false, 'timeout'), 'capitulo/timeout');
    expect(code(true, true, true, 'gone'), 'leitura/gone');
    expect(
      code(true, false, false, 'título/texto privado'),
      'inicializacao/outro',
    );
  });

  testWidgets('rodapé e relógio não recriam a vista nem enviam nova fonte', (
    tester,
  ) async {
    const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/77');
    const statusChannel = MethodChannel(
      'com.clara.miauboxd/epub_viewport_status',
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    final statusCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      statusChannel,
      (call) async {
        statusCalls.add(call);
        return null;
      },
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    final sent = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return null;
    });
    var created = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: EpubViewportPage(
          title: book.book.title,
          book: book,
          choices: (
            mode: EpubViewportMode.pages,
            font: 18.0,
            side: 18.0,
            top: 8.0,
            bottom: 44.0,
            leading: null,
            bookStyle: true,
            justifyProse: false,
            hyphenate: false,
            language: 'auto',
            showChapterPage: true,
            showClock: true,
            animateTurns: true,
            volumeKeys: false,
            paper: EpubViewportPaper.app,
          ),
          fullscreenAvailable: true,
          viewForTesting: (done) => _View(() {
            created++;
            done(77);
          }),
        ),
      ),
    );
    await tester.pump();
    Future<void> reply(Map<String, Object?> data) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('message', jsonEncode(data))),
        (_) {},
      );
      await tester.pump();
    }

    await reply({'type': 'ready', 'fonts': <String>[]});
    Map<String, Object?> place(int page) => {
      'type': 'place',
      'seq': 0,
      'chapter': 0,
      'block': 1,
      'offset': 0,
      'mode': 'pages',
      'page': page,
      'pages': 4,
    };
    await reply(place(1));
    final footer = find.byKey(const Key('epub-viewport-always-position'));
    final clock = find.byKey(const Key('epub-viewport-clock'));
    final chapterLabel = find.byKey(const Key('epub-viewport-chapter-label'));
    final pageLabel = find.byKey(const Key('epub-viewport-page-label'));
    expect(tester.widget<Text>(chapterLabel).data, 'Título');
    expect(tester.widget<Text>(pageLabel).data, 'página 2 de 4');
    expect(clock, findsOneWidget);
    expect(
      tester.getBottomLeft(clock).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(EpubViewportReader)).dy),
    );
    expect(
      tester.getTopLeft(footer).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.byType(EpubViewportReader)).dy,
      ),
    );
    expect(statusCalls.single.method, 'hide');
    final firstLease = statusCalls.single.arguments;
    // Emulate the platform dropping its top padding after hide. It must
    // not change the already measured reading viewport.
    final initialBounds = tester.getRect(find.byType(EpubViewportReader));
    tester.view.padding = const FakeViewPadding();
    await tester.pump();
    expect(tester.getRect(find.byType(EpubViewportReader)), initialBounds);
    final clockVisibility = find.byKey(
      const Key('epub-viewport-clock-visibility'),
    );
    final positionVisibility = find.byKey(
      const Key('epub-viewport-position-visibility'),
    );
    final readerBounds = tester.getRect(find.byType(EpubViewportReader));
    final before = sent.length;
    await reply({'type': 'tap', 'x': .5, 'y': .5});
    expect(tester.widget<Visibility>(clockVisibility).visible, isFalse);
    expect(tester.widget<Visibility>(positionVisibility).visible, isFalse);
    expect(find.byTooltip('Aparência'), findsOneWidget);
    expect(tester.getRect(find.byType(EpubViewportReader)), readerBounds);
    expect(statusCalls.last.method, 'show');
    expect(statusCalls.last.arguments, firstLease);
    tester.view.padding = const FakeViewPadding(top: 24);
    await tester.pump();
    expect(tester.getRect(find.byType(EpubViewportReader)), readerBounds);
    await reply({'type': 'tap', 'x': .5, 'y': .5});
    expect(tester.widget<Visibility>(clockVisibility).visible, isTrue);
    expect(tester.widget<Visibility>(positionVisibility).visible, isTrue);
    expect(statusCalls.last.method, 'hide');
    expect(statusCalls.last.arguments, firstLease);
    tester.view.padding = const FakeViewPadding();
    await tester.pump();
    expect(tester.getRect(find.byType(EpubViewportReader)), readerBounds);
    await reply(place(2));
    expect(tester.widget<Text>(pageLabel).data, 'página 3 de 4');
    await tester.pump(const Duration(minutes: 1));
    expect(created, 1);
    expect(sent.length, before);
    expect(tester.takeException(), isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(statusCalls.last.method, 'restore');
    expect(statusCalls.last.arguments, firstLease);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(statusCalls.last.method, 'hide');
    final latestLease = statusCalls.last.arguments;
    expect(latestLease, greaterThan(firstLease));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(statusCalls.last.method, 'restore');
    expect(statusCalls.last.arguments, latestLease);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      statusChannel,
      null,
    );
  });

  test('estilo relativo existe só na leitura da rota nova', () {
    const body =
        '<h1>Título</h1><p class="n">Nota.</p><p><span>Texto.</span></p>';
    const css =
        'body{font-size:1em}.n{font-size:80%;margin:0 10%;font-style:italic;color:#7a1f3d}';
    final bytes = _bytes([body], css: css);
    final official = LocalEpub.parse(bytes).chapters.single;
    expect(official.css.any((c) => c.containsKey('font-size')), isFalse);
    expect(official.css.any((c) => c.containsKey('font-style')), isFalse);
    expect(
      official.css.expand((c) => c.values).whereType<LocalBookRelativeLength>(),
      isEmpty,
    );

    final book = EpubViewportBook(LocalEpub.parseForViewport(bytes));
    expect(book.book.chapters.single.paragraphs, official.paragraphs);
    List<Object?> styles(EpubViewportLook look) =>
        (jsonDecode(book.lookMessage(look)) as Map)['styles'] as List;
    final [title, note, plain] = styles(
      const EpubViewportLook(font: 20, side: 30, width: 360),
    ).cast<Map<String, Object?>>();
    expect(title['size'], 25);
    expect(plain['size'], 20);
    expect(note['size'], 16);
    expect(note['italic'], isTrue);
    expect(note['ink'], 0xff7a1f3d);
    final dark =
        styles(const EpubViewportLook(dark: true, paper: 0xff000000))[1] as Map;
    expect(dark['ink'], isNull);
    final own = styles(const EpubViewportLook(bookStyle: false))[1] as Map;
    expect([own['ink'], own['face'], own['align']], [null, null, null]);
  });

  test('rota só é ativada nos builds Android explícitos', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(epubViewportRouteAvailable, isFalse);
    const officialBuilds = {
      '.github/workflows/release.yml',
      '.github/workflows/quality-checks.yml',
    };
    const privateBuilds = {
      '.github/workflows/miauboxd-private-pilot.yml',
      '.github/workflows/miauboxd-private-pilot-264.yml',
      '.github/workflows/miauboxd-private-pilot-264-final.yml',
    };
    final builds = {
      ...officialBuilds,
      ...privateBuilds.where((path) => File(path).existsSync()),
    };
    final enabled = <String>{};
    for (final folder in ['.github', 'scripts', 'android-res']) {
      for (final file in Directory(folder).listSync(recursive: true)) {
        if (file is! File || file.path.endsWith('.wav')) continue;
        final contents = utf8.decode(
          file.readAsBytesSync(),
          allowMalformed: true,
        );
        if (!contents.contains('MIAU_EPUB_VIEWPORT_READER')) continue;
        final path = file.path.replaceAll('\\', '/');
        expect(builds, contains(path));
        if (privateBuilds.contains(path)) {
          expect(contents, contains('workflow_dispatch:'));
          expect(contents, contains('github.run_number == 1'));
          expect(contents, contains('github.run_attempt == 1'));
          expect(contents, contains('openssl cms -encrypt'));
          expect(
            contents,
            contains("github.event_name == 'workflow_dispatch'"),
          );
          expect(contents, contains("github.ref == 'refs/heads/main'"));
          expect(contents, contains('github.run_number == 1'));
          expect(contents, contains('github.run_attempt == 1'));
          expect(contents, contains('openssl cms -encrypt'));
        }
        // The private dispatch workflows split their Android command across
        // shell continuations, unlike the two ordinary build workflows.
        final lines = contents
            .replaceAll(RegExp(r'\\\r?\n[ \t]*'), ' ')
            .split('\n')
            .where((line) => line.contains('MIAU_EPUB_VIEWPORT_READER'));
        expect(lines, hasLength(1));
        expect(lines.single, contains('flutter build apk'));
        expect(
          lines.single,
          contains('--dart-define=MIAU_EPUB_VIEWPORT_READER=true'),
        );
        enabled.add(path);
      }
    }
    expect(enabled, builds);
  });

  test('memória guarda posição por livro e ignora valores inválidos', () async {
    SharedPreferences.setMockInitialValues({
      EpubViewportMemory.choicesKey: '{"mode":"x","font":900,"side":10}',
    });
    final prefs = await SharedPreferences.getInstance();
    final memory = EpubViewportMemory(prefs, 'conta|livro|anexo');
    expect(memory.place, (chapter: 0, paragraph: 0, offset: 0));
    expect(memory.choices.font, 18);
    expect(memory.choices.side, 10);
    expect(memory.choices.justifyProse, isFalse);
    expect(memory.choices.animateTurns, isTrue);
    expect(memory.choices.volumeKeys, isFalse);
    expect(memory.choices.hyphenate, isFalse);
    expect(memory.choices.showClock, isFalse);
    expect(memory.choices.showChapterPage, isFalse);
    expect(memory.choices.top, 24);
    expect(memory.choices.bottom, 32);
    final EpubViewportChoices choices = (
      mode: EpubViewportMode.pages,
      font: 18.0,
      side: 10.0,
      top: 12.0,
      bottom: 40.0,
      leading: null,
      bookStyle: true,
      justifyProse: true,
      hyphenate: true,
      language: 'en-GB',
      showChapterPage: true,
      showClock: true,
      animateTurns: false,
      volumeKeys: true,
      paper: EpubViewportPaper.app,
    );
    await memory.saveChoices(choices);
    expect(memory.choices, choices);
    await memory.savePlace((chapter: 2, paragraph: 3, offset: 4));
    expect(memory.place, (chapter: 2, paragraph: 3, offset: 4));
    final other = EpubViewportMemory(prefs, 'conta|livro|outro anexo');
    expect(other.place, (chapter: 0, paragraph: 0, offset: 0));
    for (var i = 0; i < 70; i++) {
      await EpubViewportMemory(prefs, '$i').savePlace(memory.place);
    }
    final stored = prefs.getString(EpubViewportMemory.placesKey)!;
    expect((jsonDecode(stored) as Map).length, 60);
    // Neither the book nor the account can be read from the preference.
    expect(stored, isNot(contains('livro')));
  });

  testWidgets('tela cabe em 320 dp com texto 2x e sai se o motor falhar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/9');
    final messenger = tester.binding.defaultBinaryMessenger;
    final sent = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add(call);
      return null;
    });
    Future<void> reply(Map<String, Object?> message) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('message', jsonEncode(message)),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    bool? shown;
    final chosen = <EpubViewportChoices>[];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => shown = await Navigator.of(context).push(
              MaterialPageRoute<bool>(
                builder: (_) => EpubViewportPage(
                  title: 'Um título bem comprido de livro sintético',
                  book: book,
                  onChoices: chosen.add,
                  viewForTesting: (done) => _View(() => done(9)),
                ),
              ),
            ),
            child: const Text('Abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await reply({'type': 'ready', 'fonts': <String>[]});
    await reply({
      'type': 'place',
      'seq': 0,
      'chapter': 0,
      'block': 1,
      'offset': 0,
      'mode': 'pages',
      'page': 0,
      'pages': 3,
    });
    // Sides turn, the middle shows the bars.
    await reply({'type': 'tap', 'x': .9, 'y': .5});
    expect(find.byTooltip('Aparência'), findsNothing);
    expect(jsonDecode(sent.last.arguments as String), {
      'type': 'turn',
      'delta': 1,
      'animate': true,
    });
    await reply({'type': 'tap', 'x': .5, 'y': .5});
    expect(find.textContaining('página 1 de 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Aparência'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rolagem contínua'));
    await tester.pumpAndSettle();
    final appearance = find.byKey(const Key('epub-viewport-appearance-list'));
    expect(appearance, findsOneWidget);
    final scrollable = find.descendant(
      of: appearance,
      matching: find.byType(Scrollable),
    );
    expect(scrollable, findsOneWidget);
    final position = tester.state<ScrollableState>(scrollable).position;
    final start = position.pixels;
    final dark = find.text('Escuro');
    // The added controls make this sheet longer at 2x. Drag its free
    // left padding, not the sliders or switches in the middle.
    for (var i = 0; i < 40 && dark.hitTestable().evaluate().isEmpty; i++) {
      final rect = tester.getRect(appearance);
      await tester.dragFrom(
        Offset(rect.left + 8, rect.center.dy),
        const Offset(0, -160),
      );
      await tester.pumpAndSettle();
    }
    expect(position.pixels, greaterThan(start));
    expect(dark.hitTestable(), findsOneWidget);
    await tester.tap(dark.hitTestable());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(chosen.last.mode, EpubViewportMode.scroll);
    expect(chosen.last.paper, EpubViewportPaper.dark);
    // The native surface follows the paper, so no gap can show white.
    expect(
      sent.where((c) => c.method == 'paper').single.arguments,
      0xff121212.toSigned(32),
    );
    await reply({'type': 'failed', 'reason': 'boot'});
    expect(shown, isFalse);
    expect(find.text('Abrir'), findsOneWidget);
  });

  testWidgets(
    'QA volume opt-in only while ready reader is current; instant turns',
    (tester) async {
      const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/16');
      const volume = MethodChannel('com.clara.miauboxd/epub_viewport_volume');
      final messenger = tester.binding.defaultBinaryMessenger;
      final commands = <MethodCall>[];
      final sent = <Map<String, Object?>>[];
      messenger.setMockMethodCallHandler(volume, (call) async {
        commands.add(call);
        return call.method == 'arm' ? true : null;
      });
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'send') {
          sent.add(
            jsonDecode(call.arguments as String) as Map<String, Object?>,
          );
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(volume, null);
        messenger.setMockMethodCallHandler(channel, null);
      });
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => EpubViewportPage(
                    title: 'Livro',
                    book: book,
                    volumeKeysAvailable: true,
                    viewForTesting: (done) => _View(() => done(16)),
                  ),
                ),
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();
      Future<void> reply(Map<String, Object?> msg) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            MethodCall('message', jsonEncode(msg)),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      Future<void> press(int lease, int delta) async {
        await messenger.handlePlatformMessage(
          volume.name,
          volume.codec.encodeMethodCall(
            MethodCall('turn', {'lease': lease, 'delta': delta}),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      int turns() => sent.where((m) => m['type'] == 'turn').length;
      int lease() =>
          commands.lastWhere((c) => c.method == 'arm').arguments as int;
      expect(commands, isEmpty);
      await reply({'type': 'ready', 'fonts': <String>[]});
      await reply({
        'type': 'place',
        'seq': 0,
        'chapter': 0,
        'block': 1,
        'offset': 0,
        'mode': 'pages',
        'page': 0,
        'pages': 3,
      });
      expect(commands, isEmpty);
      await reply({'type': 'tap', 'x': .5, 'y': .5});
      await tester.tap(find.byTooltip('Aparência'));
      await tester.pumpAndSettle();
      Future<void> toggle(String label) async {
        await tester.scrollUntilVisible(
          find.text(label),
          80,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label).hitTestable());
        await tester.pumpAndSettle();
      }

      await toggle('Texto justificado');
      await toggle('Animação de virada');
      await toggle('Virar com botões de volume');
      expect(commands, isEmpty); // Sheet owns focus.
      Navigator.of(tester.element(find.text('Virar com botões de volume')))
          .pop();
      await tester.pumpAndSettle();
      final first = lease();
      expect(
        sent.lastWhere((m) => m['type'] == 'look')['theme'],
        containsPair('animateTurns', false),
      );
      await press(first, 1);
      expect(sent.last, {'type': 'turn', 'delta': 1, 'animate': false});
      await press(first, -1);
      expect(sent.last, {'type': 'turn', 'delta': -1, 'animate': false});
      await press(first + 500, 1);
      expect(turns(), 2);
      await tester.tap(find.byTooltip('Aparência'));
      await tester.pumpAndSettle();
      expect(commands.last.method, 'disarm');
      await press(first, 1);
      expect(turns(), 2);
      Navigator.of(tester.element(find.text('Rolagem contínua'))).pop();
      await tester.pumpAndSettle();
      expect(lease(), greaterThan(first));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(commands.last.method, 'disarm');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      final resumed = lease();
      await press(resumed, 1);
      expect(turns(), 3);
      Navigator.of(tester.element(find.byType(EpubViewportPage))).pop();
      await tester.pumpAndSettle();
      expect(commands.last.method, 'disarm');
      await press(resumed, -1);
      expect(turns(), 3);
      expect(tester.takeException(), isNull);
    },
  );

  test('salvar confere conta e anexo e fica com a posição mais nova', () async {
    SharedPreferences.setMockInitialValues({});
    final memory = EpubViewportMemory(
      await SharedPreferences.getInstance(),
      'escopo',
    );
    EpubAnchor at(int offset) => (chapter: 0, paragraph: 0, offset: offset);
    final answers = <Completer<bool>>[];
    final saver = EpubViewportSaver(memory.savePlace, () {
      answers.add(Completer());
      return answers.last.future;
    });
    final first = saver.save(at(1));
    unawaited(saver.save(at(2)));
    unawaited(saver.save(at(3)));
    answers.single.complete(true);
    await first;
    expect(answers, hasLength(1));
    expect(memory.place, at(3));

    final refused = saver.save(at(4));
    answers.last.complete(false);
    await refused;
    final failed = saver.save(at(5));
    answers.last.completeError(StateError('banco'));
    await failed;
    expect(memory.place, at(3));
    expect(await saver.flush(), isFalse);
    final again = saver.save(at(6));
    answers.last.complete(true);
    await again;
    expect(memory.place, at(6));
    expect(await saver.flush(), isTrue);
  });

  test('flush waits for a pending write and reports storage failure', () async {
    final pending = Completer<void>();
    final saver = EpubViewportSaver<int>(
      (_) => pending.future,
      () async => true,
    );
    final saving = saver.save(1);
    var closed = false;
    final flushing = saver.flush().then((result) {
      closed = true;
      return result;
    });
    await Future<void>.delayed(Duration.zero);
    expect(closed, isFalse);
    pending.completeError(StateError('armazenamento'));
    await saving;
    expect(await flushing, isFalse);
    expect(await saver.flush(), isFalse);
  });

  testWidgets('envia ao voltar só a posição confirmada e salva', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final bytes = _bytes(['<p>G😺ato é.</p>']);
    final parsed = LocalEpub.parse(bytes);
    final codec = EpubAnchorCodec(parsed);
    const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/55');
    final messenger = tester.binding.defaultBinaryMessenger;
    Map<String, Object?>? capture;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'send') {
        final sent = (jsonDecode(call.arguments as String) as Map)
            .cast<String, Object?>();
        if (sent['type'] == 'capture') capture = sent;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold(body: Text('Ficha'));
          },
        ),
      ),
    );
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    const initial = (chapter: 0, paragraph: 0, offset: 0);
    const remoteAnchor = (chapter: 0, paragraph: 0, offset: 1);
    const navigated = (chapter: 0, paragraph: 0, offset: 4);
    String pointer(EpubAnchor anchor) =>
        encodeKoSyncAnchor((bytes, parsed.spine, anchor))!;
    KoSyncPreview remote = (
      status: KoSyncPreviewStatus.found,
      pointer: pointer(remoteAnchor),
      fraction: .1,
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    var reads = 0, writes = 0, sends = 0;
    String? location;
    String? revision = 'rev0';
    final prefs = await SharedPreferences.getInstance();
    final memory = EpubViewportMemory(prefs, 'sync-fixture');
    final access = KoSyncViewportAccess(
      token: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      document: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      current: () async => true,
      active: () => true,
      fetch: () async {
        reads++;
        return remote;
      },
      resolve: (value) async =>
          resolveKoSyncAnchor((bytes, parsed.spine, value)),
      encode: (anchor) async =>
          encodeKoSyncAnchor((bytes, parsed.spine, anchor)),
      sendOnClose: (value, fraction, current, active) async {
        expect(await current(), isTrue);
        expect(active(), isTrue);
        expect(memory.matchingPlace(location, revision, codec), navigated);
        expect(value, pointer(navigated));
        sends++;
        remote = (
          status: KoSyncPreviewStatus.found,
          pointer: value,
          fraction: fraction,
          updatedAt: DateTime.utc(2026, 1, 2),
        );
        return KoSyncPushStatus.sent;
      },
    );
    bool? shown;
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(done(), isTrue);
    }

    Future<void> open() async {
      shown = null;
      final bridge = EpubViewportLegacyBridge(
        book: parsed,
        location: location,
        revision: revision,
        initial: initial,
        locationFor: (_) => 'epub-v1:0',
        markerCurrent: (expected, stamp) async =>
            expected == location && stamp == revision,
        write: (next, expected, stamp) async {
          if (expected != location || stamp != revision) return null;
          writes++;
          location = next;
          revision = 'rev$writes';
          return revision;
        },
      );
      await tester.runAsync(() async {
        unawaited(
          openEpubViewport(
            context,
            title: 'Livro',
            bytes: bytes,
            scope: 'sync-fixture',
            current: () async => true,
            changes: changes,
            bridge: bridge,
            koSync: access,
            viewForTesting: (done) => _View(() => done(55)),
          ).then((value) => shown = value),
        );
      });
      await until(() => find.byType(EpubViewportPage).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    }

    Future<void> reply(Map<String, Object?> message) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('message', jsonEncode(message)),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    Future<void> place(
      int offset, {
      int seq = 0,
      bool navigation = false,
      bool confirmed = true,
    }) => reply({
      'type': 'place',
      'seq': seq,
      'chapter': 0,
      'block': 0,
      'offset': offset,
      'mode': 'pages',
      'page': 0,
      'pages': 1,
      'navigation': navigation,
      'confirmed': confirmed,
    });
    Future<void> close({int? capturedOffset}) async {
      capture = null;
      await Navigator.of(tester.element(find.byType(EpubViewportPage)))
          .maybePop();
      if (capturedOffset != null) {
        await until(() => capture != null);
        await reply({
          'type': 'captured',
          'id': capture!['id'],
          'seq': capture!['seq'],
          'at': {'chapter': 0, 'block': 0, 'offset': capturedOffset},
        });
      }
      await tester.pumpAndSettle();
      await until(() => shown != null);
    }

    await open();
    expect(
      tester.widget<EpubViewportPage>(find.byType(EpubViewportPage)).initial,
      remoteAnchor,
    );
    await reply({'type': 'ready', 'fonts': <String>[]});
    await place(1, confirmed: false);
    await place(0, seq: 1, navigation: true);
    await close();
    expect(writes, 0);
    expect(reads, 1);
    await open();
    await reply({'type': 'ready', 'fonts': <String>[]});
    await place(1);
    await until(
      () => memory.matchingPlace(location, revision, codec) == remoteAnchor,
    );
    await place(5, navigation: true);
    await until(
      () => memory.matchingPlace(location, revision, codec) == navigated,
    );
    await close(capturedOffset: 5);
    expect(reads, 4);
    expect(writes, 2);
    expect(sends, 1);
    await open();
    expect(
      tester.widget<EpubViewportPage>(find.byType(EpubViewportPage)).initial,
      navigated,
    );
    await reply({'type': 'ready', 'fonts': <String>[]});
    await place(5);
    await close();
    expect(reads, 5);
    expect(writes, 2);
    expect(sends, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('anexo trocado não abre; falha do motor devolve a decisão', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final bytes = _bytes(['<p>Gato.</p>']);
    const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/5');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold(body: Text('Ficha'));
          },
        ),
      ),
    );
    var valid = false;
    final changes = ValueNotifier(0);
    Future<bool> open() => openEpubViewport(
      context,
      title: 'Livro',
      bytes: bytes,
      scope: 'escopo',
      current: () async => valid,
      changes: changes,
      viewForTesting: (done) => _View(() => done(5)),
    );
    expect(await tester.runAsync(open), isFalse);
    await tester.pumpAndSettle();
    expect(find.byType(EpubViewportPage), findsNothing);

    valid = true;
    // Parsing uses a real isolate, so real time and frames alternate here.
    bool? shown;
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    await tester.runAsync(() async {
      unawaited(open().then((value) => shown = value));
    });
    await until(() => find.byType(EpubViewportPage).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.byType(EpubViewportPage), findsOneWidget);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('message', '{"type":"failed","reason":"boot"}'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    await until(() => shown != null);
    expect(shown, isFalse);
    expect(find.text('Ficha'), findsOneWidget);

    Future<void> reopen() async {
      shown = null;
      valid = true;
      await tester.runAsync(() async {
        unawaited(open().then((value) => shown = value));
      });
      await until(() => find.byType(EpubViewportPage).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
    }

    Future<void> reply(Map<String, Object?> message) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('message', jsonEncode(message)),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    final prefs = await SharedPreferences.getInstance();
    Map<String, Object?> place(int offset) => {
      'type': 'place',
      'seq': 0,
      'chapter': 0,
      'block': 0,
      'offset': offset,
      'mode': 'pages',
      'page': 0,
      'pages': 1,
    };

    // Another book changed: this one stays, even with a sheet open.
    await reopen();
    await reply({'type': 'ready', 'fonts': <String>[]});
    await reply(place(1));
    final kept = prefs.getString(EpubViewportMemory.placesKey);
    expect(kept, contains('[0,0,1]'));
    changes.value++;
    await tester.pumpAndSettle();
    expect(find.byType(EpubViewportPage), findsOneWidget);
    await reply({'type': 'tap', 'x': .5, 'y': .5});
    await tester.tap(find.byTooltip('Aparência'));
    await tester.pumpAndSettle();
    // This one changed: sheet and reader close, and the caller must not open
    // anything else.
    valid = false;
    changes.value++;
    await tester.pumpAndSettle();
    await until(() => shown != null);
    expect(shown, isTrue);
    expect(find.text('Ficha'), findsOneWidget);
    expect(find.byType(EpubViewportPage), findsNothing);

    // No announcement: the refused write closes it and stores nothing.
    await reopen();
    await reply({'type': 'ready', 'fonts': <String>[]});
    await reply({'type': 'tap', 'x': .5, 'y': .5});
    await tester.tap(find.byTooltip('Aparência'));
    await tester.pumpAndSettle();
    valid = false;
    await tester.tap(find.text('Rolagem contínua'));
    await tester.pumpAndSettle();
    await until(() => shown != null);
    expect(shown, isTrue);
    expect(find.text('Ficha'), findsOneWidget);
    expect(
      find.text('Não foi possível salvar todas as alterações do leitor.'),
      findsOneWidget,
    );
    expect(prefs.getString(EpubViewportMemory.choicesKey), isNull);
    expect(prefs.getString(EpubViewportMemory.placesKey), kept);

    // A late notice after the person has left closes nothing else.
    await reopen();
    Navigator.of(tester.element(find.byType(EpubViewportPage))).pop();
    await tester.pump();
    valid = false;
    changes.value++;
    await tester.pumpAndSettle();
    expect(find.text('Ficha'), findsOneWidget);
  });

  testWidgets('posição que chega antes da tela pronta não se perde', (
    tester,
  ) async {
    const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/4');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    Future<void> reply(Map<String, Object?> message) async {
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          MethodCall('message', jsonEncode(message)),
        ),
        (_) {},
      );
      await tester.pump();
    }

    final places = <EpubAnchor>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EpubViewportPage(
          title: 'Livro',
          book: book,
          onPlace: places.add,
          viewForTesting: (done) => _View(() => done(4)),
        ),
      ),
    );
    await tester.pump();
    Map<String, Object?> place(int page) => {
      'type': 'place',
      'seq': 0,
      'chapter': 0,
      'block': 1,
      'offset': 0,
      'mode': 'pages',
      'page': page,
      'pages': 3,
    };
    await reply(place(1));
    // An invalid one that follows does not erase it.
    await reply(place(3));
    expect(places, isEmpty);
    await reply({'type': 'ready', 'fonts': <String>[]});
    expect(places, [(chapter: 0, paragraph: 1, offset: 0)]);
    await reply({'type': 'tap', 'x': .5, 'y': .5});
    expect(find.textContaining('página 2 de 3'), findsOneWidget);
  });

  test('fonte original ausente é contada; a seguinte da lista é usada', () {
    const css =
        '@font-face{font-family:Sumida;src:url(sumida.ttf)}'
        'p{font-family:Sumida,serif}';
    final bytes = _bytes(['<p>Gato.</p>', '<p>Fim.</p>'], css: css);
    final viewport = EpubViewportBook(LocalEpub.parseForViewport(bytes));
    expect(viewport.missingFonts, 1);
    expect(viewport.fontCount, 0);
    final style =
        ((jsonDecode(viewport.lookMessage(const EpubViewportLook()))
                        as Map)['styles']
                    as List)
                .single
            as Map;
    expect([style['face'], style['generic']], [null, 'serif']);
    // The current reader never sees the mark.
    expect(
      '${LocalEpub.parse(bytes).chapters.first.css}',
      isNot(contains('missing')),
    );
    // A name that the book does not declare is only a suggestion.
    final plain = _bytes(['<p>Gato.</p>'], css: 'p{font-family:Georgia,serif}');
    expect(EpubViewportBook(LocalEpub.parseForViewport(plain)).missingFonts, 0);
  });

  testWidgets('fonte não carregada é avisada na tela', (tester) async {
    const css =
        '@font-face{font-family:Sumida;src:url(s.ttf)}p{font-family:Sumida}';
    final book = EpubViewportBook(
      LocalEpub.parseForViewport(_bytes(['<p>Gato.</p>'], css: css)),
    );
    const channel = MethodChannel('com.clara.miauboxd/epub_viewport_view/6');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await tester.pumpWidget(
      MaterialApp(
        home: EpubViewportPage(
          title: 'Livro',
          book: book,
          viewForTesting: (done) => _View(() => done(6)),
        ),
      ),
    );
    await tester.pump();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('message', '{"type":"ready","fonts":[]}'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Uma fonte original do livro não foi carregada'),
      findsOneWidget,
    );
  });

  group('anexo', () {
    late Directory temp;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      temp = await Directory.systemTemp.createTemp('epub_viewport');
      messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
    });
    tearDown(() async {
      await EpubShelf.store.close();
      messenger.setMockMethodCallHandler(paths, null);
      await temp.delete(recursive: true);
    });

    testWidgets(
      'EpubShelf reopens legacy and exact places and retains choices',
      (tester) async {
        final bytes = _bytes([
          '<p>Primeiro.</p>',
          '<p>Segundo.</p>',
          '<p>Terceiro.</p>',
        ]);
        final key = (await tester.runAsync(() => EpubShelf.key('livro')))!;
        await tester.runAsync(() async {
          await EpubShelf.store.save(
            key,
            bytes,
            filename: 'a.epub',
            numberedPages: 0,
          );
          expect(
            await EpubShelf.store.updateLocation(key, 'epub-v1:1'),
            isTrue,
          );
        });
        const channel = MethodChannel(
          'com.clara.miauboxd/epub_viewport_view/79',
        );
        final sent = <Map<String, Object?>>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'send') {
            sent.add(
              jsonDecode(call.arguments as String) as Map<String, Object?>,
            );
          }
          return null;
        });
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (c) {
                context = c;
                return const Text('Ficha');
              },
            ),
          ),
        );
        final checkpoints = <int>[];
        var done = false;
        Future<void> until(bool Function() condition) async {
          for (var i = 0; i < 200 && !condition(); i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          expect(condition(), isTrue);
        }

        Future<void> open() async {
          done = false;
          sent.clear();
          await tester.runAsync(() async {
            unawaited(
              EpubShelf.open(
                context,
                bookId: 'livro',
                title: 'Livro',
                onCheckpoint: (percent) async => checkpoints.add(percent),
                viewportViewForTesting: (created) => _View(() => created(79)),
              ).then((_) => done = true),
            );
          });
          await until(
            () => find.byType(EpubViewportPage).evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();
        }

        Future<void> reply(Map<String, Object?> message) async {
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall('message', jsonEncode(message)),
            ),
            (_) {},
          );
          await tester.pump();
        }

        Map<String, Object?> place(
          int chapter,
          int offset, {
          bool navigation = false,
        }) => {
          'type': 'place',
          'seq': 0,
          'chapter': chapter,
          'block': 0,
          'offset': offset,
          'mode': 'pages',
          'page': 0,
          'pages': 1,
          'navigation': navigation,
        };
        Future<void> close() async {
          Navigator.of(tester.element(find.byType(EpubViewportPage))).pop(true);
          await tester.pumpAndSettle();
          await until(() => done);
        }

        await open();
        expect(sent.firstWhere((m) => m['type'] == 'open')['at'], {
          'chapter': 1,
          'block': 0,
          'offset': 0,
        });
        await reply({'type': 'ready', 'fonts': <String>[]});
        await reply(place(1, 0));
        expect(checkpoints, isEmpty);
        await reply(place(2, 2, navigation: true));
        await until(() => checkpoints.isNotEmpty);
        expect(checkpoints, [66]);
        expect(
          (await tester.runAsync(() => EpubShelf.store.read(key)))?.location,
          'epub-v1:2',
        );
        await reply({'type': 'tap', 'x': .5, 'y': .5});
        await tester.tap(find.byTooltip('Aparência'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Rolagem contínua'));
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.text('Rolagem contínua'))).pop();
        await tester.pumpAndSettle();
        await close();

        await open();
        expect(sent.firstWhere((m) => m['type'] == 'open')['at'], {
          'chapter': 2,
          'block': 0,
          'offset': 2,
        });
        expect(
          tester
              .widget<EpubViewportPage>(find.byType(EpubViewportPage))
              .choices
              .mode,
          EpubViewportMode.scroll,
        );
        await close();
        // Even a same-chunk write invalidates the exact marker.
        await tester.runAsync(() async {
          expect(
            await EpubShelf.store.updateLocation(key, 'epub-v1:2'),
            isTrue,
          );
        });
        await open();
        expect(sent.firstWhere((m) => m['type'] == 'open')['at'], {
          'chapter': 2,
          'block': 0,
          'offset': 0,
        });
        await reply({'type': 'ready', 'fonts': <String>[]});
        await reply({
          ...place(2, 2, navigation: true),
          'mode': 'scroll',
          'page': null,
          'pages': null,
        });
        await close();
        // ABA cannot resurrect that newly written exact marker.
        await tester.runAsync(() async {
          expect(
            await EpubShelf.store.updateLocation(key, 'epub-v1:1'),
            isTrue,
          );
          expect(
            await EpubShelf.store.updateLocation(key, 'epub-v1:2'),
            isTrue,
          );
        });
        await open();
        expect(sent.firstWhere((m) => m['type'] == 'open')['at'], {
          'chapter': 2,
          'block': 0,
          'offset': 0,
        });
        await close();
        // A later write by the old reader invalidates the private exact marker.
        await tester.runAsync(() async {
          expect(
            await EpubShelf.store.updateLocation(key, 'epub-v1:0'),
            isTrue,
          );
        });
        await open();
        expect(sent.firstWhere((m) => m['type'] == 'open')['at'], {
          'chapter': 0,
          'block': 0,
          'offset': 0,
        });
        await reply({'type': 'ready', 'fonts': <String>[]});
        // A stale open session cannot overwrite an intervening local marker.
        await tester.runAsync(() async {
          expect(
            await EpubShelf.store.updateLocation(key, 'epub-v1:1'),
            isTrue,
          );
        });
        await reply({
          ...place(2, 0, navigation: true),
          'mode': 'scroll',
          'page': null,
          'pages': null,
        });
        await until(() => done);
        await tester.pumpAndSettle();
        expect(
          (await tester.runAsync(() => EpubShelf.store.read(key)))?.location,
          'epub-v1:1',
        );
        expect(checkpoints, [66]);
        expect(tester.takeException(), isNull);

        // Only the explicit old-reader action keeps lookup/send on legacy.
        Future<void> verifyLegacy({bool useLegacyReader = false}) async {
          done = false;
          sent.clear();
          await tester.runAsync(() async {
            unawaited(
              EpubShelf.open(
                context,
                bookId: 'livro',
                title: 'Livro',
                useLegacyReader: useLegacyReader,
                viewportViewForTesting: (created) => _View(() => created(79)),
              ).then((_) => done = true),
            );
          });
          final legacy = find.byType(EpubReadingPage);
          await until(() => legacy.evaluate().isNotEmpty);
          await tester.pumpAndSettle();
          expect(find.byType(EpubViewportPage), findsNothing);
          expect(sent, isEmpty);
          final page = tester.widget<EpubReadingPage>(legacy);
          expect(page.lookupPosition, isNotNull);
          expect(page.prepareSendPosition, isNotNull);
          Navigator.of(tester.element(legacy)).pop();
          await tester.pumpAndSettle();
          await until(() => done);
        }

        await verifyLegacy(useLegacyReader: true);
        const pointer = '/body/DocFragment[3]/body/p[1]/text().0';
        const preview = (
          status: KoSyncPreviewStatus.found,
          fraction: 0.5,
          updatedAt: null,
          pointer: pointer,
        );
        final manual = KoSyncViewportManualAccess(
          preview: preview,
          current: () async => true,
          active: () => true,
          resolve: (_) async => (chapter: 2, paragraph: 0, offset: 0),
          encode: (_) async => pointer,
        );
        Future<void> openManual(bool accept) async {
          done = false;
          sent.clear();
          await tester.runAsync(() async {
            unawaited(
              EpubShelf.open(
                context,
                bookId: 'livro',
                title: 'Livro',
                requestedPosition: (koSyncDocumentId(bytes), preview),
                manualKoSyncForTesting: manual,
                viewportViewForTesting: (created) => _View(() => created(79)),
              ).then((_) => done = true),
            );
          });
          await until(
            () => find.text('Continuar de onde parou?').evaluate().isNotEmpty,
          );
          await tester.tap(
            find.text(accept ? 'Ir para a posição' : 'Ficar aqui'),
          );
          await until(
            () => find.byType(EpubViewportPage).evaluate().isNotEmpty,
          );
          await tester.pumpAndSettle();
          expect(find.byType(EpubReadingPage), findsNothing);
          final opening = sent.firstWhere((m) => m['type'] == 'open');
          expect(opening['at'], {
            'chapter': accept ? 2 : 1,
            'block': 0,
            'offset': 0,
          });
          expect(opening['confirmInitial'], accept ? true : null);
          // This session retained continuous scrolling. Model the real
          // renderer's exact initial-place acknowledgement: pages cannot
          // replace scroll, and unconfirmed anchors must never be persisted.
          expect(
            tester
                .widget<EpubViewportPage>(find.byType(EpubViewportPage))
                .choices
                .mode,
            EpubViewportMode.scroll,
          );
          await reply({'type': 'ready', 'fonts': <String>[]});
          await reply({
            ...place(accept ? 2 : 1, 0),
            'mode': 'scroll',
            'page': null,
            'pages': null,
            'confirmed': accept,
          });
          await close();
        }

        await openManual(false);
        expect(
          (await tester.runAsync(() => EpubShelf.store.read(key)))?.location,
          'epub-v1:1',
        );
        await openManual(true);
        expect(
          (await tester.runAsync(() => EpubShelf.store.read(key)))?.location,
          'epub-v1:2',
        );
        expect(tester.takeException(), isNull);
      },
    );

    test('troca de arquivo, remoção ou de conta invalida a leitura', () async {
      final bytes = _bytes(['<p>Gato.</p>']);
      final key = await EpubShelf.key('livro');
      Future<void> save() => EpubShelf.store.save(
        key,
        bytes,
        filename: 'a.epub',
        numberedPages: 0,
      );
      await save();
      Future<bool> Function() reading(String token) {
        final account = MiauCloud.localAccountRevision.value;
        return () => EpubShelf.attachmentUnchanged(
          'livro',
          storageKey: key,
          attachmentToken: token,
          accountRevision: account,
        );
      }

      Future<String> token() async =>
          (await EpubShelf.store.header(key))!.attachmentToken;
      final first = reading(await token());
      expect(await first(), isTrue);
      // The same bytes attached again are another attachment.
      await save();
      expect(await first(), isFalse);
      final second = reading(await token());
      expect(await second(), isTrue);
      MiauCloud.localAccountRevision.value++;
      expect(await second(), isFalse);
      final third = reading(await token());
      expect(await third(), isTrue);
      await EpubShelf.store.delete(key);
      expect(await third(), isFalse);
    });
  });
}

class _View extends StatefulWidget {
  const _View(this.created);
  final VoidCallback created;
  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.created());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

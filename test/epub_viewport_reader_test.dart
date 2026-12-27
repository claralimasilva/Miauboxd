import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_viewport_book.dart';
import 'package:miauboxd/epub_viewport_page.dart';
import 'package:miauboxd/epub_viewport_reader.dart';
import 'package:miauboxd/epub_viewport_route.dart';
import 'package:miauboxd/local_book_css.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:shared_preferences/shared_preferences.dart';

LocalEpub _epub(List<String> bodies) => LocalEpub.parse(_bytes(bodies));

Uint8List _bytes(List<String> bodies, {String css = ''}) {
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
    '<package><metadata/><manifest>'
        '${[for (final i in ids) '<item id="c$i" href="c$i.xhtml" media-type="application/xhtml+xml"/>'].join()}'
        '</manifest><spine>${[for (final i in ids) '<itemref idref="c$i"/>'].join()}</spine></package>',
  );
  for (final i in ids) {
    add(
      'c$i.xhtml',
      '<html><head><style>$css</style></head><body>${bodies[i]}</body></html>',
    );
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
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

  test('posição converte entre UTF-16 e pontos de código', () {
    // "Um 🐈 g": the cat is one code point and two UTF-16 units.
    final anchor = book.anchorAt(0, 1, 6)!;
    expect(anchor, (chapter: 0, paragraph: 1, offset: 5));
    expect((jsonDecode(book.goMessage(anchor)) as Map)['at'], {
      'chapter': 0,
      'block': 1,
      'offset': 6,
    });
    expect(book.anchorAt(0, 9, 0), isNull);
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
    await reply({'type': 'failed', 'reason': 'chapter'});
    expect(failures, ['chapter']);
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

  test('rota fica desligada e nenhum workflow a liga', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(epubViewportRouteAvailable, isFalse);
    for (final folder in ['.github', 'scripts', 'android-res']) {
      for (final file in Directory(folder).listSync(recursive: true)) {
        if (file is! File || file.path.endsWith('.wav')) continue;
        expect(
          utf8.decode(file.readAsBytesSync(), allowMalformed: true),
          isNot(contains('MIAU_EPUB_VIEWPORT_READER')),
          reason: file.path,
        );
      }
    }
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
    await tester.scrollUntilVisible(
      find.text('Escuro'),
      80,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Escuro'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Escuro'));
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

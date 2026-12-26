import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/epub_viewport_book.dart';
import 'package:miauboxd/epub_viewport_reader.dart';
import 'package:miauboxd/local_epub.dart';

LocalEpub _epub(List<String> bodies) {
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
    add('c$i.xhtml', '<html><body>${bodies[i]}</body></html>');
  }
  return LocalEpub.parse(ZipEncoder().encodeBytes(archive));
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

  test('protótipo continua fora do app', () {
    final names = RegExp('epub_viewport_(book|reader|view)');
    final users = [
      for (final folder in ['lib', 'android-res', 'web', 'scripts'])
        for (final file in Directory(folder).listSync(recursive: true))
          if (file is File &&
              RegExp(r'\.(dart|kt|java|mjs|js|sh|html)$').hasMatch(file.path) &&
              names.hasMatch(file.readAsStringSync()))
            file.path,
    ];
    expect(
      users.map((path) => path.split('/').last),
      unorderedEquals(['epub_viewport_book.dart', 'epub_viewport_reader.dart']),
    );
    expect(
      File('pubspec.yaml').readAsStringSync(),
      isNot(contains('viewport')),
    );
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

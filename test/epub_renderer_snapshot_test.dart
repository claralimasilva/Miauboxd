import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';

import 'local_epub_test.dart' show epub;

void main() {
  test('host snapshot comes from minimized sanitized reader blocks', () {
    final book = LocalEpub.parse(
      epub(
        firstChapter: '''
      <html><body><h1 style="font-family: serif">Título</h1>
      <script>never delivered</script><p>Texto selecionável</p></body></html>
      ''',
      ),
    );
    final bytes = Uint8List(24)..[0] = 91;
    final section = EpubReadingPage.snapshotForIsolatedRenderer(
      book,
      0,
      temporaryAssets: {'serif': (bytes: bytes, permission: 4)},
      target: (block: 1, utf16: 0),
    )!;
    expect(section.runs.map((p) => p.text), ['Título', 'Texto selecionável']);
    expect(section.runs.first.tag, 'h2');
    expect(section.faces.single.alias, 'MiauFace1');
    expect(section.target, (block: 1, utf16: 0));
    bytes[0] = 0;
    expect(section.faces.single.bytes[0], 91);
    expect(EpubReadingPage.snapshotForIsolatedRenderer(book, 0), isNull);
  });
}

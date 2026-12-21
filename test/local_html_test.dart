import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';

Uint8List encoded(String html) => Uint8List.fromList(utf8.encode(html));

void main() {
  test(
    'allowlists formatting from local markup without using external CSS',
    () {
      final chapter = LocalEpub.parseHtml(
        encoded('''
      <html><head><style>
        @import url(https://example.invalid/external.css);
        @font-face { font-family: remote; src: url(https://example.invalid/font); }
        @media all { p { color: red; } }
        body { background-color: #eee; }
        p.note { text-align: right; color: #123456; display: none; }
        p { text-align: center; }
      </style></head><body>
        <p class="note" style="font-family: Remote, serif; line-height: 900%; color: expression(foo);">Fanfic</p>
      </body></html>
    '''),
      ).chapters.single;
      expect(chapter.paragraphs, ['Fanfic']);
      expect(chapter.css.single, {
        'background-color': 0xFFEEEEEE,
        'text-align': 'right',
        'color': 0xFF123456,
        'font-family': 'serif',
        'line-height': 2.2,
      });
    },
  );

  test('reads a local AO3-style download without executing markup', () {
    final book = LocalEpub.parseAttachment((
      'a.HTM',
      encoded('''
<!doctype html><title>Conto &amp; companhia</title>
<div>Índice externo ao capítulo</div>
<div id=chapters>
  <h2>Capítulo um</h2><p>Olá&nbsp;mundo</p><p>Outro parágrafo
  <blockquote>Uma citação</blockquote>
  <ul><li>Primeiro item<li>Segundo item</ul>
  <script>segredo-script</script><iframe src="https://example.com/">segredo-frame</iframe>
  <img src="https://example.com/pixel" onerror="segredo-evento">
  <style>segredo-estilo</style><span hidden>segredo-hidden</span>
  <a href="https://example.com/other">Só o texto do link</a>
</div>'''),
    ));
    expect(book.title, 'Conto & companhia');
    final chapter = book.chapters.single;
    expect(chapter.paragraphs, [
      'Capítulo um',
      'Olá mundo',
      'Outro parágrafo',
      'Uma citação',
      'Primeiro item',
      'Segundo item',
      'Só o texto do link',
    ]);
    expect(
      chapter.blocks,
      containsAll([
        LocalEpubBlock.heading,
        LocalEpubBlock.quotation,
        LocalEpubBlock.listItem,
      ]),
    );
  });

  test('rejects oversized, invalid UTF-8, and unreadable HTML', () {
    for (final bytes in [
      Uint8List(LocalEpub.maxHtmlBytes + 1),
      Uint8List.fromList([0xff, 0xfe]),
      encoded('just text'),
      encoded('<html><script>unreadable</script></html>'),
    ]) {
      expect(
        () => LocalEpub.parseAttachment(('a.html', bytes)),
        throwsFormatException,
      );
    }
  });
}

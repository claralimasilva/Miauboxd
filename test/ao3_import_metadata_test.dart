import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/ao3_import_metadata.dart';
import 'package:miauboxd/local_epub.dart';

Ao3ImportMetadata? metadata(String source) =>
    Ao3ImportMetadata.tryParse(Uint8List.fromList(utf8.encode(source)));

String export({
  String url = 'https://archiveofourown.org/works/42',
  String byline = '<a rel="author">Orphan_Account</a>',
  String extra = '',
}) =>
    '''
<!doctype html>
<html><head><script>unsafe()</script></head><body>
<div id="preface">
<p class="message"><b>Fictitious disclaimer.</b><br />
Posted originally on the <a href="https://archiveofourown.org/">Archive of Our Own</a> at <a href="$url">source</a>.</p>
$extra
<div class="meta">
<h1>Uma &amp; Outra</h1>
<div class="byline">by $byline</div>
<dl class="tags">
<dt>Fandom:</dt><dd><a>Fandom Um</a></dd>
<dt>Characters:</dt><dd><a>Personagem Teste</a></dd>
<dt>Additional Tags:</dt><dd><a>Amizade</a>, <a>amizade</a></dd>
<dt>Rating:</dt><dd><a>General Audiences</a></dd>
<dt>Archive Warning:</dt><dd><a>No Archive Warnings Apply</a></dd>
</dl><p>Summary</p><blockquote class="userstuff"><p>Sinopse fictícia.</p></blockquote></div></div>
<div id="chapters"><div class="chapter"><div class="meta"><h2>Capítulo 1</h2></div>
<p><a href="https://archiveofourown.org/works/99">other work</a>.</p></div></div>
</body></html>
''';

void main() {
  test(
    'exposes verified file metadata through the reader attachment parser',
    () {
      final bytes = Uint8List.fromList(utf8.encode(export()));
      final book = LocalEpub.parseAttachment(('fanfic.html', bytes));
      expect(book.metadata.title, 'Uma & Outra');
      expect(book.metadata.author, 'Orphan_Account');
      expect(book.metadata.synopsis, 'Sinopse fictícia.');
      expect(
        book.metadata.ao3WorkUrl.toString(),
        'https://archiveofourown.org/works/42',
      );
      expect(book.chapters.single.paragraphs.join(' '), contains('other work'));
    },
  );

  test('extracts prefatory AO3 identity and bounded structured metadata', () {
    final result = metadata(export())!;
    expect(result.workId, 42);
    expect(result.workUrl.toString(), 'https://archiveofourown.org/works/42');
    expect(result.title, 'Uma & Outra');
    expect(result.authors, ['Orphan_Account']);
    expect(result.fandoms, ['Fandom Um']);
    expect(result.tags, ['Personagem Teste', 'Amizade']);
    expect(result.characters, ['Personagem Teste']);
    expect(result.summary, 'Sinopse fictícia.');
    expect(result.ratings, ['General Audiences']);
    expect(result.warnings, ['No Archive Warnings Apply']);
    expect(result.chapterHeadings, ['Capítulo 1']);
    expect(metadata(export(byline: 'Anonymous'))?.authors, ['Anonymous']);
  });

  test('does not infer identity from arbitrary or ambiguous links', () {
    expect(
      metadata('<a href="https://archiveofourown.org/works/42">X</a>'),
      isNull,
    );
    for (final link in [
      'https://archiveofourown.org.example.org/works/42',
      'https://user@archiveofourown.org/works/42',
      'https://archiveofourown.org/works/0',
      'https://archiveofourown.org/downloads/42/title.html',
    ]) {
      expect(metadata(export(url: link)), isNull);
    }
    expect(
      metadata(
        export(
          extra: '<p>Posted originally on the Archive of Our Own at <a href="https://archiveofourown.org/works/123">X</a>.</p>',
        ),
      ),
      isNull,
    );
  });

  test('rejects malformed UTF-8 and oversized files', () {
    expect(
      Ao3ImportMetadata.tryParse(Uint8List.fromList([0xC0, 0xFF])),
      isNull,
    );
    expect(
      Ao3ImportMetadata.tryParse(Uint8List(Ao3ImportMetadata.maxFileBytes + 1)),
      isNull,
    );
  });
}

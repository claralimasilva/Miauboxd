// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_epub_test.dart' show epub;

void main() {
  test('maps inline text through normalization and rejects unsafe paths', () {
    final bytes = epub(
      firstChapter:
          '<html><body><h2>Título</h2>'
          '<p>Oi   <em>🌙mar</em></p><p hidden="">segredo</p></body></html>',
    );
    final book = LocalEpub.parse(bytes);
    EpubAnchor? locate(String path) =>
        resolveKoSyncAnchor((bytes, book.spine, path));
    const root = '/body/DocFragment[1]/body';
    expect(locate('$root/p[1]/em/text()[1].1'), (
      chapter: 0,
      paragraph: 1,
      offset: 4,
    ));
    expect(locate('$root/p[2]/text().1'), isNull);
    expect(locate('$root/p[1]/em/text().999'), isNull);
    expect(locate('$root/../text().0'), isNull);
    expect(locate('/body/DocFragment[3]/body/p/text().0'), isNull);
  });

  test('image-only pages do not shift subsequent fragments', () {
    final bytes = epub(
      firstChapter: '<html><body><img src="a"/></body></html>',
    );
    final book = LocalEpub.parse(bytes);
    expect(book.chapters, hasLength(1));
    expect(
      resolveKoSyncAnchor((
        bytes,
        book.spine,
        '/body/DocFragment[2]/body/p/text().3',
      )),
      (chapter: 0, paragraph: 0, offset: 3),
    );
  });

  for (final accept in [false, true]) {
    testWidgets('KOSync only changes position after consent ($accept)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final bytes = epub();
      final book = LocalEpub.parse(bytes);
      final writes = <(String, int?)>[];
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Leitura',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (location, percent) async {
              writes.add((location, percent));
            },
            lookupPosition: () async {
              calls++;
              return (
                anchor: resolveKoSyncAnchor((
                  bytes,
                  book.spine,
                  '/body/DocFragment[2]/body/p/text().2',
                )),
                fraction: .72,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('72,0%'), findsOneWidget);
      expect(writes, isEmpty);
      await tester.tap(find.text(accept ? 'Ir para a posição' : 'Ficar aqui'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      if (accept) {
        expect(writes, [('epub-v1:1', null)]);
        expect(find.text('Segunda parte'), findsOneWidget);
      } else {
        expect(writes, isEmpty);
      }
    });
  }
}

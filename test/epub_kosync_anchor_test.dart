import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_epub_test.dart' show epub;

void main() {
  test('encodes old and new KOReader paths with exact round trip', () {
    final bytes = epub(
      firstChapter:
          '<html><body><h2>Título</h2>'
          '<p>Oi   <em>🌙mar</em></p><p hidden="">segredo</p>'
          '<p>Fim</p></body></html>',
    );
    final book = LocalEpub.parse(bytes);
    const target = (chapter: 0, paragraph: 1, offset: 4);
    const expected =
        '/body[1]/DocFragment[1]/body[1]/p[1]/em[1]/text()[1].1';
    expect(encodeKoSyncAnchor((bytes, book.spine, target)), expected);
    expect(resolveKoSyncAnchor((bytes, book.spine, expected)), target);
    expect(
      resolveKoSyncAnchor((bytes, book.spine,
          '/body/DocFragment[1]/body/p[1]/em/text().1')),
      target,
    );
    expect(
      resolveKoSyncAnchor((bytes, book.spine,
          '/body[2]/DocFragment[1]/body[1]/p[1]/em[1]/text()[1].1')),
      isNull,
    );
    expect(
      encodeKoSyncAnchor((bytes, book.spine,
          (chapter: 0, paragraph: 1, offset: 1000))),
      isNull,
    );
  });

  test('encoder respects unreadable spine occurrence and rejects ambiguity', () {
    final bytes = epub(
      firstChapter: '<html><body><img src="a"/></body></html>',
    );
    final book = LocalEpub.parse(bytes);
    const target = (chapter: 0, paragraph: 0, offset: 3);
    final pointer = encodeKoSyncAnchor((bytes, book.spine, target));
    expect(pointer, startsWith('/body[1]/DocFragment[2]/body[1]/'));
    expect(resolveKoSyncAnchor((bytes, book.spine, pointer!)), target);
    expect(encodeKoSyncAnchor((bytes, [...book.spine, book.spine.last], target)),
        isNull);
  });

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
  testWidgets('KOSync ignores results after real vertical reading scroll', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(350, 430));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final book = LocalEpub.parse(
      epub(
        firstChapter:
            '<html><body><p>${List.filled(160, 'palavra').join(' ')}</p></body></html>',
      ),
    );
    final pending = Completer<KoSyncDestination?>();
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (_, _) async {},
          lookupPosition: () => pending.future,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final body = find.byKey(const PageStorageKey('epub-text-0'));
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first,
        )
        .position;
    await tester.drag(body, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(scroll.pixels, greaterThan(0));
    pending.complete((
      anchor: (chapter: 1, paragraph: 0, offset: 2),
      fraction: .72,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Continuar de onde parou?'), findsNothing);
    expect(scroll.pixels, greaterThan(0));
  });

  testWidgets('KOSync CTA cannot move after the reader context changes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var current = true;
    final writes = <String>[];
    final book = LocalEpub.parse(epub());
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (location, _) async => writes.add(location),
          positionStillValid: () => current,
          lookupPosition: () async =>
              (anchor: (chapter: 1, paragraph: 0, offset: 2), fraction: .72),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ir para a posição'), findsOneWidget);
    current = false;
    await tester.tap(find.text('Ir para a posição'));
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('Segunda parte'), findsNothing);
  });
}

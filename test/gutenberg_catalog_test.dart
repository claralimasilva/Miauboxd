// ignore_for_file: deprecated_member_use
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/gutenberg_catalog.dart';
import 'package:miauboxd/gutenberg_catalog_widgets.dart';
import 'package:miauboxd/gutenberg_catalog_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:miauboxd/library.dart';

const csv =
    'Text#,Type,Issued,Title,Language,Authors,Subjects,LoCC,Bookshelves\r\n'
    '21,Text,2020-01-01,"Maré, volume I",pt,"Silva, Ana",,,\r\n'
    '22,Text,2020-01-02,"Maré, volume I",en,"Luz, José",,,\r\n'
    '23,Sound,2020-01-03,Maré em áudio,pt,,,,\r\n'
    '../23,Text,2020-01-03,Maré inválida,pt,,,,\r\n';

Uint8List bytes(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  setUp(() {
    sqfliteFfiInit();
    GutenbergLocalCatalog.store = GutenbergCatalogStore(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
  });
  tearDown(() async {
    await GutenbergLocalCatalog.clear();
    await GutenbergLocalCatalog.store.close();
  });

  test('catalog persists across reload and can be cleared', () async {
    final raw = bytes(csv);
    final catalog = GutenbergLocalCatalog.parse(raw);
    await GutenbergLocalCatalog.install(raw, catalog);
    GutenbergLocalCatalog.installed = null;
    await GutenbergLocalCatalog.restore();
    expect(GutenbergLocalCatalog.installed?.length, 2);
    await GutenbergLocalCatalog.clear();
    await GutenbergLocalCatalog.restore();
    expect(GutenbergLocalCatalog.installed, isNull);
  });

  test(
    'metadata download is one bounded official GET and no redirects',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.method, 'GET');
        expect(request.url, gutenbergCatalogDownload);
        expect(request.body, isEmpty);
        expect(request.followRedirects, false);
        return http.Response.bytes(bytes(csv), 200);
      });
      expect(await GutenbergCatalogDownload(client).fetch(), bytes(csv));
      expect(calls, 1);
      final invalid = MockClient((_) async => http.Response('moved', 302));
      await expectLater(
        GutenbergCatalogDownload(invalid).fetch(),
        throwsFormatException,
      );
    },
  );
  test(
    'reads official CSV shape, retaining separate textual editions only',
    () {
      final shelf = GutenbergLocalCatalog.parse(bytes(csv));
      final books = shelf.search('mare volume i');
      expect(books.map((b) => b.id), ['gutenberg:21', 'gutenberg:22']);
      expect(books.map((b) => b.bookLanguage), ['pt', 'en']);
      expect(shelf.search('mare jose').single.id, 'gutenberg:22');
      expect(
        gutenbergEditionPage(books.first.id).toString(),
        'https://www.gutenberg.org/ebooks/21',
      );
      expect(
        gutenbergEditionCover(books.first.id).toString(),
        'https://www.gutenberg.org/cache/epub/21/pg21.cover.medium.jpg',
      );
      expect(books.map((b) => b.poster), [
        'https://www.gutenberg.org/cache/epub/21/pg21.cover.medium.jpg',
        'https://www.gutenberg.org/cache/epub/22/pg22.cover.medium.jpg',
      ]);
      expect(gutenbergEditionPage('gutenberg:21/epub'), isNull);
      expect(gutenbergEditionCover('gutenberg:21/epub'), isNull);
      expect(shelf.search('mare invalida'), isEmpty);
      expect(
        () => GutenbergLocalCatalog.parse(bytes('Title,ID\nExample,1')),
        throwsFormatException,
      );
    },
  );

  test('installed subscription matches exact books only', () {
    final shelf = GutenbergLocalCatalog.parse(bytes(csv));
    MediaEntry book(String title, String author, {String language = 'pt'}) =>
        MediaEntry(
          id: 'local-book',
          title: title,
          kind: MediaKind.book,
          bookAuthor: author,
          bookLanguage: language,
        );
    expect(shelf.containsWork(shelf.search('mare volume i').first), isTrue);
    expect(shelf.containsWork(book('Maré, volume I', 'Ana Silva')), isTrue);
    expect(shelf.containsWork(book('Maré, volume I', 'Silva, Ana')), isTrue);
    expect(
      shelf.containsWork(book('Maré, volume I', 'Ana Silva', language: 'en')),
      isFalse,
    );
    expect(shelf.containsWork(book('Maré, volume II', 'Ana Silva')), isFalse);
    expect(shelf.containsWork(book('Maré, volume I', '')), isFalse);
    expect(shelf.containsWork(book('Maré, volume I', 'Outro autor')), isFalse);
    expect(
      shelf.containsWork(
        MediaEntry(
          id: 'gutenberg:99',
          title: 'Maré, volume I',
          kind: MediaKind.book,
          bookAuthor: 'Ana Silva',
        ),
      ),
      isFalse,
    );
    expect(
      shelf.containsWork(
        MediaEntry(
          id: 'gutenberg:21',
          title: 'Maré, volume I',
          kind: MediaKind.book,
          bookFanfic: true,
        ),
      ),
      isFalse,
    );
    expect(
      shelf.containsWork(
        MediaEntry(
          id: 'gutenberg:21',
          title: 'Maré, volume I',
          kind: MediaKind.film,
        ),
      ),
      isFalse,
    );
  });

  test(
    'normal book search includes local Gutenberg without a Gutenberg request',
    () async {
      GutenbergLocalCatalog.installed = GutenbergLocalCatalog.parse(bytes(csv));
      final calls = <Uri>[];
      final client = MockClient((request) async {
        calls.add(request.url);
        return http.Response('{}', 200);
      });
      final catalog = Catalog(client, books: BookCatalog(client));
      final results = await catalog.search(MediaKind.book, 'maré volume i');
      expect(results.map((b) => b.id), ['gutenberg:21', 'gutenberg:22']);
      expect(calls, isNotEmpty);
      expect(calls.any((url) => url.host.endsWith('gutenberg.org')), isFalse);
      final beforeDetails = calls.length;
      expect(await catalog.details(results.first), same(results.first));
      expect(calls.length, beforeDetails);
    },
  );

  testWidgets('user explicitly loads metadata before a book search', (
    tester,
  ) async {
    var picks = 0;
    var changed = 0;
    await tester.runAsync(GutenbergLocalCatalog.restore);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GutenbergCatalogControl(
            onChanged: () => changed++,
            pick: () async {
              picks++;
              return bytes(csv);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(picks, 0);
    await tester.tap(find.text('Catálogo Project Gutenberg'));
    await tester.pumpAndSettle();
    expect(find.text('Carregar CSV do catálogo'), findsNothing);
    await tester.tap(find.text('Opções de CSV'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Carregar CSV do catálogo'));
      for (var i = 0; i < 100 && changed == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(picks, 1);
    expect(changed, 1);
    expect(find.text('2 edições disponíveis neste aparelho.'), findsOneWidget);
  });

  testWidgets(
    'Discover CTA disappears after install and settings retain management',
    (tester) async {
      var changed = 0;
      await tester.runAsync(GutenbergLocalCatalog.restore);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                GutenbergCatalogControl(
                  hideWhenInstalled: true,
                  onChanged: () => changed++,
                  pick: () async => bytes(csv),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Catálogo Project Gutenberg'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Opções de CSV'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Carregar CSV do catálogo'));
        for (var i = 0; i < 100 && changed == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(changed, 1);
      expect(find.text('Catálogo Project Gutenberg'), findsNothing);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GutenbergCatalogControl(onChanged: () => changed++),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('2 edições disponíveis neste aparelho.'),
        findsOneWidget,
      );
      if (find.text('Atualizar catálogo').evaluate().isEmpty) {
        await tester.tap(find.text('Catálogo Project Gutenberg'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Atualizar catálogo'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('Limpar catálogo local'));
        for (var i = 0; i < 100 && changed == 1; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(changed, 2);
      expect(GutenbergLocalCatalog.installed, isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GutenbergCatalogControl(
              hideWhenInstalled: true,
              onChanged: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Catálogo Project Gutenberg'), findsOneWidget);
    },
  );
}

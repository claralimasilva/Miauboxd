import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'Perfil repairs missing public book covers from catalog settings',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final book = MediaEntry(
        id: 'isbn:9780140328721',
        title: 'Livro de exemplo',
        kind: MediaKind.book,
        status: MediaStatus.completed,
        bookIsbn: '9780140328721',
        bookAuthor: 'Autora',
        total: 220,
        progress: 220,
        review: 'Uma avaliação existente',
        bookImportDetails: {'privateNotes': 'Uma nota privada'},
      );
      final existing = MediaEntry(
        id: 'existing',
        title: 'Já tem capa',
        kind: MediaKind.book,
        poster: 'https://example.com/existing.png',
      );
      final fanfic = MediaEntry(
        id: 'private',
        title: 'Fanfic privada',
        kind: MediaKind.book,
        bookFanfic: true,
      );
      var requests = 0;
      final catalog = BookCatalog(
        MockClient((request) async {
          requests++;
          expect(request.url.queryParameters['q'], 'isbn:9780140328721');
          expect(request.url.toString(), isNot(contains('privada')));
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'items': [
                  {
                    'id': 'matching',
                    'volumeInfo': {
                      'title': 'Livro de exemplo',
                      'industryIdentifiers': [
                        {'type': 'ISBN_13', 'identifier': '9780140328721'},
                      ],
                      'imageLinks': {
                        'thumbnail': 'https://books.google.com/books/content?id=matching',
                      },
                    },
                  },
                ],
              }),
            ),
            200,
          );
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryScreen(
            prefs: prefs,
            initialTab: 3,
            initialEntries: [book, existing, fanfic],
            bookCoverCatalog: catalog,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, 0);
      await tester.tap(find.byTooltip('Ajustes'));
      await tester.pumpAndSettle();
      expect(find.text('Buscar capas de livros'), findsNothing);
      await tester.tap(find.byTooltip('Voltar'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, 'Perfil'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ajustes'));
      await tester.pumpAndSettle();
      final catalogSettings = find.widgetWithText(
        ExpansionTile,
        'Catálogo e disponibilidade',
      );
      await tester.scrollUntilVisible(catalogSettings, 150);
      await tester.tap(catalogSettings);
      await tester.pumpAndSettle();
      final repair = find.text('Buscar capas de livros');
      await tester.scrollUntilVisible(repair, 150);
      expect(repair, findsOneWidget);
      await tester.tap(repair);
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(find.textContaining('1 de 1 capas preenchidas'), findsOneWidget);
      final entries = decodeLibrary(prefs.getString('library_v1')!);
      expect(entries.map((item) => item.id), [book.id, existing.id, fanfic.id]);
      expect(entries.first.toJson(), {
        ...book.toJson(),
        'poster': 'https://books.google.com/books/content?id=matching',
      });
      expect(entries[1].toJson(), existing.toJson());
      expect(entries[2].toJson(), fanfic.toJson());
    },
  );
}

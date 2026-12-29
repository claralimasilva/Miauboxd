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
      final retryBook = MediaEntry(
        id: 'retry-book',
        title: 'A Maré',
        kind: MediaKind.book,
        bookAuthor: 'Ana Silva',
        bookLanguage: 'pt',
      );
      final copies = [
        for (var i = 0; i < 4; i++)
          MediaEntry.fromJson({...book.toJson(), 'id': 'copy-$i'}),
      ];
      final originalEntries = [book, existing, fanfic, retryBook, ...copies];
      for (final entry in originalEntries) {
        entry.ensureIncarnationId();
      }
      final originalIncarnations = {
        for (final entry in originalEntries) entry.id: entry.incarnationId!,
      };
      expect(
        originalIncarnations.values.toSet(),
        hasLength(originalEntries.length),
      );
      var requests = 0;
      var allowRetry = false;
      final catalog = BookCatalog(
        MockClient((request) async {
          requests++;
          if (request.url.host == 'itunes.apple.com') {
            expect(request.url.queryParameters['country'], 'br');
            return http.Response('{"resultCount":0,"results":[]}', 200);
          }
          if (request.url.host == 'openlibrary.org') {
            return http.Response('{"docs":[]}', 200);
          }
          if (request.url.queryParameters['q'] == 'A Maré Ana Silva') {
            return allowRetry
                ? http.Response.bytes(
                    utf8.encode(
                      jsonEncode({
                        'items': [
                          {
                            'id': 'retry',
                            'volumeInfo': {
                              'title': 'A Maré',
                              'authors': ['Ana Silva'],
                              'language': 'pt',
                              'imageLinks': {
                                'thumbnail': 'https://books.google.com/books/content?id=retry',
                              },
                            },
                          },
                        ],
                      }),
                    ),
                    200,
                  )
                : http.Response('{}', 429);
          }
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
            initialEntries: originalEntries,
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
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(requests, 4);
      expect(find.textContaining('Consultas pendentes: 1'), findsOneWidget);
      final notices =
          jsonDecode(prefs.getString('book_cover_review_local_v1')!) as Map;
      expect(notices['reviews'], isEmpty);
      expect(notices['updated'], hasLength(5));
      expect(find.textContaining('5 de 6 capas preenchidas'), findsNothing);
      allowRetry = true;
      // The retry is automatic; no second user tap.
      await tester.pump(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(requests, 6);
      final entries = decodeLibrary(prefs.getString('library_v1')!);
      expect({
        for (final entry in entries) entry.id: entry.incarnationId,
      }, originalIncarnations);
      expect(entries.map((item) => item.id), [
        book.id,
        existing.id,
        fanfic.id,
        retryBook.id,
        ...copies.map((item) => item.id),
      ]);
      expect(entries.first.toJson(), {
        ...book.toJson(),
        'poster': 'https://books.google.com/books/content?id=matching',
      });
      expect(entries[1].toJson(), existing.toJson());
      expect(entries[2].toJson(), fanfic.toJson());
      for (var i = 0; i < copies.length; i++) {
        expect(entries[i + 4].toJson(), {
          ...copies[i].toJson(),
          'poster': 'https://books.google.com/books/content?id=matching',
        });
      }
      expect(entries[3].toJson(), {
        ...retryBook.toJson(),
        'poster': 'https://books.google.com/books/content?id=retry',
      });
    },
  );
}

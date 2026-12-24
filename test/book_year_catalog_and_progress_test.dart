import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/cover_repair_notification.dart';
import 'package:miauboxd/gutenberg_catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('boxd-descobrir-correspondencia-catalogo', () {
    test('Discover query "coração de aço" and edit query "Coração de Aço - Livro 1" recover equivalent BAU PT-BR editions without extra calls', () async {
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add('${request.url.host}${request.url.path}');
        switch (request.url.host) {
          case 'www.googleapis.com':
            return _json({
              'items': [
                {
                  'id': 'steelheart-en',
                  'volumeInfo': {
                    'title': 'Steelheart',
                    'authors': ['Brandon Sanderson'],
                    'language': 'en',
                    'publishedDate': '2013',
                    'imageLinks': {
                      'thumbnail': 'https://books.google.com/books/content?id=steelheart',
                    },
                  },
                },
                {
                  'id': 'ternura',
                  'volumeInfo': {
                    'title': 'Ternura de Coração de Aço',
                    'authors': ['Outra Autora'],
                    'language': 'pt',
                    'publishedDate': '2020',
                    'imageLinks': {
                      'thumbnail':
                          'https://books.google.com/books/content?id=ternura',
                    },
                  },
                },
              ],
            });
          case 'openlibrary.org':
            return _json({'docs': []});
          case 'itunes.apple.com':
            return _json({'results': []});
          case 'meta.kafka.com.br':
            return _json({
              'results': [
                {
                  'work': {
                    'year': 2013,
                    'credits': [
                      {'role': 'A01', 'name': 'Brandon Sanderson'},
                    ],
                  },
                  'editions': [
                    {
                      'title': 'Coração de Aço',
                      'isbn': '9788576573463',
                      'language': 'por',
                      'year': 2016,
                      'publisher': {'name': 'Aleph'},
                      'images': [
                        {
                          'url': 'https://public.kafka.com.br/covers/9788576573463.jpg',
                        },
                      ],
                    },
                  ],
                },
                {
                  'work': {
                    'credits': [
                      {'role': 'A01', 'name': 'Diana Palmer'},
                    ],
                  },
                  'editions': [
                    {
                      'title': 'Coração de Aço',
                      'isbn': '9788595084445',
                      'language': 'por',
                      'year': 2019,
                      'publisher': {'name': 'HarperCollins'},
                      'images': [
                        {
                          'url': 'https://public.kafka.com.br/covers/9788595084445.jpg',
                        },
                      ],
                    },
                  ],
                },
              ],
            });
          default:
            return _json({});
        }
      });
      final catalog = Catalog(client);
      final discoverResults = await catalog.popular(
        MediaKind.book,
        query: 'coração de aço',
      );
      final callsAfterDiscover = requests.length;
      final editResults = await catalog.search(
        MediaKind.book,
        'Coração de Aço - Livro 1',
      );

      // Both paths recover the exact PT-BR BAU homonyms and prioritize them.
      expect(
        discoverResults.take(2).map((entry) => entry.bookAuthor).toList(),
        ['Brandon Sanderson', 'Diana Palmer'],
      );
      expect(discoverResults.first.releaseYear, '2013');
      expect(discoverResults.first.bookEditionYear, '2016');
      expect(discoverResults.first.bookPublisher, 'Aleph');

      // Same normalized base title shares the cache: zero extra HTTP calls.
      expect(requests.length, callsAfterDiscover);
      expect(
        editResults.map((entry) => entry.id).toList(),
        discoverResults.map((entry) => entry.id).toList(),
      );
    });

    test(
      'non-Portuguese exact title with cover does not trigger extra BAU call',
      () async {
        final hosts = <String>[];
        final books = BookCatalog(
          MockClient((request) async {
            hosts.add(request.url.host);
            return _json({
              'items': [
                {
                  'id': 'dune-1',
                  'volumeInfo': {
                    'title': 'Dune',
                    'authors': ['Frank Herbert'],
                    'language': 'en',
                    'publishedDate': '1965',
                    'imageLinks': {
                      'thumbnail':
                          'https://books.google.com/books/content?id=dune',
                    },
                  },
                },
              ],
            });
          }),
          specializedSources: true,
        );
        final rows = await books.search('Dune');
        expect(rows.single.title, 'Dune');
        expect(hosts, ['www.googleapis.com']);
      },
    );
  });

  group('boxd-capas-ano-publicacao', () {
    test('ranks exact year first while preserving unknown and divergent years clearly', () {
      final undated = MediaEntry(
        id: 'u',
        title: 'Coração de Aço',
        kind: MediaKind.book,
        bookAuthor: 'Brandon Sanderson',
      );
      final wrongYear = MediaEntry(
        id: 'w',
        title: 'Coração de Aço',
        kind: MediaKind.book,
        bookAuthor: 'Diana Palmer',
        releaseYear: '2019',
      );
      final exactEdition = MediaEntry(
        id: 'e',
        title: 'Coração de Aço',
        kind: MediaKind.book,
        bookAuthor: 'Brandon Sanderson',
        releaseYear: '2013',
        bookEditionYear: '2016',
      );
      final exactWork = MediaEntry(
        id: 'exact',
        title: 'Coração de Aço',
        kind: MediaKind.book,
        bookAuthor: 'Brandon Sanderson',
        releaseYear: '2016',
      );

      final ranked = rankBookMatchCandidates(
        [wrongYear, undated, exactEdition, exactWork],
        title: 'Coração de Aço',
        year: '2016',
      );
      expect(ranked.map((e) => e.id).toList(), ['exact', 'e', 'u', 'w']);
      expect(bookYearMatchNote(exactWork, '2016'), isNull);
      expect(bookYearMatchNote(exactEdition, '2016'), isNull);
      expect(bookYearMatchNote(undated, '2016'), 'Ano desconhecido');
      expect(bookYearMatchNote(wrongYear, '2016'), 'Ano diferente');
    });

    testWidgets(
      'CatalogScreen book match mode allows optional author/year filters and shows work/edition years at 320 dp 2x',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 2200);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        GutenbergLocalCatalog.installed = GutenbergLocalCatalog.parse(
          Uint8List.fromList(
            utf8.encode(
              'Text#,Type,Issued,Title,Language,Authors,Subjects,LoCC,Bookshelves\n'
              '1,Text,2020-01-01,Placeholder,en,Unknown,,,\n',
            ),
          ),
        );
        addTearDown(() => GutenbergLocalCatalog.installed = null);

        final client = MockClient((request) async {
          if (request.url.host == 'www.googleapis.com') {
            return _json({
              'items': [
                {
                  'id': 'palmer',
                  'volumeInfo': {
                    'title': 'Coração de Aço',
                    'authors': ['Diana Palmer'],
                    'publisher': 'HarperCollins',
                    'publishedDate': '2019',
                    'language': 'pt',
                  },
                },
                {
                  'id': 'undated',
                  'volumeInfo': {
                    'title': 'Coração de Aço',
                    'authors': ['Autor Sem Data'],
                    'language': 'pt',
                  },
                },
                {
                  'id': 'sanderson',
                  'volumeInfo': {
                    'title': 'Coração de Aço',
                    'authors': ['Brandon Sanderson'],
                    'publisher': 'Aleph',
                    'publishedDate': '2016',
                    'language': 'pt',
                    'imageLinks': {
                      'thumbnail':
                          'https://books.google.com/books/content?id=s2016',
                    },
                  },
                },
              ],
            });
          }
          if (request.url.host == 'openlibrary.org') return _json({'docs': []});
          if (request.url.host == 'itunes.apple.com') {
            return _json({'results': []});
          }
          return _json({'results': []});
        });

        await http.runWithClient(() async {
          await tester.pumpWidget(
            MaterialApp(
              home: Builder(
                builder: (context) => Scaffold(
                  body: FilledButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const Dialog(
                        insetPadding: EdgeInsets.zero,
                        child: SizedBox(
                          width: 320,
                          height: 2100,
                          child: CatalogScreen(
                            embedded: true,
                            kind: MediaKind.book,
                            query: 'Coração de Aço',
                            matchMode: true,
                            deferDetails: true,
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Abrir busca'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Abrir busca'));
          await tester.pump();
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }
          expect(
            find.byKey(const ValueKey('book-match-author-filter')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('book-match-year-filter')),
            findsOneWidget,
          );

          // The optional fields are disabled until explicitly selected.
          final yearToggle = find.byKey(
            const ValueKey('book-match-year-toggle'),
          );
          expect(tester.widget<FilterChip>(yearToggle).selected, isFalse);
          expect(find.textContaining('Ano desconhecido'), findsNothing);
          expect(find.textContaining('Ano diferente'), findsNothing);

          // Leave author disabled and explicitly opt in to the year filter.
          await tester.enterText(
            find.byKey(const ValueKey('book-match-year-filter')),
            '2016',
          );
          await tester.ensureVisible(yearToggle);
          await tester.tap(yearToggle);
          await tester.pump();
          expect(tester.widget<FilterChip>(yearToggle).selected, isTrue);
          await tester.ensureVisible(find.text('Pesquisar'));
          await tester.tap(find.text('Pesquisar'));
          await tester.pump();
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 200));
          }

          // Exact 2016 edition appears first; undated & 2019 remain visible with labels.
          final sanderson = tester.getRect(
            find.descendant(
              of: find.byType(ListTile),
              matching: find.textContaining('Brandon Sanderson'),
            ),
          );
          final undated = tester.getRect(
            find.textContaining('Ano desconhecido'),
          );
          final palmer = tester.getRect(find.textContaining('Ano diferente'));
          expect(sanderson.top, lessThan(undated.top));
          expect(undated.top, lessThan(palmer.top));
          expect(tester.takeException(), isNull);
        }, () => client);
      },
    );
  });

  group('boxd-capas-progresso', () {
    test('throttles progress updates, cancels on finish, and sends aggregated summary', () async {
      var now = DateTime.utc(2026, 12, 23, 18, 0, 0);
      final calls = <(String, Map<String, Object?>?)>[];
      final notifier = CoverRepairNotification(
        enabled: true,
        now: () => now,
        minUpdateInterval: const Duration(seconds: 2),
        invoke: (method, [args]) async {
          calls.add((method, args));
          return true;
        },
      );

      await notifier.updateProgress(done: 0, total: 10, force: true);
      // Immediate duplicate or rapid update within 2s is throttled.
      now = now.add(const Duration(milliseconds: 500));
      await notifier.updateProgress(done: 1, total: 10);
      expect(calls.length, 1);

      // After 2s, update goes through.
      now = now.add(const Duration(seconds: 2));
      await notifier.updateProgress(done: 5, total: 10);
      expect(calls.length, 2);
      expect(calls.last.$1, 'showCoverProgress');
      expect(calls.last.$2, {'done': 5, 'total': 10});

      // Duplicate (5, 10) after another 3s is deduplicated.
      now = now.add(const Duration(seconds: 3));
      await notifier.updateProgress(done: 5, total: 10);
      expect(calls.length, 2);

      // Finish cancels progress and sends aggregated summary.
      await notifier.finish(
        updated: 3,
        ambiguous: 1,
        unrecognized: 1,
        failed: 0,
        canceled: false,
      );
      expect(calls.length, 3);
      expect(calls.last.$1, 'finishCoverProgress');
      expect(
        calls.last.$2?['summary'],
        '3 capas atualizadas · 1 para revisar · 1 sem reconhecimento',
      );
      expect(calls.last.$2?['canceled'], isFalse);

      // Cancel omits summary.
      await notifier.updateProgress(done: 0, total: 4, force: true);
      await notifier.finish(
        updated: 1,
        ambiguous: 0,
        unrecognized: 0,
        failed: 0,
        canceled: true,
      );
      expect(calls.last.$2?['canceled'], isTrue);
      expect(calls.last.$2?['summary'], '');
    });

    test('consumeOpenResults returns true when Android signals notification tap and false when disabled', () async {
      expect(
        await CoverRepairNotification.consumeOpenResults(
          enabled: false,
          invoke: (_, [_]) async => true,
        ),
        isFalse,
      );
      expect(
        await CoverRepairNotification.consumeOpenResults(
          enabled: true,
          invoke: (method, [_]) async => method == 'consumeCoverResults',
        ),
        isTrue,
      );
    });
  });
}

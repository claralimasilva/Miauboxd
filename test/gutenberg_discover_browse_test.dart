import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/gutenberg_catalog.dart';
import 'package:miauboxd/gutenberg_catalog_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryGutenbergStore extends GutenbergCatalogStore {
  Uint8List? _bytes;

  @override
  Future<Uint8List?> read() async => _bytes;

  @override
  Future<void> save(Uint8List bytes) async => _bytes = bytes;

  @override
  Future<void> clear() async => _bytes = null;

  @override
  Future<void> close() async {}
}

Uint8List _gutenbergCsv(int count) {
  final buffer = StringBuffer(
    'Text#,Type,Issued,Title,Language,Authors,Subjects,LoCC,Bookshelves\r\n',
  );
  for (var i = 1; i <= count; i++) {
    final lang = i % 3 == 0 ? 'pt' : (i % 3 == 1 ? 'en' : 'es');
    final author = i % 3 == 0 ? 'Assis, Machado de' : 'Author $i';
    buffer.write(
      '${100 + i},Text,2020-01-01,"Obra Gutenberg $i",$lang,"$author",,,\r\n',
    );
  }
  return Uint8List.fromList(utf8.encode(buffer.toString()));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    GutenbergLocalCatalog.store = _MemoryGutenbergStore();
  });

  tearDown(() async {
    await GutenbergLocalCatalog.clear();
    await GutenbergLocalCatalog.store.close();
  });

  group('boxd-gutenberg-explorar (local paginated browse)', () {
    test('browse returns bounded pages and filters by title, author, and language locally', () {
      final catalog = GutenbergLocalCatalog.parse(_gutenbergCsv(60));
      expect(catalog.length, 60);
      expect(catalog.availableLanguages, ['en', 'es', 'pt']);

      final p1 = catalog.browse(page: 1, pageSize: 24);
      expect(p1.totalMatches, 60);
      expect(p1.totalPages, 3);
      expect(p1.items.length, 24);
      expect(p1.hasPrevious, isFalse);
      expect(p1.hasNext, isTrue);
      expect(p1.items.first.id, 'gutenberg:101');
      expect(p1.items.last.id, 'gutenberg:124');

      final p3 = catalog.browse(page: 3, pageSize: 24);
      expect(p3.items.length, 12);
      expect(p3.hasPrevious, isTrue);
      expect(p3.hasNext, isFalse);
      expect(p3.items.first.id, 'gutenberg:149');

      // Filter by language only.
      final ptOnly = catalog.browse(language: 'pt', page: 1, pageSize: 10);
      expect(ptOnly.totalMatches, 20);
      expect(ptOnly.items.length, 10);
      expect(ptOnly.items.every((e) => e.bookLanguage == 'pt'), isTrue);

      // Filter by author + language token inside query.
      final authorLang = catalog.browse(
        query: 'machado pt',
        page: 1,
        pageSize: 10,
      );
      expect(authorLang.totalMatches, 20);
      expect(
        authorLang.items.every(
          (e) => e.bookAuthor.contains('Machado') && e.bookLanguage == 'pt',
        ),
        isTrue,
      );

      // Filter by exact title number.
      final single = catalog.browse(query: 'Obra Gutenberg 33');
      expect(single.totalMatches, 1);
      expect(single.items.single.id, 'gutenberg:133');

      // Out-of-range page clamps safely to last valid page.
      final clamped = catalog.browse(language: 'pt', page: 99, pageSize: 10);
      expect(clamped.page, 2);
      expect(clamped.items.length, 10);
    });

    testWidgets(
      'Discover > Livros > Minhas assinaturas shows absent-catalog state when CSV is missing without network calls',
      (tester) async {
        var remoteCalls = 0;
        final mockClient = MockClient((request) async {
          remoteCalls++;
          if (request.url.host == 'graphql.anilist.co') {
            return http.Response('{"data":{"Page":{"media":[]}}}', 200);
          }
          if (request.url.host == 'openlibrary.org') {
            return http.Response('{"docs":[]}', 200);
          }
          return http.Response('{"results":[]}', 200);
        });
        final prefs = await SharedPreferences.getInstance();
        final cachedClient = ApiCacheClient(
          mockClient,
          prefs,
          allowSharedFallback: false,
          wait: (_) async {},
        );
        addTearDown(cachedClient.close);
        final catalog = Catalog(cachedClient, books: BookCatalog(cachedClient));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DiscoverPage(
                active: true,
                library: const [],
                savedIds: const {},
                catalogOverride: catalog,
                onSelect: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select Livros tab via category selector.
        await tester.tap(find.byTooltip('Escolher categoria'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Livros').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Livros').last);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text('Livros'), findsOneWidget);

        final callsBeforeToggle = remoteCalls;

        // Open filters and enable "Nas minhas assinaturas" with NO Gutenberg installed.
        await tester.tap(find.byTooltip('Filtros'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Nas minhas assinaturas'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nas minhas assinaturas'));
        await tester.pumpAndSettle();

        // Must NOT open streaming dialog; must show absent-catalog state + rights notice + zero new API calls.
        expect(find.text('Meus streamings'), findsNothing);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('gutenberg-absent-state')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.byKey(const ValueKey('gutenberg-absent-state')),
          findsOneWidget,
        );
        expect(find.text('Catálogo Project Gutenberg ausente'), findsOneWidget);
        expect(
          find.textContaining('domínio público no Brasil'),
          findsOneWidget,
        );
        expect(remoteCalls, callsBeforeToggle);
      },
    );

    testWidgets(
      'Discover > Livros > Minhas assinaturas browses installed Gutenberg with pagination and local filters without typing title or API calls (320 dp 2x)',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 960);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        GutenbergLocalCatalog.installed = GutenbergLocalCatalog.parse(
          _gutenbergCsv(30),
        );

        var remoteCalls = 0;
        final mockClient = MockClient((request) async {
          remoteCalls++;
          if (request.url.host == 'www.googleapis.com' &&
              request.url.queryParameters['q'] == 'Obra Gutenberg 15') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'remote15',
                    'volumeInfo': {
                      'title': 'Obra Gutenberg 15 Remota',
                      'authors': ['Autor Remoto'],
                    },
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.host == 'graphql.anilist.co') {
            return http.Response('{"data":{"Page":{"media":[]}}}', 200);
          }
          if (request.url.host == 'openlibrary.org') {
            return http.Response(
              jsonEncode({
                'docs': [
                  {
                    'key': '/works/OL1W',
                    'title': 'Livro Remoto OpenLibrary',
                    'author_name': ['Autor Remoto'],
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{"results":[]}', 200);
        });
        final prefs = await SharedPreferences.getInstance();
        final cachedClient = ApiCacheClient(
          mockClient,
          prefs,
          allowSharedFallback: false,
          wait: (_) async {},
        );
        addTearDown(cachedClient.close);
        final catalog = Catalog(cachedClient, books: BookCatalog(cachedClient));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DiscoverPage(
                active: true,
                library: const [],
                savedIds: const {},
                catalogOverride: catalog,
                onSelect: (_) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select Livros tab (loads remote book charts initially).
        await tester.tap(find.byTooltip('Escolher categoria'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Livros').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Livros').last);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text('Livros'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.textContaining('Livro Remoto OpenLibrary').first,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('Livro Remoto OpenLibrary'), findsWidgets);

        final callsBeforeBrowse = remoteCalls;

        // Scroll back to top, open filters and toggle "Nas minhas assinaturas" without typing a title.
        await tester.scrollUntilVisible(
          find.byTooltip('Filtros'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(find.byTooltip('Filtros')),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Filtros'));
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(
          tester.element(find.text('Nas minhas assinaturas')),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nas minhas assinaturas'));
        await tester.pumpAndSettle();

        // Shows page 1 of 2 (24 of 30) locally with rights notice, zero remote calls.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('gutenberg-browse-section')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.byKey(const ValueKey('gutenberg-browse-section')),
          findsOneWidget,
        );
        expect(find.text('Project Gutenberg — 30 edições'), findsOneWidget);
        expect(find.textContaining('Página 1 de 2'), findsWidgets);
        expect(
          find.textContaining('domínio público no Brasil'),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.textContaining('Obra Gutenberg 1 ·'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('Obra Gutenberg 1 ·'), findsOneWidget);
        expect(find.textContaining('Obra Gutenberg 25 ·'), findsNothing);
        expect(find.text('Carregar mais'), findsNothing);
        expect(remoteCalls, callsBeforeBrowse);

        // Step to page 2 locally: zero API calls!
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('gutenberg-next-page')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('gutenberg-next-page'))),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('gutenberg-next-page')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Página 2 de 2'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('Página 2 de 2'), findsWidgets);
        await tester.scrollUntilVisible(
          find.textContaining('Obra Gutenberg 25 ·'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('Obra Gutenberg 25 ·'), findsOneWidget);
        expect(remoteCalls, callsBeforeBrowse);

        // Filter locally by language chip "PT" (10 of 30 matches) -> page resets to 1, zero API calls!
        await tester.scrollUntilVisible(
          find.text('PT'),
          -250,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(find.text('PT')),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('PT'));
        await tester.pumpAndSettle();

        expect(find.text('Project Gutenberg — 10 edições'), findsOneWidget);
        expect(find.textContaining('Obra Gutenberg 3 ·'), findsOneWidget);
        expect(remoteCalls, callsBeforeBrowse);

        // Filter locally by title/author text -> narrows to 1 book, zero API calls!
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('gutenberg-local-filter'))),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('gutenberg-local-filter')),
          'Machado 15',
        );
        await tester.pumpAndSettle();
        expect(find.text('Project Gutenberg — 1 edição'), findsOneWidget);
        expect(find.textContaining('Obra Gutenberg 15 ·'), findsOneWidget);
        expect(remoteCalls, callsBeforeBrowse);

        // Submitting a new title during local browse must stay offline.
        final mainSearch = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText ==
                  'Buscar obras, artistas ou @usuário',
        );
        await tester.scrollUntilVisible(
          mainSearch,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(mainSearch),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.enterText(mainSearch, 'Obra Gutenberg 15');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Project Gutenberg — 1 edição'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Project Gutenberg — 1 edição'), findsOneWidget);
        expect(remoteCalls, callsBeforeBrowse);

        // Leaving local browse must load the same submitted title once,
        // rather than leaving an empty remote section until another search.
        await Scrollable.ensureVisible(
          tester.element(find.text('Nas minhas assinaturas')),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nas minhas assinaturas'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.textContaining('Obra Gutenberg 15 Remota').first,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('Obra Gutenberg 15 Remota'), findsWidgets);
        expect(remoteCalls, callsBeforeBrowse + 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

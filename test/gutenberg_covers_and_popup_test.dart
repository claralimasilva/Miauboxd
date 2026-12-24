import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/cover_image_cache.dart';
import 'package:miauboxd/gutenberg_catalog.dart';
import 'package:miauboxd/gutenberg_catalog_store.dart';
import 'package:miauboxd/gutenberg_catalog_widgets.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/miau_spacing.dart';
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

final Uint8List _onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aS9sAAAAASUVORK5CYII=',
);

Uint8List _utf8Bytes(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  Directory? tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    GutenbergLocalCatalog.store = _MemoryGutenbergStore();
    CoverImageCache.clearMemoryForTesting();
    CoverImageCache.thumbnailsOverride = null;
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    CoverImageCache.thumbnailsOverride = null;
    CoverImageCache.clearMemoryForTesting();
    await GutenbergLocalCatalog.clear();
    await GutenbergLocalCatalog.store.close();
    final dir = tempDir;
    tempDir = null;
    if (dir != null && dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });

  group('BX-GUTENBERG — official covers, cache and fallback', () {
    test('catalog provides official Gutenberg cover URLs, honors optional CSV cover column safely, and avoids duplicate HD requests', () {
      const withOptionalCover =
          'Text#,Type,Issued,Title,Language,Authors,Cover\r\n'
          '101,Text,2020-01-01,"Dom Casmurro",pt,"Assis, Machado de",https://www.gutenberg.org/cache/epub/101/pg101.cover.medium.jpg\r\n'
          '102,Text,2020-01-02,"Sem Capa Explícita",pt,"Assis, Machado de",\r\n'
          '103,Text,2020-01-03,"Host Externo Ignorado",pt,"Assis, Machado de",https://evil.example/cover.jpg\r\n'
          '104,Text,2020-01-04,"ID Trocado Ignorado",pt,"Assis, Machado de",https://www.gutenberg.org/cache/epub/999/pg999.cover.medium.jpg\r\n';
      final parsed = GutenbergLocalCatalog.parse(_utf8Bytes(withOptionalCover));
      final items = parsed.browse(page: 1, pageSize: 10).items;
      expect(items.map((e) => (e.id, e.poster)).toList(), [
        (
          'gutenberg:101',
          'https://www.gutenberg.org/cache/epub/101/pg101.cover.medium.jpg',
        ),
        ('gutenberg:102', ''),
        ('gutenberg:103', ''),
        ('gutenberg:104', ''),
      ]);

      // Gutenberg cover URLs do not trigger an extra HD probe when expanded.
      expect(
        CoverImageUrls.hdVariant(
          'https://www.gutenberg.org/cache/epub/101/pg101.cover.medium.jpg',
        ),
        isNull,
      );
      expect(
        CoverImageUrls.cacheKey(
          'https://gutenberg.org/cache/epub/101/pg101.cover.medium.jpg',
        ),
        'https://www.gutenberg.org/cache/epub/101/pg101.cover.medium.jpg',
      );
    });

    test('Catalog.details fills missing cover on legacy saved Gutenberg work locally with zero HTTP calls and preserves work identity', () async {
      var httpCalls = 0;
      final client = MockClient((_) async {
        httpCalls++;
        return http.Response('{}', 200);
      });
      final catalog = Catalog(client, books: BookCatalog(client));
      final legacy = MediaEntry(
        id: 'gutenberg:1342',
        title: 'Pride and Prejudice',
        kind: MediaKind.book,
        bookAuthor: 'Austen, Jane',
        bookLanguage: 'en',
        source: gutenbergSource,
        sourceUrl: 'https://www.gutenberg.org/ebooks/1342',
        status: MediaStatus.planned,
        favorite: true,
      );
      final enriched = await catalog.details(legacy);
      expect(httpCalls, 0);
      expect(enriched.id, 'gutenberg:1342');
      expect(
        enriched.poster,
        'https://www.gutenberg.org/cache/epub/1342/pg1342.cover.medium.jpg',
      );
      expect(enriched.favorite, isTrue);
      expect(enriched.status, MediaStatus.planned);
      expect(sameCatalogWork(legacy, enriched), isTrue);

      // Already-populated entries return identical instance immediately.
      expect(await catalog.details(enriched), same(enriched));
      expect(httpCalls, 0);

      GutenbergLocalCatalog.installed = GutenbergLocalCatalog.parse(
        _utf8Bytes(
          'Text#,Type,Title,Language,Authors,Cover\r\n'
          '1342,Text,Pride and Prejudice,en,"Austen, Jane",\r\n',
        ),
      );
      expect(await catalog.details(legacy), same(legacy));
      expect(legacy.poster, isEmpty);
      expect(httpCalls, 0);
    });

    test('CoverImageCache remembers 404/410 missing covers for 6h and ignores transient errors', () async {
      const key =
          'https://www.gutenberg.org/cache/epub/404/pg404.cover.medium.jpg';
      final start = DateTime.utc(2026, 12, 24, 12);

      CoverImageCache.rememberUnavailable(
        key,
        HttpExceptionWithStatus(
          503,
          'Service Unavailable',
          uri: Uri.parse(key),
        ),
        now: start,
      );
      expect(CoverImageCache.isUnavailable(key, now: start), isFalse);

      CoverImageCache.rememberUnavailable(
        key,
        HttpExceptionWithStatus(404, 'Not Found', uri: Uri.parse(key)),
        now: start,
      );
      expect(
        CoverImageCache.isUnavailable(
          key,
          now: start.add(const Duration(hours: 5, minutes: 59)),
        ),
        isTrue,
      );
      expect(
        CoverImageCache.isUnavailable(
          key,
          now: start.add(const Duration(hours: 6)),
        ),
        isFalse,
      );

      CoverImageCache.rememberUnavailable(
        key,
        NetworkImageLoadException(statusCode: 410, uri: Uri.parse(key)),
        now: start,
      );
      expect(CoverImageCache.isUnavailable(key, now: start), isTrue);
      CoverImageCache.clearMemoryForTesting();
      expect(CoverImageCache.isUnavailable(key, now: start), isFalse);
    });

    testWidgets(
      'Gutenberg cards render official cover when available, fall back to book placeholder on 404 or empty URL, and make zero extra requests on navigation',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('miau_gutenberg_cover');
        tempDir = dir;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, (call) async {
              if (call.method == 'getTemporaryDirectory') return dir.path;
              return null;
            });

        final imageRequests = <String, int>{};
        final epubRequests = <Uri>[];
        final imageHttp = MockClient((request) async {
          if (request.url.path.endsWith('.epub')) {
            epubRequests.add(request.url);
          }
          final url = request.url.toString();
          imageRequests[url] = (imageRequests[url] ?? 0) + 1;
          if (request.url.path.endsWith('/pg101.cover.medium.jpg')) {
            return http.Response.bytes(
              _onePixelPng,
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final testCacheManager = CacheManager(
          Config(
            'test_gutenberg_thumbs',
            stalePeriod: const Duration(days: 30),
            maxNrOfCacheObjects: 50,
            repo: JsonCacheInfoRepository.withFile(
              File('${dir.path}/test_gutenberg_thumbs.json'),
            ),
            fileSystem: IOFileSystem('test_gutenberg_thumbs'),
            fileService: HttpFileService(httpClient: imageHttp),
          ),
        );
        CoverImageCache.thumbnailsOverride = testCacheManager;

        // Build 26 rows so page 1 has 24 items (101=available, 102=404, 103=empty cover)
        // and page 2 has 2 items (125, 126) to test page navigation back and forth.
        final csvBuffer = StringBuffer(
          'Text#,Type,Issued,Title,Language,Authors,Cover\r\n'
          '101,Text,2020-01-01,"Edição Com Capa",pt,"Assis, Machado de",https://www.gutenberg.org/cache/epub/101/pg101.cover.medium.jpg\r\n'
          '102,Text,2020-01-02,"Edição Capa 404",pt,"Assis, Machado de",https://www.gutenberg.org/cache/epub/102/pg102.cover.medium.jpg\r\n'
          '103,Text,2020-01-03,"Edição Sem URL",pt,"Assis, Machado de",\r\n',
        );
        for (var id = 104; id <= 126; id++) {
          csvBuffer.write(
            '$id,Text,2020-01-04,"Obra Extra $id",pt,"Autor $id",\r\n',
          );
        }
        GutenbergLocalCatalog.installed = GutenbergLocalCatalog.parse(
          _utf8Bytes(csvBuffer.toString()),
        );

        var catalogApiCalls = 0;
        final catalogHttp = MockClient((request) async {
          catalogApiCalls++;
          if (request.url.host == 'openlibrary.org') {
            return http.Response('{"docs":[]}', 200);
          }
          if (request.url.host == 'graphql.anilist.co') {
            return http.Response('{"data":{"Page":{"media":[]}}}', 200);
          }
          return http.Response('{"results":[]}', 200);
        });
        final prefs = await SharedPreferences.getInstance();
        final apiClient = ApiCacheClient(
          catalogHttp,
          prefs,
          allowSharedFallback: false,
          wait: (_) async {},
        );
        addTearDown(apiClient.close);
        final catalog = Catalog(apiClient, books: BookCatalog(apiClient));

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

        // Navigate to Discover > Livros > Nas minhas assinaturas.
        await tester.tap(find.byTooltip('Escolher categoria'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Livros').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Livros').last);
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();

        final apiCallsBeforeGutenberg = catalogApiCalls;

        await tester.tap(find.byTooltip('Filtros'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Nas minhas assinaturas'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nas minhas assinaturas'));

        // Allow CacheManager async file I/O to complete inside runAsync.
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        });
        await tester.pumpAndSettle();

        const cover101 =
            'https://www.gutenberg.org/cache/epub/101/pg101.cover.medium.jpg';
        const cover102 =
            'https://www.gutenberg.org/cache/epub/102/pg102.cover.medium.jpg';

        expect(catalogApiCalls, apiCallsBeforeGutenberg);
        expect(epubRequests, isEmpty);
        expect(imageRequests[cover101], 1);
        expect(imageRequests[cover102], 1);
        expect(CoverImageCache.isUnavailable(cover102), isTrue);

        // Card 101 renders its official image (no 'Sem capa' icon inside its card),
        // while Card 102 (404) and Card 103 (empty URL) render the 'Sem capa' fallback icon.
        final card101 = find.ancestor(
          of: find.textContaining('Edição Com Capa'),
          matching: find.byType(DiscoverPosterCard),
        );
        final card102 = find.ancestor(
          of: find.textContaining('Edição Capa 404'),
          matching: find.byType(DiscoverPosterCard),
        );
        final card103 = find.ancestor(
          of: find.textContaining('Edição Sem URL'),
          matching: find.byType(DiscoverPosterCard),
        );
        expect(
          find.descendant(
            of: card101,
            matching: find.byIcon(Icons.menu_book_outlined),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: card102,
            matching: find.byIcon(Icons.menu_book_outlined),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: card103,
            matching: find.byIcon(Icons.menu_book_outlined),
          ),
          findsOneWidget,
        );

        // Navigate to Page 2 and back to Page 1: zero extra catalog calls,
        // zero repeated cover requests for both cached 200 (101) and cached 404 (102)!
        final nextBtn = find.byKey(const ValueKey('gutenberg-next-page'));
        await tester.scrollUntilVisible(
          nextBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(tester.element(nextBtn), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('Página 2 de 2'), findsWidgets);

        final prevBtn = find.byKey(const ValueKey('gutenberg-prev-page'));
        await Scrollable.ensureVisible(tester.element(prevBtn), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(prevBtn);
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        });
        await tester.pumpAndSettle();
        expect(find.textContaining('Página 1 de 2'), findsWidgets);

        expect(catalogApiCalls, apiCallsBeforeGutenberg);
        expect(imageRequests[cover101], 1);
        expect(imageRequests[cover102], 1);
        expect(epubRequests, isEmpty);

        await testCacheManager.dispose();
        await tester.pump(const Duration(seconds: 11));
      },
    );
  });

  group('BX-GUTENBERG — button replacement and guidance popup', () {
    test(
      'display fallback is saved-only and honors an explicit empty cover',
      () {
        final legacy = MediaEntry(
          id: 'gutenberg:21',
          title: 'Memórias Póstumas',
          kind: MediaKind.book,
          status: MediaStatus.planned,
        );
        const official =
            'https://www.gutenberg.org/cache/epub/21/pg21.cover.medium.jpg';
        expect(gutenbergSavedDisplayCover(legacy, saved: false), isEmpty);
        expect(gutenbergSavedDisplayCover(legacy, saved: true), official);
        expect(legacy.poster, isEmpty);

        final manual = MediaEntry.fromJson({
          ...legacy.toJson(),
          'poster': 'https://example.org/my-cover.jpg',
        });
        expect(gutenbergSavedDisplayCover(manual, saved: true), manual.poster);
        final alias = MediaEntry.fromJson({
          ...legacy.toJson(),
          'id': 'local-book',
          'externalIds': ['gutenberg:21'],
        });
        expect(gutenbergSavedDisplayCover(alias, saved: true), isEmpty);

        GutenbergLocalCatalog.installed = GutenbergLocalCatalog.parse(
          _utf8Bytes(
            'Text#,Type,Title,Language,Authors,Cover\r\n'
            '21,Text,Memórias Póstumas,pt,Assis,\r\n',
          ),
        );
        expect(gutenbergSavedDisplayCover(legacy, saved: true), isEmpty);
        expect(gutenbergSavedDisplayCover(legacy, saved: false), isEmpty);
      },
    );

    testWidgets(
      'EntryDialog displays a saved legacy cover without modifying the work',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final legacy = MediaEntry(
          id: 'gutenberg:21',
          title: 'Memórias Póstumas',
          kind: MediaKind.book,
          status: MediaStatus.planned,
        );
        const official =
            'https://www.gutenberg.org/cache/epub/21/pg21.cover.medium.jpg';
        // The widget receives the URL, but a known missing cover prevents
        // any real image request in this test.
        CoverImageCache.rememberUnavailable(
          official,
          HttpExceptionWithStatus(404, 'Not Found', uri: Uri.parse(official)),
        );
        for (final saved in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: MiauboxdApp(prefs: prefs).theme(Brightness.light),
              home: Scaffold(
                body: EntryDialog(
                  key: ValueKey(saved),
                  kind: MediaKind.book,
                  entry: legacy,
                  prefs: prefs,
                  isSaved: saved,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final poster = tester.widget<ExpandableWorkPoster>(
            find.byType(ExpandableWorkPoster),
          );
          expect(poster.url, saved ? official : '');
          expect(legacy.poster, isEmpty);
          expect(legacy.status, MediaStatus.planned);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('Gutenberg alias keeps original source attribution', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 960);
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      final entry = MediaEntry(
        id: 'local-book',
        title: 'Obra local com edição alternativa',
        kind: MediaKind.book,
        source: 'Open Library',
        sourceUrl: 'https://openlibrary.org/works/OL123W',
        externalIds: const ['gutenberg:21'],
        status: MediaStatus.planned,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: MiauboxdApp(prefs: prefs).theme(Brightness.light),
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.book,
              entry: entry,
              prefs: prefs,
              isSaved: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('gutenberg-edition-button')),
        findsOneWidget,
      );
      final details = find.text('Mais detalhes');
      if (details.evaluate().isNotEmpty) {
        await tester.ensureVisible(details);
        await tester.pumpAndSettle();
        expect(details.hitTestable(), findsOneWidget);
        await tester.tap(details.hitTestable());
        await tester.pumpAndSettle();
      }
      expect(find.widgetWithText(TextButton, 'Open Library'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final (label, width, textScale) in [
      ('320 dp 2x text', 320.0, 2.0),
      ('desktop 1280 dp', 1280.0, 1.0),
    ]) {
      testWidgets(
        'EntryDialog replaces raw Gutenberg source link with Ver edição no Project Gutenberg and popup ($label)',
        (tester) async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = Size(width, 960);
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          const channel = MethodChannel('plugins.flutter.io/url_launcher');
          final messenger = tester.binding.defaultBinaryMessenger;
          final launchedUrls = <String>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'launch' || call.method == 'launchUrl') {
              final args = call.arguments;
              if (args is Map && args['url'] is String) {
                launchedUrls.add(args['url'] as String);
              }
              return true;
            }
            if (call.method == 'canLaunch') return true;
            return false;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

          final prefs = await SharedPreferences.getInstance();
          final entry = MediaEntry(
            id: 'gutenberg:21',
            title: 'Memórias Póstumas de Brás Cubas',
            kind: MediaKind.book,
            bookAuthor: 'Assis, Machado de',
            bookLanguage: 'pt',
            poster: '',
            source: gutenbergSource,
            sourceUrl: 'https://www.gutenberg.org/ebooks/21',
            status: MediaStatus.planned,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: MiauboxdApp(prefs: prefs).theme(Brightness.light),
              home: Scaffold(
                body: EntryDialog(
                  kind: MediaKind.book,
                  entry: entry,
                  prefs: prefs,
                  isSaved: true,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Button is present; old inline ListTile subtitle and duplicate raw
          // "Project Gutenberg" source link button are NOT present.
          final gutenbergButton = find.byKey(
            const ValueKey('gutenberg-edition-button'),
          );
          expect(gutenbergButton, findsOneWidget);
          expect(find.text('Ver edição no Project Gutenberg'), findsOneWidget);
          expect(
            find.widgetWithText(TextButton, gutenbergSource),
            findsNothing,
          );
          final moreDetails = find.text('Mais detalhes');
          if (moreDetails.evaluate().isNotEmpty) {
            await tester.ensureVisible(moreDetails);
            await tester.tap(moreDetails);
            await tester.pumpAndSettle();
            expect(
              find.widgetWithText(TextButton, gutenbergSource),
              findsNothing,
            );
          }

          // Check Miau SDK touch target (>= 48 dp) and vertical button gap (>= 8 dp)
          // between "Ver edição no Project Gutenberg" and "Anexar ebook".
          final attachButton = find.ancestor(
            of: find.text('Anexar ebook'),
            matching: find.byWidgetPredicate((w) => w is OutlinedButton),
          );
          expect(attachButton, findsOneWidget);
          final gutenbergRect = tester.getRect(gutenbergButton);
          final attachRect = tester.getRect(attachButton);
          expect(gutenbergRect.height, greaterThanOrEqualTo(48));
          expect(attachRect.height, greaterThanOrEqualTo(48));
          expect(
            attachRect.top - gutenbergRect.bottom,
            greaterThanOrEqualTo(MiauSpacing.buttonGap - 0.1),
          );

          // Tapping the button opens the guidance popup WITHOUT launching any URL yet.
          await Scrollable.ensureVisible(
            tester.element(gutenbergButton),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(gutenbergButton);
          await tester.pumpAndSettle();

          expect(launchedUrls, isEmpty);
          expect(find.text('Edição no Project Gutenberg'), findsOneWidget);
          expect(
            find.textContaining('baixe o arquivo EPUB da edição'),
            findsOneWidget,
          );
          expect(find.textContaining('leitor do Miauboxd'), findsOneWidget);
          expect(find.text('Cancelar'), findsWidgets);
          expect(find.text('Abrir página'), findsOneWidget);

          // Tapping Cancelar closes the popup without opening the browser.
          await tester.tap(find.widgetWithText(TextButton, 'Cancelar').last);
          await tester.pumpAndSettle();
          expect(find.text('Edição no Project Gutenberg'), findsNothing);
          expect(launchedUrls, isEmpty);

          // Tapping again and confirming Abrir página launches the exact official page.
          await tester.tap(gutenbergButton);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Abrir página'));
          await tester.pumpAndSettle();

          expect(find.text('Edição no Project Gutenberg'), findsNothing);
          expect(launchedUrls, ['https://www.gutenberg.org/ebooks/21']);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'GutenbergEditionLink resolves externalIds/sourceUrl fallback and shows snackbar when browser launch fails',
      (tester) async {
        final attempts = <Uri>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GutenbergEditionLink(
                id: 'local-imported-book',
                sourceUrl: 'https://gutenberg.org/ebooks/1342/',
                launch: (uri) async {
                  attempts.add(uri);
                  return false;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Ver edição no Project Gutenberg'));
        await tester.pumpAndSettle();
        expect(attempts, isEmpty);

        await tester.tap(find.text('Abrir página'));
        await tester.pumpAndSettle();
        expect(attempts.map((u) => u.toString()).toList(), [
          'https://www.gutenberg.org/ebooks/1342',
        ]);
        expect(
          find.text('Não foi possível abrir a página oficial.'),
          findsOneWidget,
        );
      },
    );
  });
}

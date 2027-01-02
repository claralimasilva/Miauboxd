// ignore_for_file: deprecated_member_use
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/gutenberg_catalog.dart';
import 'package:miauboxd/gutenberg_catalog_store.dart';
import 'package:miauboxd/home_section_order.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/manga_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EmptyGutenbergStore extends GutenbergCatalogStore {
  @override
  Future<Uint8List?> read() async => null;

  @override
  Future<void> clear() async {}

  @override
  Future<void> close() async {}
}

void main() {
  late GutenbergCatalogStore previousStore;

  setUp(() {
    previousStore = GutenbergLocalCatalog.store;
    GutenbergLocalCatalog.store = _EmptyGutenbergStore();
  });

  tearDown(() async {
    await GutenbergLocalCatalog.clear();
    GutenbergLocalCatalog.store = previousStore;
  });
  List<MediaEntry> sampleEntries() => [
    MediaEntry(
      id: 'isbn:9780000000001',
      title: 'Zeta Romance',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      genres: ['Ficção'],
      total: 300,
      progress: 0,
      favorite: true,
    ),
    MediaEntry(
      id: 'mal:manga:10',
      title: 'Beta Novel',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      platforms: ['Light Novel'],
      genres: ['Fantasia'],
      total: 220,
      progress: 0,
    ),
    MediaEntry(
      id: 'book:ambiguous',
      title: 'Alfa Mangá no Título',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      genres: ['Manga', 'Webtoon'],
    ),
    MediaEntry(
      id: 'book:criticism',
      title: 'Ensaio sobre Quadrinhos',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      genres: ['Graphic novels -- History and criticism'],
    ),
    MediaEntry(
      id: 'book:fanfic-comic',
      title: 'Fanfic de Mangá',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      bookFanfic: true,
      platforms: ['Mangá'],
    ),
    MediaEntry(
      id: 'mal:manga:101',
      title: 'Omega Mangá',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      platforms: ['Mangá', '12 cap.'],
      genres: ['Aventura'],
      externalIds: ['anilist:manga:101'],
      favorite: true,
    ),
    MediaEntry(
      id: 'anilist:manga:102',
      title: 'Delta Webtoon Coreano',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      platforms: ['Manhwa', 'Webtoon'],
      genres: ['Drama'],
    ),
    MediaEntry(
      id: 'anilist:manga:103',
      title: 'Gamma Manhua',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      platforms: ['Manhua'],
      genres: ['Ação'],
    ),
    MediaEntry(
      id: 'openlibrary:/works/OL99W',
      title: 'Alpha HQ',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      genres: ['Comics & Graphic Novels / General', 'Mistério'],
    ),
    MediaEntry(
      id: 'anilist:manga:104',
      title: 'Quadrinho Sem Origem',
      kind: MediaKind.book,
      status: MediaStatus.planned,
      platforms: classifyMangaPlatforms(format: 'MANGA'),
      genres: ['Sci-Fi'],
    ),
    MediaEntry(
      id: 'anilist:manga:205',
      title: 'Webtoon Ativo Favorito',
      kind: MediaKind.book,
      status: MediaStatus.active,
      platforms: ['Manhwa', 'Webtoon'],
      total: 50,
      progress: 18,
      bookPercent: 36,
      favorite: true,
    ),
  ];

  Future<SharedPreferences> setupPrefs(
    List<MediaEntry> entries, {
    Map<String, Object> extra = const {},
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      'library_v1': encodeLibrary(entries),
      ...extra,
    });
    return SharedPreferences.getInstance();
  }

  Future<void> chooseDropdown(
    WidgetTester tester,
    String tooltip,
    String optionLabel,
  ) async {
    final listScroll = find.byKey(const PageStorageKey<int>(2));
    final selector = find.descendant(
      of: listScroll,
      matching: find.byTooltip(tooltip),
    );
    if (selector.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.byTooltip(tooltip),
        -250,
        scrollable: find
            .descendant(of: listScroll, matching: find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.byTooltip(tooltip).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tooltip).first);
    await tester.pumpAndSettle();
    final target = find.text(optionLabel).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('Home shows active comics only and leaves Quero ler in Lista', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final prefs = await setupPrefs([
      MediaEntry(
        id: 'anilist:manga:101',
        title: 'Planned comic',
        kind: MediaKind.book,
        status: MediaStatus.planned,
        platforms: ['Manhwa'],
      ),
      MediaEntry(
        id: 'custom:active-comic',
        title: 'Active comic',
        kind: MediaKind.book,
        status: MediaStatus.active,
        platforms: ['HQ'],
      ),
      MediaEntry(
        id: 'book:active',
        title: 'Active book',
        kind: MediaKind.book,
        status: MediaStatus.active,
      ),
      MediaEntry(
        id: 'book:planned',
        title: 'Planned book',
        kind: MediaKind.book,
        status: MediaStatus.planned,
      ),
    ]);
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    expect(find.text('Início (2)'), findsOneWidget);
    expect(find.text('Planned comic'), findsNothing);
    expect(
      find.byKey(const ValueKey('library-row-anilist:manga:101')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('library-row-custom:active-comic')),
      findsOneWidget,
    );
    final comics = find.byKey(const ValueKey('home-collapse-comics'));
    final books = find.byKey(const ValueKey('home-collapse-book'));
    expect(comics, findsOneWidget);
    expect(books, findsOneWidget);
    expect(
      tester.widget<HomeSectionCollapseButton>(comics).title,
      'Quadrinhos',
    );
    expect(tester.widget<HomeSectionCollapseButton>(comics).count, 1);
    expect(tester.widget<HomeSectionCollapseButton>(books).count, 1);
    await tester.tap(comics);
    await tester.pumpAndSettle();
    expect(tester.widget<HomeSectionCollapseButton>(comics).collapsed, isTrue);
    expect(tester.widget<HomeSectionCollapseButton>(books).collapsed, isFalse);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Lista'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('wishlist-work-anilist:manga:101')),
      findsOneWidget,
    );
  });

  MediaEntry homeReading(
    String id,
    String title, {
    bool fanfic = false,
    bool comic = false,
    MediaStatus status = MediaStatus.active,
  }) => MediaEntry(
    id: id,
    title: title,
    kind: MediaKind.book,
    status: status,
    bookFanfic: fanfic,
    platforms: comic ? const ['Mangá'] : const [],
  );

  testWidgets('Home counts the four regular book rows separately from fanfic', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final prefs = await setupPrefs(
      [
        homeReading('book:z', 'Zeta'),
        homeReading('book:a', 'Alfa'),
        homeReading('book:c', 'Charlie'),
        homeReading('book:b', 'Beta'),
        homeReading('fanfic:a', 'Fanfic', fanfic: true),
        homeReading(
          'book:hidden',
          'Livro concluído',
          status: MediaStatus.completed,
        ),
      ],
      extra: {homeOrderKey(MediaKind.book): HomeOrder.title.name},
    );
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    // Allow the startup gallery-presence probe to complete or time out.
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final books = find.byKey(const ValueKey('home-collapse-book'));
    Finder row(String id) => find.byKey(ValueKey('library-row-$id'));
    expect(find.text('Início (5)'), findsOneWidget);
    expect(find.text('Livros (4)'), findsOneWidget);
    expect(find.text('Livros (5)'), findsNothing);
    expect(find.text('Fanfics (1)'), findsOneWidget);
    expect(tester.widget<HomeSectionCollapseButton>(books).count, 4);
    final rows = ['book:a', 'book:b', 'book:c', 'book:z', 'fanfic:a'];
    for (final id in rows) {
      expect(row(id), findsOneWidget);
    }
    for (var i = 1; i < rows.length; i++) {
      expect(
        tester.getTopLeft(row(rows[i - 1])).dy,
        lessThan(tester.getTopLeft(row(rows[i])).dy),
      );
    }
    expect(row('book:hidden'), findsNothing);
    await tester.tap(books);
    await tester.pumpAndSettle();
    expect(find.text('Livros (4)'), findsOneWidget);
    expect(find.text('Fanfics (1)'), findsNothing);
    expect(row('fanfic:a'), findsNothing);
    await tester.tap(books);
    await tester.pumpAndSettle();
    expect(row('fanfic:a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Home fanfic-only library has one true heading and can collapse',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final prefs = await setupPrefs([
        homeReading('fanfic:a', 'Fanfic', fanfic: true),
      ]);
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      await tester.pumpAndSettle();
      final heading = find.byKey(const ValueKey('home-collapse-book'));
      final row = find.byKey(const ValueKey('library-row-fanfic:a'));
      expect(find.text('Início (1)'), findsOneWidget);
      expect(find.text('Fanfics (1)'), findsOneWidget);
      expect(find.text('Livros (1)'), findsNothing);
      expect(find.text('Livros (0)'), findsNothing);
      expect(
        tester.widget<HomeSectionCollapseButton>(heading).title,
        'Fanfics',
      );
      expect(row, findsOneWidget);
      await tester.tap(heading);
      await tester.pumpAndSettle();
      expect(find.text('Fanfics (1)'), findsOneWidget);
      expect(row, findsNothing);
      expect(readHomeCollapsedCategories(prefs), contains(MediaKind.book));
      await tester.tap(heading);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home comic counts exclude comic fanfic and preserve own collapse',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final prefs = await setupPrefs([
        homeReading('book:a', 'Livro'),
        homeReading('comic:a', 'Quadrinho A', comic: true),
        homeReading('comic:b', 'Quadrinho B', comic: true),
        homeReading(
          'fanfic:c',
          'Fanfic de quadrinho',
          comic: true,
          fanfic: true,
        ),
      ]);
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      // Allow the startup gallery-presence probe to complete or time out.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      final books = find.byKey(const ValueKey('home-collapse-book'));
      final comics = find.byKey(const ValueKey('home-collapse-comics'));
      final comicFanfic = find.byKey(const ValueKey('library-row-fanfic:c'));
      expect(find.text('Início (4)'), findsOneWidget);
      expect(find.text('Livros (1)'), findsOneWidget);
      expect(find.text('Quadrinhos (2)'), findsOneWidget);
      expect(find.text('Quadrinhos (3)'), findsNothing);
      expect(find.text('Fanfics (1)'), findsOneWidget);
      expect(comicFanfic, findsOneWidget);
      await tester.tap(comics);
      await tester.pumpAndSettle();
      expect(comicFanfic, findsNothing);
      expect(find.text('Fanfics (1)'), findsNothing);
      expect(
        tester.widget<HomeSectionCollapseButton>(books).collapsed,
        isFalse,
      );
      expect(prefs.getBool(homeComicsCollapsedKey), isTrue);
      await tester.tap(comics);
      await tester.pumpAndSettle();
      expect(comicFanfic, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home category visibility still hides book, comic and fanfic rows',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final prefs = await setupPrefs([
        homeReading('book:a', 'Livro'),
        homeReading('comic:a', 'Quadrinho', comic: true),
        homeReading('fanfic:a', 'Fanfic', fanfic: true),
      ]);
      expect(
        await saveHomeCategoryLayout(
          prefs,
          HomeCategoryLayout(hidden: [MediaKind.book]),
        ),
        isTrue,
      );
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      // Allow the startup gallery-presence probe to complete or time out.
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-collapse-book')), findsNothing);
      expect(find.byKey(const ValueKey('home-collapse-comics')), findsNothing);
      expect(find.text('Fanfics (1)'), findsNothing);
      expect(find.byKey(const ValueKey('library-row-book:a')), findsNothing);
      expect(find.byKey(const ValueKey('library-row-comic:a')), findsNothing);
      expect(find.byKey(const ValueKey('library-row-fanfic:a')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Lista separates Quadrinhos and subtypes from textual Livros and preserves ambiguous works and ordering',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final initial = sampleEntries();
      final prefs = await setupPrefs(initial);
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(NavigationDestination, 'Lista'));
      await tester.pumpAndSettle();

      // Overview separates Quero ler (4 textual books), Quadrinhos (5 comics) and Fanfics (1).
      expect(find.text('Lista (10)'), findsOneWidget);
      expect(find.text('Quero ler (4)'), findsOneWidget);
      expect(find.text('Quadrinhos (5)'), findsOneWidget);
      expect(find.text('Fanfics (1)'), findsOneWidget);

      // Select Livros: only textual books, light novels, criticism, and ambiguous topics appear.
      await chooseDropdown(tester, 'Escolher categoria', 'Livros');
      expect(find.text('Quero ler (4)'), findsNWidgets(2));
      expect(find.text('Quadrinhos (5)'), findsNothing);
      for (final id in [
        'isbn:9780000000001',
        'mal:manga:10',
        'book:ambiguous',
        'book:criticism',
      ]) {
        expect(find.byKey(ValueKey('wishlist-work-$id')), findsOneWidget);
      }
      for (final id in [
        'mal:manga:101',
        'anilist:manga:102',
        'anilist:manga:103',
        'openlibrary:/works/OL99W',
        'anilist:manga:104',
      ]) {
        expect(find.byKey(ValueKey('wishlist-work-$id')), findsNothing);
      }

      // Select Quadrinhos: all 5 confirmed comics appear (plus comic fanfic in Fanfics).
      await chooseDropdown(tester, 'Escolher categoria', 'Quadrinhos');
      expect(find.text('Quadrinhos (6)'), findsOneWidget);
      expect(find.text('Quadrinhos (5)'), findsOneWidget);
      expect(find.text('Fanfics (1)'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('wishlist-work-mal:manga:101')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wishlist-work-anilist:manga:104')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wishlist-work-isbn:9780000000001')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('wishlist-work-book:ambiguous')),
        findsNothing,
      );

      // Ordering on Quadrinhos respects wishlist order and sorts titles deterministically.
      final orderButton = find.byKey(const ValueKey('wishlist-order-2:comics'));
      expect(orderButton, findsOneWidget);
      await tester.tap(orderButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ordem alfabética (A–Z)').last);
      await tester.pumpAndSettle();
      expect(prefs.getString(wishlistOrderKey(false)), HomeOrder.title.name);
      final alphaPos = tester.getTopLeft(
        find.byKey(const ValueKey('wishlist-work-openlibrary:/works/OL99W')),
      );
      final deltaPos = tester.getTopLeft(
        find.byKey(const ValueKey('wishlist-work-anilist:manga:102')),
      );
      expect(alphaPos.dx, lessThan(deltaPos.dx));

      // Subtype filters cover Mangás, Manhwas, Manhuas, Webtoons (overlapping with Manhwa), and HQs.
      for (final (label, expectedIds) in [
        ('Mangás', ['mal:manga:101', 'book:fanfic-comic']),
        ('Manhwas', ['anilist:manga:102']),
        ('Manhuas', ['anilist:manga:103']),
        ('Webtoons', ['anilist:manga:102']),
        ('HQs', ['openlibrary:/works/OL99W']),
      ]) {
        await chooseDropdown(tester, 'Escolher subtipo', label);
        for (final id in expectedIds) {
          expect(find.byKey(ValueKey('wishlist-work-$id')), findsOneWidget);
        }
        // Unspecified geographic comic only appears in Todos os subtipos.
        expect(
          find.byKey(const ValueKey('wishlist-work-anilist:manga:104')),
          findsNothing,
        );
      }

      // Returning to Todos os subtipos brings back the unspecified comic too.
      await chooseDropdown(tester, 'Escolher subtipo', 'Todos os subtipos');
      expect(
        find.byKey(const ValueKey('wishlist-work-anilist:manga:104')),
        findsOneWidget,
      );

      // Persisted IDs, externalIds, progress, bookPercent, and formats remain untouched.
      final stored = decodeLibrary(prefs.getString('library_v1')!);
      expect(stored.map((e) => e.id), initial.map((e) => e.id));
      final activeComic = stored.firstWhere((e) => e.id == 'anilist:manga:205');
      expect(activeComic.progress, 18);
      expect(activeComic.bookExplicitPercent, 36);
      final manga = stored.firstWhere((e) => e.id == 'mal:manga:101');
      expect(manga.externalIds, ['anilist:manga:101']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Lista keeps favorite game platform filters after selecting planned comics',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final prefs = await setupPrefs([
        MediaEntry(
          id: 'anilist:manga:101',
          title: 'Mangá planejado',
          kind: MediaKind.book,
          status: MediaStatus.planned,
          platforms: ['Mangá'],
        ),
        MediaEntry(
          id: 'game:linked',
          title: 'Jogo vinculado',
          kind: MediaKind.game,
          favorite: true,
          steamAppId: 101,
        ),
        MediaEntry(
          id: 'game:unlinked',
          title: 'Jogo de catálogo',
          kind: MediaKind.game,
          favorite: true,
          platforms: ['Steam'],
        ),
      ]);
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, 'Lista'));
      await tester.pumpAndSettle();

      await chooseDropdown(tester, 'Escolher categoria', 'Quadrinhos');
      expect(
        find.byKey(const ValueKey('wishlist-work-anilist:manga:101')),
        findsOneWidget,
      );

      final listPage = find.byKey(const PageStorageKey<int>(2));
      final filterButton = find.descendant(
        of: listPage,
        matching: find.byTooltip('Filtros'),
      );
      Future<void> openFilters() async {
        await tester.ensureVisible(filterButton);
        await tester.tap(filterButton);
        await tester.pumpAndSettle();
      }

      Future<void> applyFilters() async {
        final apply = find.text('Aplicar filtros');
        await tester.ensureVisible(apply);
        await tester.tap(apply);
        await tester.pumpAndSettle();
      }

      await openFilters();
      await tester.tap(find.text('Apenas favoritos'));
      await tester.pumpAndSettle();
      await applyFilters();

      await chooseDropdown(tester, 'Escolher categoria', 'Jogos');
      final linked = find.byKey(const ValueKey('library-row-game:linked'));
      final unlinked = find.byKey(const ValueKey('library-row-game:unlinked'));
      expect(linked, findsOneWidget);
      expect(unlinked, findsOneWidget);

      await openFilters();
      final platform = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Todas as plataformas'),
      );
      await tester.ensureVisible(platform);
      await tester.tap(platform);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Steam').last);
      await tester.pumpAndSettle();
      await applyFilters();
      expect(linked, findsOneWidget);
      expect(unlinked, findsNothing);

      // The planned-category selection was not cleared to repair favorites.
      await openFilters();
      await tester.tap(find.text('Apenas favoritos'));
      await tester.pumpAndSettle();
      await applyFilters();
      expect(
        find.byKey(const ValueKey('wishlist-work-anilist:manga:101')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Lista filter sheet combines genres, multi-category chips, and favorites at 320 dp with 2x text',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 900);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final prefs = await setupPrefs(sampleEntries());
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      await tester.pumpAndSettle();

      // At 320 dp NavigationBar hides labels; tap index 2 destination directly.
      await tester.tap(find.byType(NavigationDestination).at(2));
      await tester.pumpAndSettle();

      await chooseDropdown(tester, 'Escolher categoria', 'Quadrinhos');
      await chooseDropdown(tester, 'Escolher subtipo', 'Webtoons');
      expect(
        find.byKey(const ValueKey('wishlist-work-anilist:manga:102')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Open filter sheet and combine Quadrinhos (Todos os subtipos) + genre Mistério.
      final listPage = find.byKey(const PageStorageKey<int>(2));
      final listScroll = find
          .descendant(of: listPage, matching: find.byType(Scrollable))
          .first;
      final filterBtn = find.descendant(
        of: listPage,
        matching: find.byTooltip('Filtros'),
      );
      await tester.scrollUntilVisible(filterBtn, -250, scrollable: listScroll);
      await tester.ensureVisible(filterBtn);
      await tester.pumpAndSettle();
      await tester.tap(filterBtn);
      await tester.pumpAndSettle();

      expect(find.text('Filtros'), findsOneWidget);
      final sheetScroll = find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      final sheetSubtype = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byTooltip('Escolher subtipo'),
      );
      await tester.scrollUntilVisible(
        sheetSubtype,
        150,
        scrollable: sheetScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(sheetSubtype);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Todos os subtipos').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Todos os subtipos').last);
      await tester.pumpAndSettle();

      final genreSelector = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byTooltip('Escolher gênero'),
      );
      await tester.scrollUntilVisible(
        genreSelector,
        150,
        scrollable: sheetScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(genreSelector);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Mistério').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mistério').last);
      await tester.pumpAndSettle();

      final applyBtn = find.text('Aplicar filtros');
      await tester.scrollUntilVisible(applyBtn, 150, scrollable: sheetScroll);
      await tester.pumpAndSettle();
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('wishlist-work-openlibrary:/works/OL99W')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wishlist-work-mal:manga:101')),
        findsNothing,
      );

      // Enable Apenas favoritos in Lista and verify Livros vs Quadrinhos separation and progress preservation.
      await tester.scrollUntilVisible(filterBtn, -250, scrollable: listScroll);
      await tester.ensureVisible(filterBtn);
      await tester.pumpAndSettle();
      await tester.tap(filterBtn);
      await tester.pumpAndSettle();
      final favSheetScroll = find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.tap(find.text('Apenas favoritos'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        applyBtn,
        150,
        scrollable: favSheetScroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(applyBtn);
      await tester.pumpAndSettle();

      // Todos os favoritos separates Livros (1) and Quadrinhos (2, including active favorite comic).
      // The list builds rows lazily, so these headings need not be mounted
      // at the same time on a narrow viewport with enlarged text.
      final booksHeading = find.text('Livros (1)');
      final comicsHeading = find.text('Quadrinhos (2)');
      await tester.scrollUntilVisible(
        booksHeading,
        150,
        scrollable: listScroll,
      );
      await tester.pumpAndSettle();
      expect(booksHeading, findsOneWidget);
      await tester.scrollUntilVisible(
        comicsHeading,
        150,
        scrollable: listScroll,
      );
      await tester.pumpAndSettle();
      expect(comicsHeading, findsOneWidget);

      await chooseDropdown(tester, 'Escolher categoria', 'Quadrinhos');
      expect(comicsHeading, findsWidgets);
      await chooseDropdown(tester, 'Escolher subtipo', 'Webtoons');
      final webtoonRow = find.byKey(
        const ValueKey('library-row-anilist:manga:205'),
      );
      await tester.scrollUntilVisible(webtoonRow, 150, scrollable: listScroll);
      expect(webtoonRow, findsOneWidget);
      expect(
        find.byKey(const ValueKey('library-row-mal:manga:101')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

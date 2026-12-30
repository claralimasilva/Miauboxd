import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/discover_comics.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/manga_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'general search loads the dedicated comic catalog and hides unrelated matches',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(420, 1400);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final catalog = _SearchComicCatalog();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverPage(
              savedIds: const {},
              deferDetails: true,
              catalogOverride: catalog,
              onSelect: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'kleos');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(catalog.searched, contains('kleos'));
      final scroll = find
          .descendant(
            of: find.byKey(const PageStorageKey('discover')),
            matching: find.byType(Scrollable),
          )
          .first;
      final heading = find.text('Quadrinhos — resultados');
      await tester.scrollUntilVisible(heading, 300, scrollable: scroll);
      await tester.pumpAndSettle();
      final shelf = find.byKey(
        const ValueKey('discover-comics-section:book:false:kleos'),
      );
      final entries = tester.widgetList<DiscoverPosterCard>(
        find.descendant(of: shelf, matching: find.byType(DiscoverPosterCard)),
      );
      expect(entries.map((entry) => entry.entry.id), ['applebooks:6449699735']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Todos advances a loaded shelf to newly appended comics', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(420, 1100);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final catalog = _PaginatedDiscoverCatalog();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            savedIds: const {},
            deferDetails: true,
            catalogOverride: catalog,
            onSelect: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = find
        .descendant(
          of: find.byKey(const PageStorageKey('discover')),
          matching: find.byType(Scrollable),
        )
        .first;
    final more = find.byKey(
      const ValueKey('discover-more:book:comics::comics'),
    );
    await tester.scrollUntilVisible(more, 350, scrollable: scroll);
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more.hitTestable());
    await tester.pumpAndSettle();
    expect(catalog.comicLoads, 2);
    final heading = find.text('Quadrinhos — populares');
    await tester.scrollUntilVisible(heading, -250, scrollable: scroll);
    await tester.ensureVisible(heading);
    await tester.pumpAndSettle();
    final shelf = find.byKey(
      const ValueKey('discover-comics-section:book:comics:'),
    );
    final list = find.descendant(
      of: shelf,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ListView && widget.scrollDirection == Axis.horizontal,
      ),
    );
    expect(tester.widget<ListView>(list).controller!.offset, greaterThan(0));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'general shelf advances once to new items, also on late mounting',
    (tester) async {
      var presented = 0;
      Widget host(int count, int token, int? first) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 320,
              child: DiscoverHorizontalShelf(
                key: const PageStorageKey('fixture-shelf'),
                width: 100,
                itemCount: count,
                itemBuilder: (_, i) => Text('Item $i'),
                firstNewIndex: first,
                appendToken: token,
                onPresented: () => presented++,
              ),
            ),
          ),
        ),
      );
      double offset() =>
          tester.widget<ListView>(find.byType(ListView)).controller!.offset;
      await tester.pumpWidget(host(3, 0, null));
      await tester.pumpAndSettle();
      expect(offset(), 0);
      expect(presented, 0);
      await tester.pumpWidget(host(6, 1, 3));
      await tester.pumpAndSettle();
      expect(offset(), greaterThan(0));
      expect(find.text('Item 3').hitTestable(), findsOneWidget);
      expect(presented, 1);
      final controller = tester
          .widget<ListView>(find.byType(ListView))
          .controller!;
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(6, 1, 3));
      await tester.pumpAndSettle();
      expect(offset(), 0);
      expect(presented, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(host(6, 2, 3));
      await tester.pumpAndSettle();
      expect(find.text('Item 3').hitTestable(), findsOneWidget);
      expect(presented, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'selected comics append a second vertical row, general shelf stays horizontal',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(420, 1100);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final catalog = _PaginatedDiscoverCatalog();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverPage(
              savedIds: const {},
              deferDetails: true,
              catalogOverride: catalog,
              onSelect: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scroll = find
          .descendant(
            of: find.byKey(const PageStorageKey('discover')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Quadrinhos — populares'),
        300,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      final shelf = find.byKey(
        const ValueKey('discover-comics-section:book:comics:'),
      );
      final horizontal = find.byWidgetPredicate(
        (widget) =>
            widget is ListView && widget.scrollDirection == Axis.horizontal,
      );
      expect(find.descendant(of: shelf, matching: horizontal), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byTooltip('Escolher categoria'),
        -300,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Escolher categoria'));
      await tester.tap(find.byTooltip('Escolher categoria').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quadrinhos').last);
      await tester.pumpAndSettle();
      final grid = find.descendant(of: shelf, matching: find.byType(GridView));
      expect(grid, findsOneWidget);
      expect(find.descendant(of: shelf, matching: horizontal), findsNothing);
      expect(
        tester.widget<GridView>(grid).childrenDelegate.estimatedChildCount,
        3,
      );
      expect(catalog.comicLoads, 1);
      final more = find.text('Carregar mais');
      await tester.scrollUntilVisible(more, 250, scrollable: scroll);
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      expect(more.hitTestable(), findsOneWidget);
      await tester.tap(more.hitTestable());
      await tester.pumpAndSettle();
      expect(catalog.comicLoads, 2);
      expect(
        tester.widget<GridView>(grid).childrenDelegate.estimatedChildCount,
        6,
      );
      final first = find.byWidgetPredicate(
        (widget) =>
            widget is DiscoverPosterCard && widget.entry.id == 'webtoon',
      );
      final second = find.byWidgetPredicate(
        (widget) =>
            widget is DiscoverPosterCard && widget.entry.id == 'page2-0',
      );
      expect(
        tester.getTopLeft(second).dy,
        greaterThan(tester.getTopLeft(first).dy),
      );
      expect(
        tester.getTopLeft(second).dx,
        closeTo(tester.getTopLeft(first).dx, 0.1),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('uses explicit formats, including overlapping webtoon subtypes', () {
    Set<DiscoverComicSubtype> classify(List<String> labels) =>
        discoverComicSubtypes(
          MediaEntry(
            id: 'fictional',
            title: 'Teste',
            kind: MediaKind.book,
            platforms: labels,
          ),
        );

    expect(classify(['Mangá']), {DiscoverComicSubtype.manga});
    expect(classify(['Manhwa', 'Webtoon', '10 cap.']), {
      DiscoverComicSubtype.manhwa,
      DiscoverComicSubtype.webtoon,
    });
    expect(classify(['Manhua']), {DiscoverComicSubtype.manhua});
    expect(classify(['Comics & Graphic Novels']), {DiscoverComicSubtype.hq});
    expect(classify(['Light Novel', 'Webtoon']), isEmpty);
    expect(classify(['Romance', '10 cap.']), isEmpty);
    expect(classifyMangaPlatforms(), isEmpty);
  });

  test('classifies explicit catalog paths without inferring from topics', () {
    MediaEntry book(List<String> subjects) => MediaEntry(
      id: 'fictional',
      title: 'Teste',
      kind: MediaKind.book,
      genres: subjects,
    );

    expect(
      discoverComicSubtypes(
        book(['Comics & Graphic Novels / Manga / General']),
      ),
      {DiscoverComicSubtype.manga},
    );
    expect(discoverComicSubtypes(book(['Comics & Graphic Novels / General'])), {
      DiscoverComicSubtype.hq,
    });
    expect(
      discoverComicSubtypes(book(['Graphic novels', 'Manhwa', 'Webtoon'])),
      {DiscoverComicSubtype.manhwa, DiscoverComicSubtype.webtoon},
    );
    expect(isDiscoverComic(book(['Manga'])), isFalse);
    expect(isDiscoverComic(book(['Webtoon'])), isFalse);
    expect(
      isDiscoverComic(book(['Graphic novels -- History and criticism'])),
      isFalse,
    );
    expect(
      isDiscoverComic(book(['Graphic novels', 'Literary criticism'])),
      isFalse,
    );
    expect(
      isDiscoverComic(
        book(['Comics & Graphic Novels / Manga / History and criticism']),
      ),
      isFalse,
    );
  });

  test('popular browse rejects ambiguous work-level comic subjects', () {
    final alchemist = MediaEntry(
      id: 'openlibrary:/works/example',
      title: 'O Alquimista',
      kind: MediaKind.book,
      genres: ['Graphic novels', 'Fiction'],
    );
    // A work subject may actually describe an adaptation, not this edition.
    expect(isDiscoverComic(alchemist), isTrue);
    expect(
      discoverComicClassification(
        alchemist,
        allowSubjectEvidence: false,
      ).isComic,
      isFalse,
    );
    final comic = MediaEntry(
      id: 'anilist:manga:42',
      title: 'Quadrinho fictício',
      kind: MediaKind.book,
      platforms: ['Manhwa', 'Webtoon'],
    );
    expect(
      discoverComicClassification(comic, allowSubjectEvidence: false).isComic,
      isTrue,
    );
  });

  test('keeps confirmed comics with no subtype in all comics only', () {
    MediaEntry entry(String format, String country) => MediaEntry(
      id: 'anilist:manga:42',
      title: 'Teste',
      kind: MediaKind.book,
      platforms: classifyMangaPlatforms(
        format: format,
        countryOfOrigin: country,
      ),
    );

    for (final (country, subtype) in [
      ('JP', DiscoverComicSubtype.manga),
      ('KR', DiscoverComicSubtype.manhwa),
      ('CN', DiscoverComicSubtype.manhua),
      ('TW', DiscoverComicSubtype.manhua),
    ]) {
      expect(discoverComicSubtypes(entry('ONE_SHOT', country)), {subtype});
    }
    for (final format in ['ONE_SHOT', 'MANGA']) {
      final confirmed = entry(format, '');
      expect(isDiscoverComic(confirmed), isTrue);
      expect(discoverComicSubtypes(confirmed), isEmpty);
    }
    expect(isDiscoverComic(entry('NOVEL', 'KR')), isFalse);
    expect(isDiscoverComic(entry('', '')), isFalse);
    for (final country in ['JP', 'KR', 'CN', 'TW']) {
      for (final format in ['', 'UNKNOWN']) {
        expect(isDiscoverComic(entry(format, country)), isFalse);
      }
    }
    expect(discoverComicSubtypes(entry('MANGA', 'KR')), {
      DiscoverComicSubtype.manhwa,
    });
    expect(discoverComicSubtypes(entry('MANGA', 'CN')), {
      DiscoverComicSubtype.manhua,
    });
    expect(classifyMangaPlatforms(malType: 'manhwa', countryOfOrigin: 'KR'), [
      'Manhwa',
    ]);
    expect(
      classifyMangaPlatforms(kitsuSubtype: 'manhua', countryOfOrigin: 'CN'),
      ['Manhua'],
    );
    expect(classifyMangaPlatforms(malType: 'manga'), ['Mangá']);
    expect(classifyMangaPlatforms(kitsuSubtype: 'manga'), ['Mangá']);
  });

  test(
    'reuses Open Library subjects and AniList browse without extra requests',
    () async {
      final hosts = <String>[];
      final client = MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'openlibrary.org') {
          expect(
            request.url.queryParameters['fields']!.split(','),
            contains('subject'),
          );
          return http.Response(
            '{"docs":[{"key":"OL23W","title":"Edição fictícia","cover_i":42,"subject":["Graphic novels"]}]}',
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['query'], contains('sort:POPULARITY_DESC'));
        expect(body['query'], contains('format_not:NOVEL'));
        expect(body['variables'], {'page': 1});
        return http.Response(
          '{"data":{"Page":{"media":[{"id":23,"idMal":45,"title":{"romaji":"Fictitious strip"},"format":"MANGA","countryOfOrigin":"CN"}]}}}',
          200,
        );
      });
      addTearDown(client.close);
      final catalog = Catalog(client);

      final hq = (await catalog.popular(MediaKind.book)).single;
      expect(hq.id, 'openlibrary:/works/OL23W');
      expect(hq.poster, 'https://covers.openlibrary.org/b/id/42-M.jpg');
      expect(discoverComicSubtypes(hq), {DiscoverComicSubtype.hq});

      final manhua = (await catalog.discoverComics('')).single;
      expect(manhua.kind, MediaKind.book);
      expect(manhua.id, 'mal:manga:45');
      expect(manhua.externalIds, contains('anilist:manga:23'));
      expect(discoverComicSubtypes(manhua), {DiscoverComicSubtype.manhua});
      expect(hosts, ['openlibrary.org', 'graphql.anilist.co']);
    },
  );

  testWidgets(
    'Descobrir separates reading works and filters comics locally at 320 dp',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 1000);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final catalog = _DiscoverCatalog();
      MediaEntry? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverPage(
              savedIds: const {},
              deferDetails: true,
              catalogOverride: catalog,
              onSelect: (entry) async {
                opened = entry;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> choose(String tooltip, String label) async {
        final selector = find.byTooltip(tooltip);
        await tester.ensureVisible(selector);
        await tester.pumpAndSettle();
        await tester.tap(selector);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(label).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      final cards = find.byType(DiscoverPosterCard);
      Iterable<String> visibleIds() => tester
          .widgetList<DiscoverPosterCard>(cards)
          .map((card) => card.entry.id);
      // The initial general Popular shelf must already request the distinct
      // comic catalog once; subject-only O Alquimista stays in book results.
      expect(catalog.comicLoads, 1);
      final generalScroll = find
          .descendant(
            of: find.byKey(const PageStorageKey('discover')),
            matching: find.byType(Scrollable),
          )
          .first;
      final comicHeader = find.text('Quadrinhos — populares');
      await tester.scrollUntilVisible(
        comicHeader,
        300,
        scrollable: generalScroll,
      );
      await tester.pumpAndSettle();
      final comicShelf = find.byKey(
        const ValueKey('discover-comics-section:book:comics:'),
      );
      final generalComics = tester
          .widgetList<DiscoverPosterCard>(
            find.descendant(of: comicShelf, matching: cards),
          )
          .map((card) => card.entry.id);
      expect(generalComics, containsAll(['webtoon', 'generic']));
      expect(generalComics, isNot(contains('alchemist')));
      await tester.scrollUntilVisible(
        find.byTooltip('Escolher categoria'),
        -300,
        scrollable: generalScroll,
      );
      await tester.pumpAndSettle();
      final initialReadingLoads = catalog.readingLoads;
      await choose('Escolher categoria', 'Quadrinhos');
      expect(catalog.readingLoads, initialReadingLoads);
      expect(visibleIds(), containsAll(['hq', 'webtoon', 'generic']));
      expect(visibleIds(), isNot(contains('alchemist')));
      expect(visibleIds(), isNot(contains('novel')));
      expect(visibleIds(), isNot(contains('unknown')));
      expect(catalog.comicLoads, 1);

      final readingLoads = catalog.readingLoads;
      await choose('Escolher subtipo', 'Webtoons');
      expect(visibleIds(), ['webtoon']);
      expect(catalog.comicLoads, 1);
      expect(catalog.readingLoads, readingLoads);
      await tester.ensureVisible(cards);
      await tester.tap(cards);
      await tester.pumpAndSettle();
      expect(opened, same(_DiscoverCatalog.webtoon));
      expect(tester.takeException(), isNull);
      // The outer ListView lazily removes its header when cards are in view.
      // Scroll back as a reader would before opening the category selector.
      final discoverScroll = find
          .descendant(
            of: find.byKey(const PageStorageKey('discover')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byTooltip('Escolher categoria'),
        -300,
        scrollable: discoverScroll,
      );
      await tester.pumpAndSettle();
      await choose('Escolher categoria', 'Livros');
      expect(visibleIds(), containsAll(['novel', 'unknown', 'alchemist']));
      expect(visibleIds(), isNot(contains('hq')));
      expect(visibleIds(), isNot(contains('webtoon')));
      expect(visibleIds(), isNot(contains('generic')));
      expect(catalog.comicLoads, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Manhwas use their own pages past the former five-page limit', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(430, 1200);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final catalog = _DiscoverCatalog();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            savedIds: const {},
            deferDetails: true,
            catalogOverride: catalog,
            onSelect: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> choose(String tooltip, String label) async {
      await tester.ensureVisible(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose('Escolher categoria', 'Quadrinhos');
    await choose('Escolher subtipo', 'Manhwas');
    expect(catalog.originRequests.length, 1);
    expect(catalog.originRequests.single.$1, 1);
    expect(catalog.originRequests.single.$2, ['KR']);
    expect(find.text('Manhwas — populares'), findsOneWidget);
    for (var page = 2; page <= 6; page++) {
      final more = find.text('Carregar mais');
      final scrollable = find
          .descendant(
            of: find.byKey(const PageStorageKey('discover')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(more, 250, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(catalog.originRequests.last.$1, page);
      expect(catalog.originRequests.last.$2, ['KR']);
    }
    expect(catalog.originRequests.length, 6);
    expect(find.text('Carregar mais'), findsNothing);
    expect(
      find.text('Fim dos resultados disponíveis nesta fonte.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'country-scoped AniList browse uses one request and source pageInfo',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['query'], contains('countryOfOrigin_in:'));
        expect(body['variables'], {
          'page': 6,
          'origins': ['KR'],
        });
        return http.Response(
          '{"data":{"Page":{"pageInfo":{"hasNextPage":false},"media":[{"id":9,"title":{"romaji":"Fictitious"},"format":"MANGA","countryOfOrigin":"KR"}]}}}',
          200,
        );
      });
      addTearDown(client.close);
      final page = await Catalog(client)
          .discoverComicBrowsePage(page: 6, origins: ['KR']);
      expect(calls, 1);
      expect(page.hasNext, isFalse);
      expect(discoverComicSubtypes(page.entries.single), {
        DiscoverComicSubtype.manhwa,
      });
    },
  );

  testWidgets('general charts retain comics from their own book chart', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1100, 1000);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final catalog = _DiscoverCatalog();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            savedIds: const {},
            deferDetails: true,
            catalogOverride: catalog,
            onSelect: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = find
        .descendant(
          of: find.byKey(const PageStorageKey('discover')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.tap(find.byTooltip('Filtros').hitTestable());
    await tester.pumpAndSettle();
    var current = 'Todos os modos';
    for (final (mode, label, chartKey, id) in [
      (
        'Em alta',
        'Quadrinhos — em alta na semana',
        'book:false:trend:',
        'trend-hq',
      ),
      (
        'Lançamentos',
        'Quadrinhos — publicações recentes',
        'book:true:',
        'recent-hq',
      ),
    ]) {
      final chooser = find.widgetWithText(PopupMenuButton<String>, current);
      await tester.scrollUntilVisible(chooser, -300, scrollable: scroll);
      await tester.ensureVisible(chooser);
      await tester.tap(chooser.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(mode).last);
      await tester.pumpAndSettle();
      current = mode;
      await tester.scrollUntilVisible(
        find.text(label),
        300,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      final shelf = find.byKey(ValueKey('discover-comics-section:$chartKey'));
      final ids = tester
          .widgetList<DiscoverPosterCard>(
            find.descendant(
              of: shelf,
              matching: find.byType(DiscoverPosterCard),
            ),
          )
          .map((card) => card.entry.id);
      expect(ids, [id]);
      expect(catalog.comicLoads, 1);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _DiscoverCatalog extends Catalog {
  _DiscoverCatalog() : super(MockClient((_) async => http.Response('', 404)));

  static final webtoon = MediaEntry(
    id: 'webtoon',
    title: 'Webtoon fictício',
    kind: MediaKind.book,
    platforms: ['Manhwa', 'Webtoon'],
    bookEditionYear: '2025',
    progress: 3,
  );

  int comicLoads = 0;
  final originRequests = <(int, List<String>)>[];

  @override
  Future<({List<MediaEntry> entries, bool hasNext})> discoverComicBrowsePage({
    required int page,
    List<String> origins = const [],
  }) async {
    originRequests.add((page, origins));
    if (origins.isNotEmpty) {
      return (
        entries: [
          MediaEntry(
            id: 'korean-page-$page',
            title: 'Manhwa fictício $page',
            kind: MediaKind.book,
            platforms: ['Manhwa'],
          ),
        ],
        hasNext: page < 6,
      );
    }
    return (entries: await discoverComics('', page: page), hasNext: true);
  }

  int readingLoads = 0;

  @override
  Future<List<MediaEntry>> popular(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
    bool recent = false,
    String query = '',
    String language = 'pt-BR',
  }) async {
    if (kind != MediaKind.book) return [];
    readingLoads++;
    return [
      if (recent)
        MediaEntry(
          id: 'recent-hq',
          title: 'Publicação recente fictícia',
          kind: kind,
          platforms: ['HQ'],
        )
      else
        MediaEntry(
          id: 'alchemist',
          title: 'O Alquimista',
          kind: kind,
          genres: ['Graphic novels', 'Fiction'],
        ),
      MediaEntry(
        id: 'novel',
        title: 'Novel fictícia',
        kind: kind,
        platforms: ['Light Novel'],
      ),
      MediaEntry(id: 'unknown', title: 'Mangá no título', kind: kind),
    ];
  }

  @override
  Future<List<MediaEntry>> trending(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
  }) async => kind == MediaKind.book
      ? [
          MediaEntry(
            id: 'trend-hq',
            title: 'Quadrinho em alta fictício',
            kind: kind,
            platforms: ['HQ'],
          ),
        ]
      : [];

  @override
  Future<List<MediaEntry>> discoverComics(String query, {int page = 1}) async {
    comicLoads++;
    return [
      webtoon,
      MediaEntry(
        id: 'hq',
        title: 'HQ fictícia',
        kind: MediaKind.book,
        platforms: ['Comics & Graphic Novels'],
      ),
      MediaEntry(
        id: 'generic',
        title: 'Quadrinho sem origem',
        kind: MediaKind.book,
        platforms: classifyMangaPlatforms(format: 'MANGA'),
      ),
    ];
  }
}

class _PaginatedDiscoverCatalog extends _DiscoverCatalog {
  @override
  Future<List<MediaEntry>> discoverComics(String query, {int page = 1}) async {
    if (page == 1) return super.discoverComics(query, page: page);
    comicLoads++;
    return [
      for (var i = 0; i < 3; i++)
        MediaEntry(
          id: 'page$page-$i',
          title: 'Quadrinho página $page — $i',
          kind: MediaKind.book,
          platforms: ['Mangá'],
        ),
    ];
  }
}

class _SearchComicCatalog extends _DiscoverCatalog {
  final searched = <String>[];

  @override
  Future<List<MediaEntry>> discoverComics(String query, {int page = 1}) async {
    if (query.isEmpty) return super.discoverComics(query, page: page);
    searched.add(query);
    return [
      MediaEntry(
        id: 'mal:manga:987',
        title: 'Unrelated Manga',
        kind: MediaKind.book,
        platforms: ['Mangá'],
      ),
      MediaEntry(
        id: 'applebooks:6449699735',
        title: 'Kleos',
        kind: MediaKind.book,
        genres: ['Comics & Graphic Novels'],
      ),
    ];
  }
}

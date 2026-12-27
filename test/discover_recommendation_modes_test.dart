import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/discover_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

MediaEntry _series(String id, String genre, {double rating = 0}) => MediaEntry(
  id: id,
  title: id,
  kind: MediaKind.series,
  rating: rating,
  genres: [genre],
);

class _SeriesCatalog extends Catalog {
  _SeriesCatalog() : super(MockClient((_) async => http.Response('', 404)));

  final seriesCalls = <(String, int)>[];
  Completer<List<MediaEntry>>? pendingAppend;
  Completer<List<MediaEntry>>? pendingRefresh;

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
    if (kind != MediaKind.series) return [];
    seriesCalls.add((recent ? 'recent' : 'popular', page));
    if (!recent && page == 1 && pendingRefresh != null) {
      return pendingRefresh!.future;
    }
    if (!recent && page > 1 && pendingAppend != null) {
      return pendingAppend!.future;
    }
    return [
      _series('Popular $page', 'Drama'),
      _series('Terror $page', 'Terror'),
    ];
  }

  @override
  Future<List<MediaEntry>> trending(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
  }) async {
    if (kind != MediaKind.series) return [];
    seriesCalls.add(('trending', page));
    return [_series('Em alta $page', 'Drama')];
  }

  @override
  Future<List<MediaEntry>> seriesPremieres({
    String tmdb = '',
    int page = 1,
    bool returning = false,
    DateTime? today,
  }) async {
    seriesCalls.add((returning ? 'seasons' : 'premieres', page));
    return [_series(returning ? 'Temporada $page' : 'Estreia $page', 'Drama')];
  }

  @override
  Future<List<MediaEntry>> discoverComics(String query, {int page = 1}) async =>
      [];
}

void main() {
  test('browse orientation requires both category and chart filters', () {
    expect(discoverUsesHorizontalShelves(category: null, mode: 'all'), isTrue);
    for (final mode in ['popular', 'recent', 'trending', 'recommended']) {
      expect(discoverUsesHorizontalShelves(category: null, mode: mode), isTrue);
      for (final kind in MediaKind.values) {
        expect(
          discoverUsesHorizontalShelves(category: kind, mode: 'all'),
          isTrue,
          reason: kind.name,
        );
        expect(
          discoverUsesHorizontalShelves(category: kind, mode: mode),
          isFalse,
          reason: '${kind.name}:$mode',
        );
      }
    }
    // The dedicated comics view does not have the chart selector.
    expect(
      discoverUsesHorizontalShelves(
        category: MediaKind.book,
        mode: 'all',
        dedicatedComics: true,
      ),
      isFalse,
    );
  });

  testWidgets('selected series Para você ranks only one cached source', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(420, 1100);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      discoverSubscriptionsKey: ['Netflix'],
    });
    FlutterSecureStorage.setMockInitialValues({});
    final catalog = _SeriesCatalog();
    Widget host(List<MediaEntry> library) => MaterialApp(
      home: Scaffold(
        body: DiscoverPage(
          savedIds: const {},
          library: library,
          catalogOverride: catalog,
          deferDetails: true,
          onSelect: (_) async {},
        ),
      ),
    );
    await tester.pumpWidget(host([_series('Conhecida', 'Terror', rating: 5)]));
    await tester.pumpAndSettle();
    expect(find.byType(DiscoverHorizontalShelf), findsWidgets);
    expect(catalog.seriesCalls, [
      ('popular', 1),
      ('trending', 1),
      ('recent', 1),
    ]);
    await tester.tap(find.byTooltip('Filtros').hitTestable());
    await tester.pumpAndSettle();
    Future<void> showFiltersAtTop() async {
      final list = tester.widget<ListView>(
        find.byKey(const PageStorageKey('discover')),
      );
      list.controller!.jumpTo(0);
      await tester.pumpAndSettle();
    }

    Future<void> chooseMode(String current, String next) async {
      await showFiltersAtTop();
      final chooser = find.widgetWithText(PopupMenuButton<String>, current);
      expect(chooser.hitTestable(), findsOneWidget);
      await tester.ensureVisible(chooser);
      await tester.tap(chooser.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.text(next).last);
      await tester.pumpAndSettle();
    }

    await chooseMode('Todos os modos', 'Para você');
    // All categories + one chart remains a horizontal shelf.
    expect(find.byType(DiscoverHorizontalShelf), findsWidgets);

    // The mode chooser also uses the same tooltip. The first filter
    // selects an int category; never tap the String chart menu here.
    await showFiltersAtTop();
    final category = find.byType(PopupMenuButton<int>);
    expect(category.hitTestable(), findsOneWidget);
    await tester.ensureVisible(category);
    await tester.tap(category.hitTestable());
    await tester.pumpAndSettle();
    final seriesOption = find.widgetWithText(PopupMenuItem<int>, 'Séries');
    expect(seriesOption, findsOneWidget);
    await tester.tap(seriesOption);
    await tester.pumpAndSettle();
    expect(find.text('Séries — para você'), findsOneWidget);
    expect(find.byType(DiscoverHorizontalShelf), findsNothing);
    expect(find.text('Séries — populares'), findsNothing);
    expect(find.text('Séries — em alta na semana'), findsNothing);
    expect(find.text('Séries — estreias dos últimos 90 dias'), findsNothing);
    expect(find.text('Séries — novas temporadas'), findsNothing);
    Iterable<String> titles() => tester
        .widgetList<DiscoverPosterCard>(find.byType(DiscoverPosterCard))
        .map((card) => card.entry.title);
    expect(titles(), ['Terror 1', 'Popular 1']);
    expect(catalog.seriesCalls, [
      ('popular', 1),
      ('trending', 1),
      ('recent', 1),
    ]);

    final recalculate = find.text('Recalcular recomendações');
    await tester.ensureVisible(recalculate);
    await tester.tap(recalculate.hitTestable());
    await tester.pumpAndSettle();
    expect(
      find.text('Recomendações atualizadas com a biblioteca atual.'),
      findsOneWidget,
    );
    expect(titles(), ['Terror 1', 'Popular 1']);
    expect(catalog.seriesCalls, [
      ('popular', 1),
      ('trending', 1),
      ('recent', 1),
    ]);

    final discoverList = find.byKey(const PageStorageKey('discover'));
    final beforeStatus = tester
        .widget<ListView>(discoverList)
        .controller!
        .offset;
    await tester.pumpWidget(host([_series('Nova', 'Drama', rating: 5)]));
    await tester.pumpAndSettle();
    // A library update does not reorder the already visible recommendations.
    expect(titles(), ['Terror 1', 'Popular 1']);
    expect(
      tester.widget<ListView>(discoverList).controller!.offset,
      beforeStatus,
    );
    await tester.ensureVisible(recalculate);
    await tester.tap(recalculate.hitTestable());
    await tester.pumpAndSettle();
    expect(titles(), ['Popular 1', 'Terror 1']);
    expect(catalog.seriesCalls, [
      ('popular', 1),
      ('trending', 1),
      ('recent', 1),
    ]);
    // Marking a recommendation as saved removes that card, not the others.
    await tester.pumpWidget(
      host([
        _series('Popular 1', 'Drama', rating: 5),
        _series('Nova', 'Drama', rating: 5),
      ]),
    );
    await tester.pumpAndSettle();
    expect(titles(), ['Terror 1']);
    await tester.pumpWidget(host([]));
    await tester.pumpAndSettle();
    // Refreshing the ranking explicitly restores catalog order.
    await tester.ensureVisible(recalculate);
    await tester.tap(recalculate.hitTestable());
    await tester.pumpAndSettle();
    expect(
      find.text('Séries — populares (sem personalização)'),
      findsOneWidget,
    );
    expect(titles(), ['Popular 1', 'Terror 1']);

    final scroll = find
        .descendant(
          of: find.byKey(const PageStorageKey('discover')),
          matching: find.byType(Scrollable),
        )
        .first;
    Future<void> loadMore(String shelfId) async {
      final more = find.byKey(ValueKey('discover-more:$shelfId'));
      await tester.scrollUntilVisible(more, 250, scrollable: scroll);
      await tester.ensureVisible(more);
      // The horizontal action now sits above its shelf. ensureVisible may
      // jump back to it; paint that position before requiring a hit test.
      await tester.pumpAndSettle();
      expect(more.hitTestable(), findsOneWidget);
      await tester.tap(more.hitTestable());
      await tester.pumpAndSettle();
    }

    await loadMore('series:false::works');
    expect(catalog.seriesCalls, [
      ('popular', 1),
      ('trending', 1),
      ('recent', 1),
      ('popular', 2),
    ]);
    expect(find.byType(DiscoverHorizontalShelf), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Recalcular recomendações'),
      -250,
      scrollable: scroll,
    );
    await chooseMode('Para você', 'Lançamentos');
    expect(catalog.seriesCalls, [
      ('popular', 1),
      ('trending', 1),
      ('recent', 1),
      ('popular', 2),
      ('premieres', 1),
      ('seasons', 1),
    ]);
    expect(find.text('Séries — populares'), findsNothing);
    expect(find.byType(DiscoverHorizontalShelf), findsNothing);
    await loadMore('series:true:premieres::works');
    expect(catalog.seriesCalls, [
      ('popular', 1),
      ('trending', 1),
      ('recent', 1),
      ('popular', 2),
      ('premieres', 1),
      ('seasons', 1),
      ('premieres', 2),
    ]);
    final latestPremiere = find.byWidgetPredicate(
      (widget) =>
          widget is DiscoverPosterCard && widget.entry.id == 'Estreia 2',
    );
    expect(latestPremiere.hitTestable(), findsOneWidget);
    await tester.pumpWidget(host([]));
    await tester.pumpAndSettle();
    expect(latestPremiere.hitTestable(), findsOneWidget);
    expect(
      find.text('Nenhuma nova obra nesta página para este filtro.'),
      findsNothing,
    );
    await loadMore('series:true:seasons::works');
    expect(catalog.seriesCalls.last, ('seasons', 2));
    final latestSeason = find.byWidgetPredicate(
      (widget) =>
          widget is DiscoverPosterCard && widget.entry.id == 'Temporada 2',
    );
    expect(latestSeason.hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(PopupMenuButton<String>, 'Lançamentos'),
      -250,
      scrollable: scroll,
    );
    await chooseMode('Lançamentos', 'Em alta');
    expect(catalog.seriesCalls.last, (
      'seasons',
      2,
    )); // Trending is already cached.
    expect(find.text('Séries — em alta na semana'), findsOneWidget);
    expect(find.text('Séries — populares'), findsNothing);
    await chooseMode('Em alta', 'Todos os modos');
    expect(find.byType(DiscoverHorizontalShelf), findsWidgets);
    final popularShelf = find.byKey(
      const PageStorageKey('discover-horizontal:series:false::works'),
    );
    await tester.scrollUntilVisible(popularShelf, -250, scrollable: scroll);
    await tester.ensureVisible(popularShelf);
    await tester.pumpAndSettle();
    expect(popularShelf, findsOneWidget);
    final beforeAllAppend = catalog.seriesCalls.length;
    await loadMore('series:false::works');
    expect(catalog.seriesCalls.skip(beforeAllAppend), [('popular', 3)]);
    await tester.scrollUntilVisible(popularShelf, -250, scrollable: scroll);
    await tester.ensureVisible(popularShelf);
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: popularShelf,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ListView && widget.scrollDirection == Axis.horizontal,
      ),
    );
    expect(tester.widget<ListView>(list).controller!.offset, greaterThan(0));

    await tester.scrollUntilVisible(
      find.widgetWithText(PopupMenuButton<String>, 'Todos os modos'),
      -250,
      scrollable: scroll,
    );
    await chooseMode('Todos os modos', 'Populares');
    final subscriptions = find.widgetWithText(
      SwitchListTile,
      'Nas minhas assinaturas',
    );
    await tester.ensureVisible(subscriptions);
    await tester.tap(subscriptions.hitTestable());
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(subscriptions).value, isTrue);
    expect(find.byType(DiscoverPosterCard), findsNothing);
    final beforeFilteredAppend = catalog.seriesCalls.length;
    await loadMore('series:false::works');
    expect(catalog.seriesCalls.skip(beforeFilteredAppend), [('popular', 4)]);
    await tester.scrollUntilVisible(subscriptions, -250, scrollable: scroll);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(subscriptions).value, isTrue);
    expect(find.byType(DiscoverPosterCard), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'series append ignores stale filters, retries same page, ends safely',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(420, 1100);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final catalog = _SeriesCatalog();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscoverPage(
              savedIds: const {},
              catalogOverride: catalog,
              deferDetails: true,
              onSelect: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final root = find.byKey(const PageStorageKey('discover'));
      final outer = tester.widget<ListView>(root).controller!;
      final scroll = find
          .descendant(of: root, matching: find.byType(Scrollable))
          .first;
      Future<void> top() async {
        outer.jumpTo(0);
        await tester.pumpAndSettle();
      }

      Future<void> chooseMode(String current, String next) async {
        await top();
        final chooser = find.widgetWithText(PopupMenuButton<String>, current);
        await tester.tap(chooser.hitTestable());
        await tester.pumpAndSettle();
        await tester.tap(find.text(next).last);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('Filtros').hitTestable());
      await tester.pumpAndSettle();
      await chooseMode('Todos os modos', 'Populares');
      expect(find.byType(DiscoverHorizontalShelf), findsWidgets);
      final category = find.byType(PopupMenuButton<int>);
      await tester.ensureVisible(category);
      await tester.tap(category.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<int>, 'Séries'));
      await tester.pumpAndSettle();
      expect(find.byType(DiscoverHorizontalShelf), findsNothing);

      final more = find.byKey(
        const ValueKey('discover-more:series:false::works'),
      );
      Future<void> requestPage() async {
        await tester.scrollUntilVisible(more, 250, scrollable: scroll);
        await tester.ensureVisible(more);
        await tester.tap(more.hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      final stale = Completer<List<MediaEntry>>();
      catalog.pendingAppend = stale;
      await requestPage();
      expect(catalog.seriesCalls.last, ('popular', 2));
      // Change filter while the provider response is still pending.
      await chooseMode('Populares', 'Em alta');
      stale.complete([_series('stale', 'Drama')]);
      await tester.pumpAndSettle();
      expect(find.text('stale'), findsNothing);
      expect(find.text('Séries — em alta na semana'), findsOneWidget);

      await chooseMode('Em alta', 'Populares');
      catalog.pendingAppend = Completer<List<MediaEntry>>();
      await requestPage();
      expect(catalog.seriesCalls.last, ('popular', 2));
      catalog.pendingAppend!.completeError(StateError('fixture'));
      await tester.pumpAndSettle();
      expect(find.text('Tentar novamente'), findsOneWidget);
      final noJump = outer.offset;

      catalog.pendingAppend = Completer<List<MediaEntry>>();
      final retry = find.text('Tentar novamente');
      await tester.ensureVisible(retry);
      await tester.tap(retry.hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(catalog.seriesCalls.last, ('popular', 2));
      catalog.pendingAppend!.complete([]);
      await tester.pumpAndSettle();
      expect(more, findsNothing);
      expect(
        find.text('Fim dos resultados disponíveis nesta fonte.'),
        findsOneWidget,
      );
      expect(find.text('Popular 1'), findsOneWidget);
      expect(find.text('Terror 1'), findsOneWidget);
      expect(outer.offset, lessThanOrEqualTo(noJump + 250));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('retry of cached refresh replaces page one, never appends', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(420, 1100);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final catalog = _SeriesCatalog();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            savedIds: const {},
            catalogOverride: catalog,
            deferDetails: true,
            onSelect: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filtros').hitTestable());
    await tester.pumpAndSettle();
    final chooser = find.widgetWithText(
      PopupMenuButton<String>,
      'Todos os modos',
    );
    await tester.tap(chooser.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Populares').last);
    await tester.pumpAndSettle();
    final category = find.byType(PopupMenuButton<int>);
    await tester.ensureVisible(category);
    await tester.pumpAndSettle();
    await tester.tap(category.hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<int>, 'Séries'));
    await tester.pumpAndSettle();
    List<int> popularPages() => catalog.seriesCalls
        .where((call) => call.$1 == 'popular')
        .map((call) => call.$2)
        .toList();
    expect(popularPages(), [1]);
    final more = find.byKey(
      const ValueKey('discover-more:series:false::works'),
    );
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more.hitTestable());
    await tester.pumpAndSettle();
    expect(popularPages(), [1, 2]);
    expect(find.text('Popular 1'), findsOneWidget);
    expect(find.text('Popular 2'), findsOneWidget);

    catalog.pendingRefresh = Completer<List<MediaEntry>>();
    final indicator = tester.widget<RefreshIndicator>(
      find.byType(RefreshIndicator),
    );
    final refresh = indicator.onRefresh();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(popularPages(), [1, 2, 1]);
    catalog.pendingRefresh!.completeError(StateError('refresh fixture'));
    await tester.pumpAndSettle();
    await refresh;
    expect(find.text('Popular 1'), findsOneWidget);
    expect(find.text('Popular 2'), findsOneWidget);

    catalog.pendingRefresh = Completer<List<MediaEntry>>();
    final retry = find.text('Tentar novamente');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry.hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(popularPages(), [1, 2, 1, 1]);
    expect(find.text('Popular 2'), findsOneWidget);
    catalog.pendingRefresh!.complete([_series('Fresh only', 'Drama')]);
    await tester.pumpAndSettle();
    expect(find.text('Fresh only'), findsOneWidget);
    expect(find.text('Popular 1'), findsNothing);
    expect(find.text('Popular 2'), findsNothing);

    // An append failure must instead retain page one and retry page two.
    catalog.pendingAppend = Completer<List<MediaEntry>>();
    await tester.ensureVisible(more);
    await tester.pumpAndSettle();
    await tester.tap(more.hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    catalog.pendingAppend!.completeError(StateError('append fixture'));
    await tester.pumpAndSettle();
    expect(find.text('Fresh only'), findsOneWidget);
    catalog.pendingAppend = Completer<List<MediaEntry>>();
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry.hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(popularPages(), [1, 2, 1, 1, 2, 2]);
    catalog.pendingAppend!.complete([_series('Next only', 'Drama')]);
    await tester.pumpAndSettle();
    expect(find.text('Fresh only'), findsOneWidget);
    expect(find.text('Next only'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

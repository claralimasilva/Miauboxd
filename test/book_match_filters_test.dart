// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingBookCatalog extends Catalog {
  _RecordingBookCatalog(this.results)
    : super(
        MockClient((_) async => throw StateError('Unexpected network call')),
      );

  final List<MediaEntry> results;
  final queries = <String>[];

  @override
  Future<List<MediaEntry>> search(
    MediaKind kind,
    String query, {
    String omdb = '',
    String rawg = '',
    String tmdb = '',
    int page = 1,
  }) async {
    queries.add(query);
    return List<MediaEntry>.of(results);
  }

  @override
  Future<MediaEntry> details(
    MediaEntry entry, {
    String omdb = '',
    String rawg = '',
    String tmdb = '',
  }) async => entry;
}

MediaEntry _bookFixture({
  String id = 'local-book-1',
  String title = 'Duna',
  String author = 'Frank Herbert',
  String year = '1965',
}) => MediaEntry(
  id: id,
  title: title,
  kind: MediaKind.book,
  bookAuthor: author,
  releaseYear: year,
);

List<MediaEntry> _candidateFixtures() => [
  MediaEntry(
    id: 'openlibrary:/works/OL1W',
    title: 'Duna',
    kind: MediaKind.book,
    bookAuthor: 'Outro Autor',
    bookPublisher: 'Editora Alpha',
    releaseYear: '2021',
    source: 'Open Library',
  ),
  MediaEntry(
    id: 'openlibrary:/works/OL2W',
    title: 'Duna',
    kind: MediaKind.book,
    bookAuthor: 'Frank Herbert',
    bookPublisher: 'Editora Beta',
    releaseYear: '',
    source: 'Open Library',
  ),
  MediaEntry(
    id: 'openlibrary:/works/OL3W',
    title: 'Duna',
    kind: MediaKind.book,
    bookAuthor: 'Frank Herbert',
    bookPublisher: 'Editora Gama',
    releaseYear: '1965',
    source: 'Open Library',
  ),
];

Widget _wrapEmbedded(
  Widget child, {
  ThemeData? theme,
  double textScale = 1.0,
}) => MaterialApp(
  theme: theme,
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: Scaffold(
        body: Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 620,
            height: MediaQuery.sizeOf(context).height * .82,
            child: child,
          ),
        ),
      ),
    ),
  ),
);

Future<void> _expectOrder(
  WidgetTester tester,
  String first,
  String second,
) async {
  final scrollable = find.descendant(
    of: find.byType(ListView),
    matching: find.byType(Scrollable),
  );
  final position = tester.state<ScrollableState>(scrollable).position;
  Future<double> offsetOf(String label) async {
    position.jumpTo(0);
    await tester.pumpAndSettle();
    final item = find.textContaining(label);
    await tester.scrollUntilVisible(item, 80, scrollable: scrollable);
    await tester.pumpAndSettle();
    return position.pixels + tester.getTopLeft(item).dy;
  }

  final firstOffset = await offsetOf(first);
  final secondOffset = await offsetOf(second);
  expect(firstOffset, lessThan(secondOffset));
  position.jumpTo(0);
  await tester.pumpAndSettle();
}

void main() {
  const titleKey = ValueKey('book-match-title-field');
  const authorToggleKey = ValueKey('book-match-author-toggle');
  const yearToggleKey = ValueKey('book-match-year-toggle');
  const authorFieldKey = ValueKey('book-match-author-filter');
  const yearFieldKey = ValueKey('book-match-year-filter');

  testWidgets(
    'starts with author and year toggles off and omits both filters',
    (tester) async {
      final book = _bookFixture();
      final catalog = _RecordingBookCatalog(_candidateFixtures());
      await tester.pumpWidget(
        _wrapEmbedded(
          CatalogScreen(
            embedded: true,
            kind: MediaKind.book,
            query: book.title,
            matchMode: true,
            existingWork: book,
            catalogOverride: catalog,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(find.byKey(titleKey)).controller?.text,
        'Duna',
      );
      expect(
        tester.widget<TextField>(find.byKey(authorFieldKey)).controller?.text,
        'Frank Herbert',
      );
      expect(
        tester.widget<TextField>(find.byKey(yearFieldKey)).controller?.text,
        '1965',
      );
      expect(
        tester.widget<FilterChip>(find.byKey(authorToggleKey)).selected,
        isFalse,
      );
      expect(
        tester.widget<FilterChip>(find.byKey(yearToggleKey)).selected,
        isFalse,
      );

      expect(catalog.queries, ['Duna']);
      expect(find.textContaining('Ano diferente'), findsNothing);
      expect(find.textContaining('Ano desconhecido'), findsNothing);
      await _expectOrder(tester, 'Outro Autor', 'Editora Gama');
      expect(book.bookAuthor, 'Frank Herbert');
      expect(book.releaseYear, '1965');
    },
  );

  testWidgets(
    'toggling options or editing fields does not query until Pesquisar',
    (tester) async {
      final book = _bookFixture();
      final catalog = _RecordingBookCatalog(_candidateFixtures());
      await tester.pumpWidget(
        _wrapEmbedded(
          CatalogScreen(
            embedded: true,
            kind: MediaKind.book,
            query: book.title,
            matchMode: true,
            existingWork: book,
            catalogOverride: catalog,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(catalog.queries, ['Duna']);

      await tester.tap(find.byKey(authorToggleKey));
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.byKey(yearToggleKey));
      await tester.pump(const Duration(seconds: 2));
      await tester.enterText(find.byKey(authorFieldKey), 'F. Herbert');
      await tester.pump(const Duration(seconds: 2));
      await tester.enterText(find.byKey(yearFieldKey), '1966');
      await tester.pump(const Duration(seconds: 2));
      await tester.enterText(find.byKey(titleKey), 'Duna Edição');
      await tester.pump(const Duration(seconds: 2));

      expect(catalog.queries, ['Duna']);
      expect(find.textContaining('Ano diferente'), findsNothing);
      expect(find.text('Pesquisar para aplicar'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Pesquisar'));
      await tester.pumpAndSettle();

      expect(catalog.queries, ['Duna', 'Duna Edição F. Herbert']);
      expect(find.textContaining('Ano diferente'), findsWidgets);
      expect(find.text('Pesquisar para aplicar'), findsNothing);
    },
  );

  testWidgets(
    'each toggle includes only its own field and turning off keeps values',
    (tester) async {
      final book = _bookFixture();
      final catalog = _RecordingBookCatalog(_candidateFixtures());
      await tester.pumpWidget(
        _wrapEmbedded(
          CatalogScreen(
            embedded: true,
            kind: MediaKind.book,
            query: book.title,
            matchMode: true,
            existingWork: book,
            catalogOverride: catalog,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(catalog.queries, ['Duna']);

      // Enable only author filter.
      await tester.tap(find.byKey(authorToggleKey));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Pesquisar'));
      await tester.pumpAndSettle();

      expect(catalog.queries, ['Duna', 'Duna Frank Herbert']);
      expect(find.textContaining('Ano diferente'), findsNothing);
      expect(find.textContaining('Ano desconhecido'), findsNothing);
      await _expectOrder(tester, 'Editora Beta', 'Outro Autor');

      // Disable author (keeping its text) and enable only year filter.
      await tester.tap(find.byKey(authorToggleKey));
      await tester.tap(find.byKey(yearToggleKey));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byKey(authorFieldKey)).controller?.text,
        'Frank Herbert',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Pesquisar'));
      await tester.pumpAndSettle();

      expect(catalog.queries, ['Duna', 'Duna Frank Herbert', 'Duna']);
      await _expectOrder(tester, 'Editora Gama', 'Editora Beta');
      expect(find.textContaining('Ano desconhecido'), findsOneWidget);
      // The third, divergent result can be outside the lazy ListView viewport.
      final resultsScrollable = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.textContaining('Ano diferente'),
        100,
        scrollable: resultsScrollable,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Ano diferente').hitTestable(),
        findsOneWidget,
      );
      await tester.drag(find.byType(ListView), const Offset(0, 1000));
      await tester.pumpAndSettle();

      // Disable year filter (keeping its text) and search again.
      await tester.tap(find.byKey(yearToggleKey));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byKey(yearFieldKey)).controller?.text,
        '1965',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Pesquisar'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Ano diferente'), findsNothing);
      expect(find.textContaining('Ano desconhecido'), findsNothing);
    },
  );

  testWidgets(
    'editing filters and reopening resets toggles without erasing metadata',
    (tester) async {
      final book = _bookFixture();
      final catalog = _RecordingBookCatalog(_candidateFixtures());

      Future<void> openDialog(BuildContext context) => showDialog<MediaEntry>(
        context: context,
        builder: (dialogContext) => Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 620,
            height: MediaQuery.sizeOf(dialogContext).height * .82,
            child: CatalogScreen(
              embedded: true,
              kind: MediaKind.book,
              query: book.title,
              matchMode: true,
              existingWork: book,
              catalogOverride: catalog,
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => openDialog(context),
                child: const Text('Abrir busca'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir busca'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(authorFieldKey), 'Herbert');
      await tester.enterText(find.byKey(yearFieldKey), '1966');
      await tester.tap(find.byKey(authorToggleKey));
      await tester.tap(find.byKey(yearToggleKey));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Pesquisar'));
      await tester.pumpAndSettle();
      expect(catalog.queries.last, 'Duna Herbert');

      // Turning off does not erase edited text.
      await tester.tap(find.byKey(authorToggleKey));
      await tester.tap(find.byKey(yearToggleKey));
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byKey(authorFieldKey)).controller?.text,
        'Herbert',
      );
      expect(
        tester.widget<TextField>(find.byKey(yearFieldKey)).controller?.text,
        '1966',
      );

      // Close and reopen: toggles reset to off and original metadata persists.
      await tester.tap(find.byTooltip('Fechar'));
      await tester.pumpAndSettle();
      expect(book.bookAuthor, 'Frank Herbert');
      expect(book.releaseYear, '1965');

      await tester.tap(find.text('Abrir busca'));
      await tester.pumpAndSettle();

      expect(
        tester.widget<FilterChip>(find.byKey(authorToggleKey)).selected,
        isFalse,
      );
      expect(
        tester.widget<FilterChip>(find.byKey(yearToggleKey)).selected,
        isFalse,
      );
      expect(
        tester.widget<TextField>(find.byKey(authorFieldKey)).controller?.text,
        'Frank Herbert',
      );
      expect(
        tester.widget<TextField>(find.byKey(yearFieldKey)).controller?.text,
        '1965',
      );
      expect(catalog.queries.last, 'Duna');
    },
  );

  testWidgets(
    'layout stays compact and year remains legible on mobile and 320dp 2x',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final app = MiauboxdApp(prefs: prefs);
      final book = _bookFixture();

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final brightness in Brightness.values) {
        final theme = app.theme(brightness);

        // Standard compact mobile (360dp @ 1x): author and year side-by-side.
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapEmbedded(
            CatalogScreen(
              embedded: true,
              kind: MediaKind.book,
              query: book.title,
              matchMode: true,
              existingWork: book,
              catalogOverride: _RecordingBookCatalog(_candidateFixtures()),
            ),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle();

        final authorRect = tester.getRect(find.byKey(authorFieldKey));
        final yearRect = tester.getRect(find.byKey(yearFieldKey));
        expect(authorRect.right, lessThanOrEqualTo(yearRect.left));
        expect(yearRect.width, greaterThanOrEqualTo(100));
        final authorToggle = tester.getRect(find.byKey(authorToggleKey));
        final yearToggle = tester.getRect(find.byKey(yearToggleKey));
        expect(authorToggle.left, closeTo(authorRect.left, 1));
        expect(yearToggle.left, closeTo(yearRect.left, 1));
        expect(authorToggle.bottom, lessThanOrEqualTo(authorRect.top));
        expect(yearToggle.bottom, lessThanOrEqualTo(yearRect.top));
        expect(tester.takeException(), isNull);

        // Narrow mobile at 320dp with 2x text scale: stacks with no overflow.
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapEmbedded(
            CatalogScreen(
              embedded: true,
              kind: MediaKind.book,
              query: book.title,
              matchMode: true,
              existingWork: book,
              catalogOverride: _RecordingBookCatalog(_candidateFixtures()),
            ),
            theme: theme,
            textScale: 2.0,
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(yearFieldKey));
        await tester.pumpAndSettle();
        final narrowAuthor = tester.getRect(find.byKey(authorFieldKey));
        final narrowYear = tester.getRect(find.byKey(yearFieldKey));
        final narrowYearToggle = tester.getRect(find.byKey(yearToggleKey));
        expect(narrowYearToggle.top, greaterThanOrEqualTo(narrowAuthor.bottom));
        expect(narrowYearToggle.bottom, lessThanOrEqualTo(narrowYear.top));
        expect(narrowYear.width, greaterThanOrEqualTo(200));
        expect(tester.takeException(), isNull);
      }
    },
  );
}

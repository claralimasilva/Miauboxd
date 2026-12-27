import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_similar_panel.dart';

MediaEntry _film(
  String id,
  String title, {
  List<String> aliases = const [],
  List<String> genres = const [],
}) => MediaEntry(
  id: id,
  title: title,
  kind: MediaKind.film,
  externalIds: aliases,
  genres: genres,
);

void main() {
  test(
    'one exact Portuguese page, no unrelated provider or ambiguous ID',
    () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        final movie = request.url.path == '/3/movie/42/similar';
        final type = movie ? 'movie' : 'tv';
        final field = movie ? 'title' : 'name';
        final original = movie ? 'original_title' : 'original_name';
        return http.Response(
          jsonEncode({
            'results': [
              {'id': 42, field: 'Obra atual'},
              {
                'id': 7,
                field: 'Título português',
                original: 'Original title',
                'poster_path': '/poster.jpg',
                'media_type': type,
              },
              {'id': 7, field: 'Repetida'},
              {
                'id': 8,
                field: 'Outra categoria',
                'media_type': movie ? 'tv' : 'movie',
              },
              {'id': 9, field: 'Adulto', 'adult': true},
              {'id': -1, field: 'Inválida'},
              {'id': '10', field: 'ID textual'},
              {'id': 11, field: '', original: 'Título original'},
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final catalog = Catalog(client);
      final film = _film('local:42', 'Atual', aliases: ['tmdb:movie:42']);
      final films = await catalog.similarWorks(film, tmdb: 'fixture');
      expect(films.map((entry) => entry.id), ['tmdb:movie:7', 'tmdb:movie:11']);
      expect(films.map((entry) => entry.title), [
        'Título português',
        'Título original',
      ]);
      expect(films.first.poster, 'https://image.tmdb.org/t/p/w342/poster.jpg');
      final series = MediaEntry(
        id: 'tmdb:tv:42',
        title: 'Série',
        kind: MediaKind.series,
      );
      final shows = await catalog.similarWorks(series, tmdb: 'fixture');
      expect(shows.map((entry) => entry.id), ['tmdb:tv:7', 'tmdb:tv:11']);
      expect(shows.every((entry) => entry.kind == MediaKind.series), isTrue);
      final ambiguous = _film(
        'tmdb:movie:42',
        'Ambígua',
        aliases: ['tmdb:movie:43'],
      );
      expect(await catalog.similarWorks(ambiguous, tmdb: 'fixture'), isEmpty);
      expect(
        await catalog.similarWorks(
          MediaEntry(id: 'mal:42', title: 'Anime', kind: MediaKind.anime),
          tmdb: 'fixture',
        ),
        isEmpty,
      );
      expect(requests.map((uri) => uri.path), [
        '/3/movie/42/similar',
        '/3/tv/42/similar',
      ]);
      for (final uri in requests) {
        expect(uri.host, 'api.themoviedb.org');
        expect(uri.queryParameters, {
          'api_key': 'fixture',
          'language': 'pt-BR',
          'page': '1',
        });
      }
    },
  );

  test(
    'book metadata uses one public search, actual overlap and deduplicates',
    () async {
      final calls = <Uri>[];
      final client = MockClient((request) async {
        calls.add(request.url);
        return http.Response(
          jsonEncode({
            'docs': [
              {
                'key': '/works/OL42W',
                'title': 'Current',
                'subject': ['Mystery'],
              },
              {
                'key': '/works/OL7W',
                'title': 'Related',
                'subject': ['Mystery'],
              },
              {
                'key': '/works/OL7W',
                'title': 'Duplicate',
                'subject': ['Mystery'],
              },
              {
                'key': '/works/OL8W',
                'title': 'No evidence',
                'subject': ['Fiction'],
              },
              {
                'key': '/works/OL9W',
                'title': 'Author work',
                'author_name': ['A. Silva'],
              },
              {
                'key': '/works/OL10W',
                'title': 'Current',
                'subject': ['Mystery'],
              },
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final catalog = Catalog(client);
      final current = MediaEntry(
        id: 'openlibrary:/works/OL42W',
        title: 'Current',
        kind: MediaKind.book,
        genres: ['Fiction', 'Mystery'],
        bookAuthor: 'A. Silva',
      );
      final results = await catalog.similarWorks(current);
      expect(results.map((entry) => entry.id), [
        'openlibrary:/works/OL9W',
        'openlibrary:/works/OL7W',
      ]);
      expect(results.every((entry) => entry.source == 'Open Library'), isTrue);
      expect(sharedSimilarAuthor(current, results.first), isTrue);
      expect(sharedSimilarGenres(current, results.last), ['Mystery']);
      expect(calls.single.host, 'openlibrary.org');
      expect(calls.single.path, '/search.json');
      expect(
        calls.single.queryParameters['q'],
        'subject:"Mystery" OR author:"A. Silva"',
      );
      expect(calls.single.queryParameters['limit'], '20');
      expect(
        await catalog.similarWorks(
          MediaEntry(
            id: 'local:private',
            title: 'Private',
            kind: MediaKind.book,
            bookAuthor: 'Personal name',
            genres: ['Mystery'],
          ),
        ),
        isEmpty,
      );
      expect(
        await catalog.similarWorks(
          MediaEntry(
            id: 'mal:manga:42',
            title: 'Comic',
            kind: MediaKind.book,
            genres: ['Mystery'],
          ),
        ),
        isEmpty,
      );
      expect(calls, hasLength(1));
    },
  );

  test(
    'game metadata uses authorized RAWG page and specific actual genres',
    () async {
      final calls = <Uri>[];
      final client = MockClient((request) async {
        calls.add(request.url);
        Map<String, dynamic> row(int id, String title, List<String> genres) => {
          'id': id,
          'name': title,
          'slug': 'game-$id',
          'genres': [
            for (final genre in genres) {'name': genre},
          ],
        };
        return http.Response(
          jsonEncode({
            'results': [
              row(42, 'Current', ['Role-playing games']),
              row(7, 'Related', ['Action', 'Role-playing games']),
              row(8, 'Too generic', ['Action']),
              row(9, 'Unrelated', ['Puzzle']),
              row(7, 'Repeat', ['Role-playing games']),
              row(10, 'Current', ['Role-playing games']),
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final catalog = Catalog(client);
      final source = MediaEntry(
        id: 'steam:100',
        externalIds: ['rawg:42'],
        title: 'Current',
        kind: MediaKind.game,
        genres: ['Action', 'Role-playing games'],
      );
      final results = await catalog.similarWorks(source, rawg: 'fixture');
      expect(results.map((entry) => entry.id), ['rawg:7']);
      expect(sharedSimilarGenres(source, results.single), [
        'Action',
        'Role-playing games',
      ]);
      expect(calls.single.host, 'api.rawg.io');
      expect(calls.single.path, '/api/games');
      expect(calls.single.queryParameters, {
        'key': 'fixture',
        'page': '1',
        'page_size': '15',
        'ordering': '-added',
      });
      expect(
        await catalog.similarWorks(
          MediaEntry(id: 'rawg:3', title: 'No genres', kind: MediaKind.game),
          rawg: 'fixture',
        ),
        isEmpty,
      );
      expect(calls, hasLength(1));
    },
  );

  testWidgets('book and game drawers have truthful source text', (
    tester,
  ) async {
    final books = MediaEntry(
      id: 'openlibrary:/works/OL42W',
      title: 'Book',
      kind: MediaKind.book,
      bookAuthor: 'A. Silva',
    );
    final related = MediaEntry(
      id: 'openlibrary:/works/OL7W',
      title: 'Other book',
      kind: MediaKind.book,
      bookAuthor: 'A. Silva',
      source: 'Open Library',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkSimilarPanel(
            entry: books,
            loadSimilar: (_) async => [related],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ver similares'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Open Library ·'), findsOneWidget);
    expect(find.textContaining('Autor: A. Silva'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkSimilarPanel(
            entry: MediaEntry(
              id: 'rawg:42',
              kind: MediaKind.game,
              title: 'Game',
              genres: ['Puzzle'],
            ),
            loadSimilar: (_) async => [],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ver similares'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nenhum jogo com gêneros'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'collapsed drawer loads once, reopens cache and selects exact work',
    (tester) async {
      final current = _film('local:42', 'Atual', aliases: ['tmdb:movie:42']);
      final match = _film('tmdb:movie:7', 'Título português');
      final pending = Completer<List<MediaEntry>>();
      int calls = 0;
      final opened = <MediaEntry>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const Text('Elenco'),
                  WorkSimilarPanel(
                    entry: current,
                    loadSimilar: (entry) {
                      expect(identical(entry, current), isTrue);
                      calls++;
                      return pending.future;
                    },
                    onOpenWork: (entry) async => opened.add(entry),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('Obras similares'), findsOneWidget);
      expect(find.text('Título português'), findsNothing);
      expect(calls, 0);
      await tester.tap(find.text('Ver similares'));
      await tester.pump();
      expect(calls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('Ocultar similares'));
      await tester.pump();
      pending.complete([
        _film('tmdb:movie:42', 'A própria obra'),
        match,
        _film('tmdb:movie:7', 'Repetida'),
        MediaEntry(id: 'tmdb:tv:9', title: 'Série', kind: MediaKind.series),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Título português'), findsNothing);
      await tester.tap(find.text('Ver similares'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Título português'), findsOneWidget);
      expect(find.text('A própria obra'), findsNothing);
      expect(find.text('Repetida'), findsNothing);
      expect(find.text('Série'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('similar-work:tmdb:movie:7')));
      await tester.pumpAndSettle();
      expect(opened.single, same(match));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'similar drawer reveals itself in the parent vertical scroll and scrolls cards horizontally',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 480);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final scroll = ScrollController(initialScrollOffset: 250);
      addTearDown(scroll.dispose);
      final current = _film(
        'tmdb:movie:42',
        'Atual',
        genres: [
          ' Suspense ',
          'Drama',
          'Mistério',
          'Aventura',
          'Comédia',
          'Romance',
        ],
      );
      final candidates = [
        for (var i = 1; i <= 12; i++)
          _film(
            'tmdb:movie:$i',
            'Obra $i',
            genres: i == 1
                ? [
                    'suspense',
                    'Drama',
                    'Mistério',
                    'Aventura',
                    'Comédia',
                    'Romance',
                    'Suspense',
                  ]
                : i == 3
                ? const ['Drama']
                : const ['Fantasia'],
          ),
      ];
      var calls = 0;
      final opened = <MediaEntry>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  const SizedBox(height: 470),
                  WorkSimilarPanel(
                    entry: current,
                    loadSimilar: (_) async {
                      calls++;
                      return candidates;
                    },
                    onOpenWork: (entry) async => opened.add(entry),
                  ),
                  const SizedBox(height: 400),
                ],
              ),
            ),
          ),
        ),
      );
      expect(calls, 0);
      final header = find.text('Obras similares');
      final previous = tester.getTopLeft(header).dy;
      expect(previous, greaterThan(100));
      await tester.tap(find.text('Ver similares'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(scroll.offset, greaterThan(250));
      expect(tester.getTopLeft(header).dy, lessThan(previous));
      expect(find.byType(Scrollable), findsNWidgets(2));
      expect(
        tester
            .widgetList<Scrollable>(find.byType(Scrollable))
            .map((scrollable) => scrollable.axisDirection),
        containsAll([AxisDirection.down, AxisDirection.right]),
      );
      final first = find.byKey(const ValueKey('similar-work:tmdb:movie:1'));
      final second = find.byKey(const ValueKey('similar-work:tmdb:movie:2'));
      final fourth = find.byKey(const ValueKey('similar-work:tmdb:movie:4'));
      final last = find.byKey(const ValueKey('similar-work:tmdb:movie:12'));
      expect(tester.getTopLeft(second).dy, tester.getTopLeft(first).dy);
      expect(
        tester.getTopLeft(second).dx,
        greaterThan(tester.getTopLeft(first).dx),
      );
      expect(tester.getTopLeft(fourth).dy, tester.getTopLeft(first).dy);
      expect(
        tester.getTopLeft(fourth).dx,
        greaterThan(tester.getTopLeft(second).dx),
      );
      expect(tester.getSize(first).aspectRatio, closeTo(2 / 3, .01));
      final shortSummary = find.text('Em comum: Drama');
      expect(shortSummary, findsOneWidget);
      final shortText = tester.widget<Text>(shortSummary);
      final summaryContext = tester.element(shortSummary);
      // The test font can be wider than a device font. At 101 dp per card,
      // even the short phrase can exceed two lines. Assert the branch using
      // the actual width and text metrics, not a guessed character count.
      final shortPainter = TextPainter(
        text: TextSpan(text: shortText.data, style: shortText.style),
        textDirection: Directionality.of(summaryContext),
        textScaler: MediaQuery.textScalerOf(summaryContext),
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: tester.getSize(first).width);
      final shortOverflow = shortPainter.didExceedMaxLines;
      shortPainter.dispose();
      expect(shortText.maxLines, shortOverflow ? 1 : 2);
      expect(
        find.byKey(const ValueKey('similar-reason:tmdb:movie:3')),
        shortOverflow ? findsOneWidget : findsNothing,
      );
      final longSummary = find.text(
        'Em comum: suspense, Drama, Mistério, Aventura, Comédia, Romance',
      );
      expect(tester.widget<Text>(longSummary).maxLines, 1);
      expect(tester.getSize(first), tester.getSize(second));
      final firstReason = find.byKey(
        const ValueKey('similar-reason:tmdb:movie:1'),
      );
      final secondReason = find.byKey(
        const ValueKey('similar-reason:tmdb:movie:2'),
      );
      Future<void> openReason(Finder reason) async {
        expect(reason, findsOneWidget);
        // The entire strip is built, but a reason below a cover can still
        // be outside the enclosing work-page viewport. Reveal its actual
        // button before requiring a successful hit test.
        final link = find.descendant(
          of: reason,
          matching: find.text('Ver mais'),
        );
        expect(link, findsOneWidget);
        await Scrollable.ensureVisible(tester.element(link), alignment: .5);
        await tester.pumpAndSettle();
        expect(link.hitTestable(), findsOneWidget);
        await tester.tap(link.hitTestable());
        await tester.pumpAndSettle();
      }

      await openReason(firstReason);
      expect(find.text('Por que é similar?'), findsOneWidget);
      expect(
        find.text(
          'Gêneros em comum: suspense, Drama, Mistério, Aventura, Comédia, Romance.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('não informa o motivo específico'),
        findsOneWidget,
      );
      expect(opened, isEmpty);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      await openReason(secondReason);
      expect(
        find.textContaining('não informa o motivo específico'),
        findsOneWidget,
      );
      expect(find.textContaining('Gêneros em comum:'), findsNothing);
      expect(opened, isEmpty);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsNothing);
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      await tester.tap(last.hitTestable());
      await tester.pumpAndSettle();
      expect(opened.single, same(candidates.last));
      expect(calls, 1);
      await tester.ensureVisible(header);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ocultar similares'));
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      await tester.tap(find.text('Ver similares'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(first, findsOneWidget);
      // A wider viewport proves the short-summary branch independently of
      // whether it fitted with the narrow test font. Still no new lookup.
      tester.view.physicalSize = const Size(560, 480);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(shortSummary).maxLines, 2);
      expect(
        find.byKey(const ValueKey('similar-reason:tmdb:movie:3')),
        findsNothing,
      );
      expect(firstReason, findsOneWidget);
      expect(secondReason, findsOneWidget);
      final emptyLink = find.descendant(
        of: secondReason,
        matching: find.text('Ver mais'),
      );
      expect(
        tester.getTopLeft(emptyLink).dy,
        tester.getTopLeft(secondReason).dy,
      );
      expect(tester.widget<Text>(longSummary).maxLines, 1);
      expect(calls, 1);

      // Accessibility text preserves the horizontal strip within the same
      // outer vertical scroll and the same cached result set.
      tester.view.physicalSize = const Size(320, 480);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpAndSettle();
      final third = find.byKey(const ValueKey('similar-work:tmdb:movie:3'));
      expect(tester.getTopLeft(second).dy, tester.getTopLeft(first).dy);
      expect(tester.getTopLeft(third).dy, tester.getTopLeft(first).dy);
      expect(
        tester.getTopLeft(third).dx,
        greaterThan(tester.getTopLeft(second).dx),
      );
      expect(find.byType(Scrollable), findsNWidgets(2));
      expect(calls, 1);
      expect(tester.takeException(), isNull);

      // The header itself must wrap and remain operable at 320 dp / 2×,
      // not push the control beyond the right edge of the viewport.
      final hide = find.text('Ocultar similares');
      await tester.ensureVisible(hide);
      await tester.pumpAndSettle();
      expect(hide.hitTestable(), findsOneWidget);
      final hideBounds = tester.getRect(hide);
      expect(hideBounds.left, greaterThanOrEqualTo(0));
      expect(hideBounds.right, lessThanOrEqualTo(320));
      await tester.tap(hide.hitTestable());
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      final show = find.text('Ver similares');
      await tester.ensureVisible(show);
      await tester.pumpAndSettle();
      expect(show.hitTestable(), findsOneWidget);
      await tester.tap(show.hitTestable());
      await tester.pumpAndSettle();
      expect(first, findsOneWidget);
      expect(calls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stale result cannot populate a different work; error retry works',
    (tester) async {
      final old = Completer<List<MediaEntry>>();
      final failed = Completer<List<MediaEntry>>();
      final retried = Completer<List<MediaEntry>>();
      final calls = <String>[];
      Widget host(MediaEntry entry) => MaterialApp(
        home: Scaffold(
          body: WorkSimilarPanel(
            entry: entry,
            loadSimilar: (entry) {
              calls.add(entry.id);
              return entry.id == 'tmdb:movie:1'
                  ? old.future
                  : calls.length == 2
                  ? failed.future
                  : retried.future;
            },
          ),
        ),
      );
      await tester.pumpWidget(host(_film('tmdb:movie:1', 'Primeira')));
      await tester.tap(find.text('Ver similares'));
      await tester.pump();
      await tester.pumpWidget(host(_film('tmdb:movie:2', 'Segunda')));
      await tester.pumpAndSettle();
      expect(find.text('Ver similares'), findsOneWidget);
      old.complete([_film('tmdb:movie:3', 'Resposta antiga')]);
      await tester.pumpAndSettle();
      expect(find.text('Resposta antiga'), findsNothing);
      await tester.tap(find.text('Ver similares'));
      await tester.pump();
      failed.completeError(const CatalogException('Fonte indisponível'));
      await tester.pumpAndSettle();
      expect(
        find.text('Não foi possível carregar obras similares.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Tentar novamente'));
      await tester.pump();
      retried.complete([]);
      await tester.pumpAndSettle();
      expect(
        find.text('Nenhuma obra similar disponível no TMDB.'),
        findsOneWidget,
      );
      expect(find.text('Resposta antiga'), findsNothing);
      expect(calls, ['tmdb:movie:1', 'tmdb:movie:2', 'tmdb:movie:2']);
      expect(tester.takeException(), isNull);
    },
  );
}

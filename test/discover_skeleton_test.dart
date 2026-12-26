import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/loading_skeleton.dart';
import 'package:miauboxd/library.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The raw BookCatalog has a real-time provider throttle. These widget
// fixtures exercise navigation and explicit search, not that queue (covered by
// BookCatalog tests). Keep every other request on the original MockClient and
// count every synthetic book chart dispatch as well.
class _ImmediateBookCharts extends BookCatalog {
  _ImmediateBookCharts(super.client, {this.onBookRequest})
    : super(specializedSources: true);

  final void Function()? onBookRequest;

  @override
  Future<List<BookEdition>> discover(
    BookDiscovery chart, {
    int page = 1,
  }) async {
    onBookRequest?.call();
    return [];
  }
}

Catalog _immediateBookCatalog(
  http.Client client, {
  void Function()? onBookRequest,
}) => Catalog(
  client,
  books: _ImmediateBookCharts(client, onBookRequest: onBookRequest),
);

Future<void> _choosePopular(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Filtros').hitTestable());
  await tester.pumpAndSettle();
  final chooser = find.widgetWithText(
    PopupMenuButton<String>,
    'Todos os modos',
  );
  await tester.ensureVisible(chooser);
  await tester.tap(chooser.hitTestable());
  await tester.pumpAndSettle();
  await tester.tap(find.text('Populares').last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('discovery poster shows only title and opens details', (
    tester,
  ) async {
    var opens = 0;
    final entry = MediaEntry(
      id: 'test',
      title: 'Duna',
      kind: MediaKind.film,
      externalRating: 'TMDB 8/10',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 120,
              height: 180,
              child: DiscoverPosterCard(entry: entry, onTap: () => opens++),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Duna'), findsOneWidget);
    expect(find.text('TMDB 8/10'), findsNothing);
    expect(find.byIcon(Icons.add_circle_outline_rounded), findsNothing);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    await tester.tap(find.text('Duna'));
    expect(opens, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('skeleton reserves carousel space in both themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(body: DiscoverSkeleton()),
        ),
      );
      final poster = tester.getSize(find.byType(SkeletonBlock).first);
      expect(poster.height / poster.width, closeTo(1.5, 0.01));
      expect(
        tester.getSize(find.byType(DiscoverSkeleton)).height,
        poster.height,
      );
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets(
    'returning to discovery keeps loaded results without new requests',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      var calls = 0;
      final catalog = _immediateBookCatalog(
        MockClient((_) async {
          calls++;
          return http.Response(
            '{"data":{"Page":{"media":[{"id":1,"idMal":1,"title":{"romaji":"Cached Anime"},"episodes":12}]}}}',
            200,
          );
        }),
        onBookRequest: () => calls++,
      );
      final controller = PageController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PageView(
              controller: controller,
              children: [
                DiscoverPage(
                  catalogOverride: catalog,
                  savedIds: const {},
                  onSelect: (MediaEntry entry) async {},
                ),
                const Center(child: Text('Other tab')),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final initial = calls;
      await _choosePopular(tester);
      expect(find.text('Cached Anime'), findsOneWidget);
      expect(calls, initial);
      expect(initial, greaterThan(0));
      controller.jumpToPage(1);
      await tester.pumpAndSettle();
      controller.jumpToPage(0);
      await tester.pumpAndSettle();
      expect(find.text('Cached Anime'), findsOneWidget);
      expect(calls, initial);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
      catalog.client.close();
    },
  );
  testWidgets('discovery searches only after explicit submission', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    var calls = 0;
    final catalog = _immediateBookCatalog(
      MockClient((_) async {
        calls++;
        return http.Response(
          '{"data":{"Page":{"media":[{"id":1,"idMal":1,"title":{"romaji":"Anime"},"episodes":12}]}}}',
          200,
        );
      }),
      onBookRequest: () => calls++,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            catalogOverride: catalog,
            savedIds: const {},
            onSelect: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final initial = calls;
    expect(initial, greaterThan(0));
    await tester.enterText(find.byType(TextField).first, 'Anime');
    await tester.pump(const Duration(seconds: 2));
    expect(calls, initial);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(calls, greaterThan(initial));
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.client.close();
  });

  testWidgets('slow anime section does not show a global progress bar', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'tmdb': 'test', 'rawg': 'test'});
    final pending = Completer<http.Response>();
    final catalog = _immediateBookCatalog(
      MockClient((request) async {
        if (request.url.host == 'graphql.anilist.co') return pending.future;
        return http.Response('{"results":[]}', 200);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            catalogOverride: catalog,
            savedIds: const {},
            onSelect: (_) async {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    // All-mode now has more earlier shelves. Find the pending anime section
    // rather than assuming it was mounted on the first viewport.
    final scroll = find
        .descendant(
          of: find.byKey(const PageStorageKey('discover')),
          matching: find.byType(Scrollable),
        )
        .first;
    final animeSkeleton = find.byKey(
      const ValueKey('discover-skeleton:anime:false:'),
    );
    await tester.scrollUntilVisible(animeSkeleton, 300, scrollable: scroll);
    await tester.ensureVisible(animeSkeleton);
    await tester.pump();
    expect(pending.isCompleted, isFalse);
    expect(animeSkeleton, findsOneWidget);
    final skeletonRect = tester.getRect(animeSkeleton);
    final viewportRect = tester.getRect(
      find.byKey(const PageStorageKey('discover')),
    );
    expect(skeletonRect.width, greaterThan(0));
    expect(skeletonRect.height, greaterThan(0));
    expect(viewportRect.contains(skeletonRect.center), isTrue);
    expect(find.byType(DiscoverSkeleton), findsWidgets);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    pending.complete(
      http.Response(
        '{"data":{"Page":{"media":[{"id":1,"idMal":1,"title":{"romaji":"Anime"},"episodes":12}]}}}',
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(animeSkeleton, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.client.close();
  });

  testWidgets('repeated selection opens only one work while loading', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    FlutterSecureStorage.setMockInitialValues({});
    final pending = Completer<void>();
    var opens = 0;
    final catalog = Catalog(
      MockClient(
        (_) async => http.Response(
          '{"data":{"Page":{"media":[{"id":1,"idMal":1,"title":{"romaji":"Cached Anime"},"episodes":12}]}}}',
          200,
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DiscoverPage(
            catalogOverride: catalog,
            savedIds: const {},
            deferDetails: true,
            onSelect: (_) async {
              opens++;
              await pending.future;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _choosePopular(tester);
    final title = find.text('Cached Anime');
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    expect(title.hitTestable(), findsOneWidget);
    await tester.tap(title);
    await tester.tap(title);
    await tester.tap(title);
    expect(opens, 1);
    pending.complete();
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(opens, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.client.close();
  });

  testWidgets('work details skeleton is dismissible in both themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const WorkDetailsSkeleton(),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(WorkDetailsSkeleton), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      expect(find.byType(WorkDetailsSkeleton), findsNothing);
    }
  });
}

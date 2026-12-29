// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/discover_section_heading.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _GrayCatalog extends Catalog {
  _GrayCatalog() : super(MockClient((_) async => http.Response('{}', 200)));
  Completer<List<MediaEntry>>? films;
  List<MediaEntry> rows(MediaKind kind, String query) => List.generate(
    6,
    (idx) => MediaEntry(
      id: '${kind.name}:$idx',
      title: query.isEmpty
          ? 'Obra ${kind.name} $idx'
          : idx == 0
          ? query
          : '$query $idx',
      kind: kind,
    ),
  );
  @override
  Future<List<MediaEntry>> popular(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
    bool recent = false,
    String query = '',
    String language = 'pt-BR',
  }) async => rows(kind, query);
  @override
  Future<List<MediaEntry>> search(
    MediaKind kind,
    String query, {
    String omdb = '',
    String rawg = '',
    String tmdb = '',
    int page = 1,
  }) async => (kind == MediaKind.film && films != null)
      ? await films!.future
      : rows(kind, query);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('all-media search and async reorder in ${brightness.name}', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(433, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _GrayCatalog();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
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
      Future<void> auditScroll() async {
        for (var i = 0; i < 9; i++) {
          await tester.drag(
            find.byKey(const PageStorageKey('discover')),
            const Offset(0, -450),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(ErrorWidget), findsNothing);
        }
        final parent = find
            .descendant(
              of: find.byKey(const PageStorageKey('discover')),
              matching: find.byType(Scrollable),
            )
            .first;
        expect(
          tester.state<ScrollableState>(parent).position.maxScrollExtent,
          lessThan(6000),
        );
        tester.state<ScrollableState>(parent).position.jumpTo(0);
        await tester.pumpAndSettle();
        // All-media mode is horizontal even after a search. Keep every
        // section's action at its heading; do not add a second button row.
        final more = find.widgetWithText(TextButton, 'Carregar mais');
        expect(more, findsWidgets);
        expect(
          find
              .descendant(
                of: find.byType(DiscoverSectionHeading),
                matching: more,
              )
              .evaluate()
              .length,
          more.evaluate().length,
        );
      }

      await auditScroll();
      catalog.films = Completer<List<MediaEntry>>();
      final field = find.byType(TextField).first;
      await tester.enterText(field, 'magia');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.drag(
        find.byKey(const PageStorageKey('discover')),
        const Offset(0, -690),
      );
      await tester.pump();
      catalog.films!.complete(catalog.rows(MediaKind.film, 'magia'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await auditScroll();
      await tester.pumpWidget(const SizedBox.shrink());
      catalog.client.close();
    });
  }
}

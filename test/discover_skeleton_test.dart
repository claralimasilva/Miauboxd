// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';
import 'package:http/testing.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

void main() {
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
      expect(tester.getSize(find.byType(DiscoverSkeleton)).height, 230);
      expect(find.byType(Card), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets(
    'returning to discovery keeps loaded results without new requests',
    (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      var calls = 0;
      final catalog = Catalog(
        MockClient((_) async {
          calls++;
          return http.Response(
            '{"data":[{"mal_id":1,"title":"Cached Anime","episodes":12}]}',
            200,
          );
        }),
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
      expect(find.text('Cached Anime'), findsOneWidget);
      final initial = calls;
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
}

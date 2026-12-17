// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('home category preview expands on demand', (tester) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final entries = [
      for (var i = 1; i <= 7; i++)
        MediaEntry(
          id: 'manual:film:$i',
          title: 'Filme $i',
          kind: MediaKind.film,
          status: MediaStatus.active,
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(prefs: prefs, initialEntries: entries),
      ),
    );
    await tester.pumpAndSettle();
    final homeScroll = find
        .descendant(
          of: find.byKey(const PageStorageKey<int>(0)),
          matching: find.byType(Scrollable),
        )
        .first;
    final more = find.byKey(const ValueKey('preview-0:works:film'));
    await tester.scrollUntilVisible(
      more,
      300,
      maxScrolls: 30,
      scrollable: homeScroll,
    );
    expect(find.text('Filme 7'), findsNothing);
    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Filme 7'),
      300,
      maxScrolls: 30,
      scrollable: homeScroll,
    );
    expect(find.text('Filme 7'), findsOneWidget);
  });
}

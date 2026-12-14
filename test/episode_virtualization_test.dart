// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/episode_list.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('long manual anime builds only nearby episode tiles', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        home: EpisodeListPage(
          entry: MediaEntry(
            id: 'manual:long',
            title: 'Long anime',
            kind: MediaKind.anime,
            total: 1000,
          ),
          prefs: prefs,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Episódios'));
    await tester.pumpAndSettle();
    expect(find.text('E1 · Episódio 1'), findsOneWidget);
    expect(
      find.text('E1000 · Episódio 1000', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.byType(ListTile, skipOffstage: false).evaluate().length,
      lessThan(40),
    );
    expect(tester.takeException(), isNull);
  });
}

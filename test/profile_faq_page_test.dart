// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/profile_faq_page.dart';

void main() {
  testWidgets('FAQ expands activity date instructions without network', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: ProfileFaqPage()));
    final question = find.text('Como corrijo a data em que assisti ou joguei?');
    expect(question, findsOneWidget);
    await tester.tap(question);
    await tester.pumpAndSettle();
    expect(find.textContaining('Corrigir data'), findsOneWidget);
    await tester.tap(question);
    await tester.pumpAndSettle();
    expect(find.textContaining('Corrigir data'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('FAQ distinguishes card-only date changes from saved history', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(theme: ThemeData.dark(), home: const ProfileFaqPage()),
    );
    final question = find.text('Posso mudar a data apenas no card?');
    await tester.scrollUntilVisible(question, 150);
    await tester.tap(question);
    await tester.pumpAndSettle();
    expect(find.textContaining('Isso não altera o Diário.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

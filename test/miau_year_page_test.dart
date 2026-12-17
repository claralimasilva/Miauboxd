// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:miauboxd/miau_year_page.dart';

void main() {
  testWidgets('offline stories, private share consent and summary navigation', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        home: MiauYearPage(entries: const [], prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Patinhas do Ano'), findsWidgets);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('Próximo'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Meus destaques'), findsOneWidget);
    final share = find.ancestor(
      of: find.text('Compartilhar card'),
      matching: find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    expect(tester.widget<FilledButton>(share).onPressed, isNull);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(share).onPressed, isNotNull);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('Próximo'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Meu ano em um card'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Próximo',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
}

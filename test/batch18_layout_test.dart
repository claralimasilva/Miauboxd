// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/emotions.dart';
import 'package:miauboxd/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('emotion cards have equal sizes in two centered rows', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      for (final width in [240.0, 340.0]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: EmotionPicker(selected: 'love', onChanged: (_) {}),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final chips = find.byType(ChoiceChip);
        expect(chips, findsNWidgets(6));
        final first = tester.getRect(chips.at(0));
        for (var i = 1; i < 6; i++) {
          expect(tester.getSize(chips.at(i)), first.size);
        }
        expect(
          tester.getTopLeft(chips.at(0)).dy,
          tester.getTopLeft(chips.at(2)).dy,
        );
        expect(
          tester.getTopLeft(chips.at(3)).dy,
          tester.getTopLeft(chips.at(5)).dy,
        );
        expect(tester.getTopLeft(chips.at(3)).dx, first.left);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('emotion selection can be changed and cleared', (tester) async {
    var selected = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => EmotionPicker(
              selected: selected,
              onChanged: (value) => setState(() => selected = value),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'Amei'));
    await tester.pumpAndSettle();
    expect(selected, 'love');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Raiva'));
    await tester.pumpAndSettle();
    expect(selected, 'angry');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Raiva'));
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('release calendar aligns with right list margin', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    final button = find.ancestor(
      of: find.text('Lançamentos'),
      matching: find.byType(OutlinedButton),
    );
    expect(button, findsOneWidget);
    final list = find.ancestor(of: button, matching: find.byType(ListView));
    expect(list, findsOneWidget);
    expect(
      tester.getRect(list).right - tester.getRect(button).right,
      closeTo(16, 1),
    );
  });
}

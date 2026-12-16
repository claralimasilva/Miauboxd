// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/emotions.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('large text reflows emotion choices into two columns', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: EmotionPicker(selected: 'love', onChanged: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chips = find.byType(ChoiceChip);
    expect(chips, findsNWidgets(6));
    expect(
      tester.getTopLeft(chips.at(0)).dy,
      tester.getTopLeft(chips.at(1)).dy,
    );
    expect(
      tester.getTopLeft(chips.at(2)).dy,
      greaterThan(tester.getTopLeft(chips.at(0)).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only stars wrap in a narrow card', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(width: 90, child: RatingStars(rating: 4.5)),
          ),
        ),
      ),
    );
    expect(find.byType(RatingStars), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact navigation keeps all destination labels available', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(bar.labelBehavior, NavigationDestinationLabelBehavior.alwaysHide);
    expect(bar.destinations.cast<NavigationDestination>().map((d) => d.label), [
      'Início',
      'Descobrir',
      'Lista',
      'Diário',
      'Ajustes',
    ]);
    expect(tester.takeException(), isNull);
  });

  test('high contrast themes preserve palette and dark mode', () async {
    SharedPreferences.setMockInitialValues({});
    final app = MiauboxdApp(prefs: await SharedPreferences.getInstance());
    for (final palette in MiauPalette.values) {
      for (final brightness in Brightness.values) {
        final theme = app.theme(
          brightness,
          palette: palette,
          highContrast: true,
        );
        final foreground = theme.colorScheme.onPrimary.computeLuminance();
        final background = theme.colorScheme.primary.computeLuminance();
        final ratio = foreground > background
            ? (foreground + .05) / (background + .05)
            : (background + .05) / (foreground + .05);
        expect(ratio, greaterThanOrEqualTo(4.5));
        expect(theme.brightness, brightness);
      }
    }
  });
}

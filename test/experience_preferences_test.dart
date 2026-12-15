// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/experience_preferences.dart';
import 'package:miauboxd/empty_library.dart';
import 'package:miauboxd/library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'all palettes have distinct backgrounds and retain light/dark modes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final app = MiauboxdApp(prefs: await SharedPreferences.getInstance());
      expect(MiauPalette.values.length, 6);
      final light = <Color>{};
      for (final palette in MiauPalette.values) {
        final day = app.theme(Brightness.light, palette: palette);
        final night = app.theme(Brightness.dark, palette: palette);
        expect(day.brightness, Brightness.light);
        expect(night.brightness, Brightness.dark);
        expect(
          day.scaffoldBackgroundColor,
          isNot(night.scaffoldBackgroundColor),
        );
        light.add(day.scaffoldBackgroundColor);
      }
      expect(light.length, 6);
    },
  );

  test(
    'spoiler protection is optional and only affects unwatched episodes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      expect(hideEpisodeSpoilers(prefs, false), isFalse);
      await prefs.setBool(spoilerProtectionKey, true);
      expect(hideEpisodeSpoilers(prefs, false), isTrue);
      expect(hideEpisodeSpoilers(prefs, true), isFalse);
    },
  );

  testWidgets('empty state remains readable at large text scale', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: SingleChildScrollView(
              child: MiauEmptyLibrary(kind: MediaKind.game, tab: 2),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Sua lista está vazia.'), findsOneWidget);
    expect(
      find.text('Encontre jogos em Descobrir e adicione à sua lista.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}

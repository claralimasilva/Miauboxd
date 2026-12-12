// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('typography uses bundled families in both themes', () async {
    SharedPreferences.setMockInitialValues({});
    final app = MiauboxdApp(prefs: await SharedPreferences.getInstance());
    for (final brightness in Brightness.values) {
      final theme = app.theme(brightness);
      expect(theme.textTheme.headlineSmall?.fontFamily, 'Fredoka');
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Nunito');
    }
  });
  testWidgets('entry dialog uses available width and centers stars', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.tap(find.byTooltip('Nova obra'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(tester.getSize(dialog).width, greaterThanOrEqualTo(320));
    final stars = find.byType(RatingStars);
    await tester.ensureVisible(stars);
    await tester.pumpAndSettle();
    expect(tester.getCenter(stars).dx, closeTo(tester.getCenter(dialog).dx, 1));
    expect(tester.takeException(), isNull);
  });
  testWidgets('opens library and changes tabs', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    expect(find.text('Início'), findsWidgets);
    expect(find.text('Todos'), findsOneWidget);
    await tester.tap(find.text('Minha lista'));
    await tester.pumpAndSettle();
    expect(find.text('Quero assistir'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      3,
    );
    await tester.drag(find.byType(PageView), const Offset(700, 0));
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
  });
  testWidgets('shows installed version in settings', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Miauboxd',
      packageName: 'com.clara.miauboxd',
      version: '1.2.3',
      buildNumber: '42',
      buildSignature: '',
      installerStore: '',
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.tap(find.text('Ajustes'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Sobre o Miauboxd'),
      150,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey<int>(4)),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Versão 1.2.3'), findsOneWidget);
  });
}

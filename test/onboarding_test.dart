// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/onboarding.dart';

void main() {
  testWidgets(
    'tutorial advances by swiping and stores completion on last page',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var finished = false;
      await tester.pumpWidget(
        MaterialApp(
          home: MiauOnboarding(prefs: prefs, onFinished: () => finished = true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Boas-vindas ao Miauboxd!'), findsOneWidget);
      expect(find.text('Criar Conta Miau'), findsOneWidget);
      expect(find.text('Já tenho uma conta'), findsOneWidget);
      expect(find.text('Começar a usar'), findsNothing);
      expect(find.text('Catálogo de obras'), findsOneWidget);
      expect(
        find.textContaining('Ajustes → Catálogos e disponibilidade'),
        findsOneWidget,
      );
      expect(find.text('Chave OMDb'), findsNothing);
      expect(find.text('Chave RAWG'), findsNothing);
      expect(find.text('Chave TMDB'), findsNothing);
      for (var i = 0; i < 2; i++) {
        await tester.drag(find.byType(PageView), const Offset(-700, 0));
        await tester.pumpAndSettle();
      }
      expect(find.text('Conecte suas plataformas'), findsOneWidget);
      expect(prefs.getBool(onboardingKey), isNull);
      expect(finished, isFalse);
      await tester.tap(find.text('Começar a usar'));
      await tester.pumpAndSettle();
      expect(prefs.getBool(onboardingKey), isTrue);
      expect(finished, isTrue);
    },
  );
  testWidgets('desktop welcome advances with buttons and keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var finished = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MiauOnboarding(prefs: prefs, onFinished: () => finished = true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Boas-vindas ao Miauboxd!'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(const ValueKey('onboarding-previous')),
          )
          .onPressed,
      isNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('Seus streamings'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('Boas-vindas ao Miauboxd!'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.text('Seus streamings'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.text('Conecte suas plataformas'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('onboarding-previous')));
    await tester.pumpAndSettle();
    expect(find.text('Seus streamings'), findsOneWidget);
    expect(prefs.getBool(onboardingKey), isNull);
    await tester.tap(find.byKey(const ValueKey('onboarding-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Começar a usar'));
    await tester.pumpAndSettle();
    expect(finished, isTrue);
    expect(prefs.getBool(onboardingKey), isTrue);
  });
}

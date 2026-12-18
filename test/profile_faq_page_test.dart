// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/profile_faq_content.dart';
import 'package:miauboxd/profile_faq_page.dart';

void main() {
  test('FAQ covers the five main screens and secondary features', () {
    final ids = profileFaqSections.map((section) => section.id).toList();
    expect(
      ids,
      containsAll([
        'home',
        'discover',
        'list',
        'diary',
        'profile',
        'settings',
        'sharing',
        'account',
        'integrations',
        'notifications',
        'community',
        'games',
        'episodes',
        'awards',
      ]),
    );
    expect(ids.toSet().length, ids.length);
    expect(
      profileFaqSections.expand((section) => section.questions).length,
      greaterThanOrEqualTo(100),
    );
    for (final section in profileFaqSections) {
      expect(section.questions, isNotEmpty);
      for (final item in section.questions) {
        expect(item.question.trim(), isNotEmpty);
        expect(item.answer.trim(), isNotEmpty);
      }
    }
  });

  testWidgets('FAQ categories open expandable instructions on narrow screens', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: ProfileFaqPage()));
    final category = find.byKey(const ValueKey('faq-category:diary'));
    await tester.scrollUntilVisible(
      category,
      140,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('faq-categories')),
        matching: find.byType(Scrollable),
      ),
    );
    await Scrollable.ensureVisible(tester.element(category), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(category.hitTestable(), findsOneWidget);
    await tester.tap(category.hitTestable());
    await tester.pumpAndSettle();
    final question = find.text('Como corrijo a data em que assisti ou joguei?');
    await tester.scrollUntilVisible(question, 120);
    await Scrollable.ensureVisible(tester.element(question), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(question.hitTestable(), findsOneWidget);
    await tester.tap(question.hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining('Corrigir data'), findsOneWidget);
    await tester.tap(question);
    await tester.pumpAndSettle();
    expect(find.textContaining('Corrigir data'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'search matches unaccented terms and distinguishes the card date',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: const ProfileFaqPage()),
      );
      final search = find.byType(TextField);
      await tester.enterText(search, 'data apenas no card');
      await tester.pumpAndSettle();
      final question = find.text('Posso mudar a data apenas no card?');
      expect(question, findsOneWidget);
      await tester.tap(question);
      await tester.pumpAndSettle();
      expect(find.textContaining('Isso não altera o Diário.'), findsOneWidget);
      await tester.enterText(search, 'duracao');
      await tester.pumpAndSettle();
      expect(
        find.text('Posso corrigir a duração de uma atividade?'),
        findsOneWidget,
      );
      await tester.enterText(search, 'zzzzzzzz');
      await tester.pumpAndSettle();
      expect(
        find.text('Nenhuma pergunta encontrada. Tente outro termo.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Limpar busca'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('faq-category:home')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_notifications_page.dart';

void main() {
  testWidgets(
    'the inbox has three ordered single-line tabs on a narrow screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 700);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: const SocialNotificationsPage(user: null),
        ),
      );
      await tester.pumpAndSettle();
      final sizes = [
        for (final name in ['Lançamentos', 'Comunidade', 'Juntos'])
          tester.getCenter(find.text(name)),
      ];
      expect(sizes[0].dx, lessThan(sizes[1].dx));
      expect(sizes[1].dx, lessThan(sizes[2].dx));
      expect(sizes[0].dy, closeTo(sizes[2].dy, 1));
      for (final name in ['Lançamentos', 'Comunidade', 'Juntos']) {
        final label = tester.widget<Text>(find.text(name));
        expect(label.maxLines, 1);
        expect(label.softWrap, isFalse);
      }
      await tester.tap(find.text('Juntos'));
      await tester.pumpAndSettle();
      expect(
        find.text('Entre na Conta Miau para usar Juntos.'),
        findsOneWidget,
      );
      expect(find.byTooltip('Marcar todas como lidas'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Comunidade'));
      await tester.pumpAndSettle();
      expect(
        find.text('Entre na Conta Miau para ver as interações sociais.'),
        findsOneWidget,
      );
    },
  );
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_notifications_page.dart';
import 'package:miauboxd/social_remote_library.dart';

void main() {
  test(
    'feed push invalidates friends position only; cache remains account scoped',
    () {
      final cache = SocialFeedCache();
      cache.savePosition('account-a', false, 64);
      cache.savePosition('account-a', true, 32);
      cache.store('account-a', true, const [], 0);
      cache.invalidateFriends();
      expect(cache.position('account-a', false), 0);
      expect(cache.position('account-a', true), 32);
      expect(cache.read('account-a', true), isNotNull);
      expect(cache.position('account-b', true), 0);
      expect(cache.read('account-b', true), isNull);
    },
  );

  testWidgets(
    'Notificações keeps three tabs, Community contains friend activity',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(home: SocialNotificationsPage(user: null)),
      );
      expect(find.text('Lançamentos'), findsOneWidget);
      expect(find.text('Comunidade'), findsOneWidget);
      expect(find.text('Juntos'), findsOneWidget);
      expect(find.text('Atividades dos amigos'), findsNothing);
      await tester.tap(find.text('Comunidade'));
      await tester.pumpAndSettle();
      expect(find.text('Avisos'), findsOneWidget);
      await tester.tap(find.text('Atividades dos amigos'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Entre na Conta Miau para acompanhar as atividades dos seus amigos.',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Juntos'));
      await tester.pumpAndSettle();
      expect(
        find.text('Entre na Conta Miau para usar Juntos.'),
        findsOneWidget,
      );
      expect(find.text('Atividades dos amigos'), findsNothing);
    },
  );
}

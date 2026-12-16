// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_profile_view.dart';

void main() {
  testWidgets('owner opens independent follower and following lists', (
    tester,
  ) async {
    var followers = 0;
    var following = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialProfileView(
            name: 'Miau',
            username: 'miau',
            counts: (3, 7),
            onFollowers: () => followers++,
            onFollowing: () => following++,
            headerAction: const Text('Editar perfil'),
          ),
        ),
      ),
    );
    expect(find.text('@miau'), findsOneWidget);
    expect(find.text('Prévia para visitantes'), findsNothing);
    await tester.tap(find.text('3 seguidores'));
    expect(followers, 1);
    expect(following, 0);
    await tester.tap(find.text('7 seguindo'));
    expect(followers, 1);
    expect(following, 1);
    expect(find.text('Editar perfil'), findsOneWidget);
  });

  testWidgets('visitor has readable counts and a follow action', (
    tester,
  ) async {
    var follows = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialProfileView(
            name: 'Miau',
            counts: (2, 5),
            headerAction: FilledButton(
              onPressed: () => follows++,
              child: const Text('Seguir'),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2 seguidores · 5 seguindo'), findsOneWidget);
    await tester.tap(find.text('Seguir'));
    expect(follows, 1);
  });
}

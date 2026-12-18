// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_avatar.dart';

void main() {
  testWidgets('large circular selector wraps through all built-in avatars', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SocialAvatarSelector(
              index: selected,
              onChanged: (value) => setState(() => selected = value),
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(SocialAvatar)), const Size(104, 104));
    expect(find.text('1 de 6'), findsOneWidget);
    await tester.tap(find.byTooltip('Avatar anterior'));
    await tester.pumpAndSettle();
    expect(selected, 5);
    expect(find.text('6 de 6'), findsOneWidget);
    await tester.tap(find.byTooltip('Próximo avatar'));
    await tester.pumpAndSettle();
    expect(selected, 0);
    expect(tester.takeException(), isNull);
  });
}

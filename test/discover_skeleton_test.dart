// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_screen.dart';

void main() {
  testWidgets('skeleton reserves carousel space in both themes', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(body: DiscoverSkeleton()),
        ),
      );
      expect(tester.getSize(find.byType(DiscoverSkeleton)).height, 230);
      expect(find.byType(Card), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  });
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/loading_skeleton.dart';

void main() {
  testWidgets('mobile skeleton uses the poster proportions', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: 320, child: DiscoverSkeleton()),
          ),
        ),
      ),
    );
    final rect = tester.getSize(find.byType(SkeletonBlock).first);
    expect(rect.height / rect.width, closeTo(1.5, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('search grid skeleton uses the poster proportions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: DiscoverSkeleton(searchGrid: true)),
      ),
    );
    expect(find.byType(GridView), findsOneWidget);
    final rect = tester.getSize(find.byType(SkeletonBlock).first);
    expect(rect.height / rect.width, closeTo(1.5, 0.01));
    expect(tester.takeException(), isNull);
  });
}

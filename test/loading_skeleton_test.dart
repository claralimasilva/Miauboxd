import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/loading_skeleton.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('loading skeletons fit narrow screens in $brightness', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SynopsisSkeleton(),
                  EpisodeListSkeleton(),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(EpisodeListSkeleton), findsOneWidget);
      expect(find.byType(SkeletonBlock), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
    });
  }
}

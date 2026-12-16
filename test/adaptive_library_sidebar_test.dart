// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/adaptive_library_sidebar.dart';

void main() {
  test('web navigation adapts to viewport, native stays unchanged', () {
    expect(useSideNavigation(360, web: true), isFalse);
    expect(useSideNavigation(767, web: true), isFalse);
    expect(useSideNavigation(768, web: true), isTrue);
    expect(useSideNavigation(1440, web: true), isTrue);
    expect(useSideNavigation(1920, web: false), isFalse);
  });

  testWidgets('desktop sidebar navigates without recreating the host', (
    tester,
  ) async {
    var index = 0;
    var settings = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              AdaptiveLibrarySidebar(
                width: 1440,
                selectedIndex: index,
                onSelected: (next) => index = next,
                onSettings: () => settings = true,
                settingsSelected: false,
              ),
              const Expanded(child: Text('Conteúdo')),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Conteúdo'), findsOneWidget);
    await tester.tap(find.text('Diário'));
    expect(index, 3);
    await tester.tap(find.text('Ajustes'));
    expect(settings, isTrue);
    expect(tester.takeException(), isNull);
  });
}

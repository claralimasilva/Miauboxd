// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/emotions.dart';

void main() {
  test('filters by linked account, not commercial platform', () {
    final steam = MediaEntry(
      id: 's',
      title: 'Game',
      kind: MediaKind.game,
      steamAppId: 1,
      platforms: ['PS5'],
    );
    final ps = MediaEntry(
      id: 'p',
      title: 'Game',
      kind: MediaKind.game,
      playStation: {'one': const PlayStationGame(id: 'one', platform: 'PS5')},
    );
    final catalog = MediaEntry(
      id: 'c',
      title: 'Game',
      kind: MediaKind.game,
      platforms: ['Steam', 'PS5'],
    );
    expect(matchesGamePlatform(steam, GamePlatformFilter.steam), isTrue);
    expect(matchesGamePlatform(steam, GamePlatformFilter.playstation), isFalse);
    expect(matchesGamePlatform(ps, GamePlatformFilter.playstation), isTrue);
    expect(matchesGamePlatform(ps, GamePlatformFilter.steam), isFalse);
    expect(matchesGamePlatform(catalog, GamePlatformFilter.unlinked), isTrue);
    expect(matchesGamePlatform(catalog, GamePlatformFilter.all), isTrue);
  });
  test('action icons contrast with both themes', () {
    expect(cardActionColor(Brightness.dark), Colors.white);
    expect(cardActionColor(Brightness.light), Colors.black87);
  });
  testWidgets('platform chips select the desired origin', (tester) async {
    var selected = GamePlatformFilter.all;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => GamePlatformChips(
              selected: selected,
              onChanged: (value) => setState(() => selected = value),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Steam'));
    await tester.pump();
    expect(selected, GamePlatformFilter.steam);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Steam'))
          .selected,
      isTrue,
    );
  });
  testWidgets('emotion picker centers the wrap', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmotionPicker(selected: '', onChanged: (_) {}),
        ),
      ),
    );
    final picker = find.byType(EmotionPicker);
    final center = find.descendant(of: picker, matching: find.byType(Center));
    expect(center, findsWidgets);
    final wrap = tester.widget<Wrap>(
      find.descendant(of: picker, matching: find.byType(Wrap)),
    );
    expect(wrap.alignment, WrapAlignment.center);
  });

  testWidgets('platform filters stay on one horizontal row on narrow screens', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var selected = GamePlatformFilter.all;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GamePlatformChips(
            selected: selected,
            onChanged: (value) => selected = value,
          ),
        ),
      ),
    );
    final scroll = find.byType(SingleChildScrollView);
    expect(
      tester.widget<SingleChildScrollView>(scroll).scrollDirection,
      Axis.horizontal,
    );
    expect(
      tester.getCenter(find.text('Steam')).dy,
      closeTo(tester.getCenter(find.text('PlayStation')).dy, 1),
    );
    await tester.ensureVisible(find.text('Sem vínculo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sem vínculo'));
    expect(selected, GamePlatformFilter.unlinked);
    expect(tester.takeException(), isNull);
  });
}

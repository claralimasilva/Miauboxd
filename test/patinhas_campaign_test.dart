// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/patinhas_campaign.dart';

void main() {
  test(
    'event art uses the approved GIF only for 2026 and respects reduced motion',
    () {
      expect(
        patinhasEventArt(2026, reducedMotion: false),
        patinhasEventAnimatedAsset,
      );
      expect(
        patinhasEventArt(2026, reducedMotion: true),
        patinhasEventStaticAsset,
      );
      expect(patinhasEventArt(2027, reducedMotion: false), isNull);
    },
  );

  test(
    '2026 special campaign and regular annual season have bounded dates',
    () {
      expect(patinhasCampaignYear(DateTime(2026, 12, 16)), isNull);
      expect(patinhasCampaignYear(DateTime(2026, 12, 17)), 2026);
      expect(patinhasCampaignYear(DateTime(2026, 12, 30)), 2026);
      expect(patinhasCampaignYear(DateTime(2027, 1, 1)), isNull);
      expect(patinhasCampaignYear(DateTime(2027, 10, 31)), isNull);
      expect(patinhasCampaignYear(DateTime(2027, 11, 1)), 2027);
      expect(patinhasCampaignYear(DateTime(2028, 1, 7, 23, 59)), 2027);
      expect(patinhasCampaignYear(DateTime(2028, 1, 8)), isNull);
      expect(patinhasSeenKey(2026), isNot(patinhasSeenKey(2027)));
    },
  );
  testWidgets('diary shortcuts fit narrow layout without hiding labels', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 330,
              child: CompactDiaryShortcuts(
                shortcuts: [
                  DiaryShortcut(
                    Icons.emoji_events_outlined,
                    'Conquistas Miauboxd',
                    () {},
                  ),
                  DiaryShortcut(
                    Icons.person_outline_rounded,
                    'Cartão do perfil',
                    () {},
                  ),
                  DiaryShortcut(
                    Icons.bar_chart_rounded,
                    'Minhas estatísticas',
                    () {},
                  ),
                  DiaryShortcut(
                    Icons.people_outline_rounded,
                    'Artistas mais assistidos',
                    () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Artistas mais assistidos'), findsOneWidget);
    final buttons = find.byType(OutlinedButton);
    expect(buttons, findsNWidgets(4));
    final size = tester.getSize(buttons.first);
    for (var index = 1; index < 4; index++) {
      expect(tester.getSize(buttons.at(index)), size);
    }
    expect(
      tester.getTopLeft(find.text('Conquistas Miauboxd')).dy,
      closeTo(tester.getTopLeft(find.text('Cartão do perfil')).dy, 22),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('two short diary shortcuts fit on one compact row', (
    tester,
  ) async {
    var selected = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 330,
              child: CompactDiaryShortcuts(
                shortcuts: [
                  DiaryShortcut(
                    Icons.emoji_events_outlined,
                    'Conquistas',
                    () => selected = 'Conquistas',
                  ),
                  DiaryShortcut(
                    Icons.bar_chart_rounded,
                    'Estatísticas',
                    () => selected = 'Estatísticas',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final buttons = find.byType(OutlinedButton);
    expect(buttons, findsNWidgets(2));
    expect(
      tester.getTopLeft(buttons.first).dy,
      tester.getTopLeft(buttons.last).dy,
    );
    expect(tester.getSize(buttons.first).height, 48);
    expect(tester.getSize(buttons.last), tester.getSize(buttons.first));
    await tester.tap(find.text('Estatísticas'));
    expect(selected, 'Estatísticas');
    expect(tester.takeException(), isNull);
  });

  test('approved GIF is limited to the preview and motion preference', () {
    expect(
      patinhasUseAnimatedArt(
        2026,
        DateTime(2026, 12, 28),
        reducedMotion: false,
      ),
      isTrue,
    );
    expect(
      patinhasUseAnimatedArt(2026, DateTime(2026, 12, 28), reducedMotion: true),
      isFalse,
    );
    expect(
      patinhasUseAnimatedArt(
        2026,
        DateTime(2026, 12, 29),
        reducedMotion: false,
      ),
      isFalse,
    );
    expect(
      patinhasUseAnimatedArt(2027, DateTime(2027, 12, 1), reducedMotion: false),
      isFalse,
    );
  });
  testWidgets('season banner is clickable', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PatinhasCampaignBanner(year: 2026, onTap: () => opened = true),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('patinhas-campaign-banner')));
    expect(opened, isTrue);
  });

  testWidgets('desktop shortcuts do not stretch across the viewport', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompactDiaryShortcuts(
            shortcuts: [
              DiaryShortcut(Icons.pets, 'Patinhas do Ano', () {}),
              DiaryShortcut(
                Icons.collections_bookmark,
                'Minhas coleções',
                () {},
              ),
              DiaryShortcut(Icons.favorite_border, 'Artistas favoritos', () {}),
            ],
          ),
        ),
      ),
    );
    final buttons = find.byType(OutlinedButton);
    expect(buttons, findsNWidgets(3));
    expect(tester.getSize(buttons.first).width, lessThanOrEqualTo(240));
    expect(tester.getSize(buttons.at(1)), tester.getSize(buttons.first));
    expect(tester.getSize(buttons.at(2)), tester.getSize(buttons.first));
    expect(tester.takeException(), isNull);
  });

  test(
    'banner follows native artwork aspect ratio and retains text fallback',
    () {
      expect(
        PatinhasCampaignBanner.heightFor(360, 2026, 14),
        closeTo(360 * 207 / 2496, 0.001),
      );
      expect(
        PatinhasCampaignBanner.heightFor(1024, 2026, 14),
        closeTo(1024 * 207 / 2496, 0.001),
      );
      expect(
        PatinhasCampaignBanner.heightFor(360, 2026, 28),
        PatinhasCampaignBanner.height,
      );
      expect(
        PatinhasCampaignBanner.heightFor(360, 2027, 14),
        PatinhasCampaignBanner.height,
      );
    },
  );
}

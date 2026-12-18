// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('reduced motion bypasses route slide', (tester) async {
    const child = Text('Destination');
    late Widget transition;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              transition = const MiauSlideTransitions().buildTransitions<void>(
                MaterialPageRoute<void>(builder: (_) => child),
                context,
                const AlwaysStoppedAnimation<double>(0.5),
                const AlwaysStoppedAnimation<double>(0.0),
                child,
              );
              return transition;
            },
          ),
        ),
      ),
    );
    expect(find.text('Destination'), findsOneWidget);
    expect(transition, same(child));
  });

  testWidgets(
    'wishlist options confirm deletion and cancel preserves library',
    (tester) async {
      final entry = MediaEntry(
        id: 'batch16-film',
        title: 'Example Film',
        kind: MediaKind.film,
        status: MediaStatus.planned,
      );
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,

        'library_v1': encodeLibrary([entry]),
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(MiauboxdApp(prefs: prefs));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(NavigationDestination, 'Lista'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final list = find.byKey(const PageStorageKey<int>(2));
      final card = find.descendant(
        of: list,
        matching: find.byKey(const ValueKey('wishlist-work-batch16-film')),
      );
      expect(card, findsOneWidget);
      final options = find.descendant(
        of: card,
        matching: find.byTooltip('Opções da obra'),
      );
      await Scrollable.ensureVisible(tester.element(options), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(options.hitTestable(), findsOneWidget);
      await tester.tap(options.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Excluir obra'), findsOneWidget);
      expect(decodeLibrary(prefs.getString('library_v1')!).length, 1);
      await tester.tap(find.text('Excluir obra'));
      await tester.pumpAndSettle();
      expect(find.text('Excluir obra?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(find.text('Excluir obra?'), findsNothing);
      expect(decodeLibrary(prefs.getString('library_v1')!).length, 1);
    },
  );

  testWidgets('achievement rows handle large text in narrow layouts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const MediaQuery(
            data: MediaQueryData(
              size: Size(320, 800),
              textScaler: TextScaler.linear(1.5),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: AchievementRows(
                  rows: [
                    (
                      name:
                          'Uma conquista com um título comprido que ocupa várias linhas',
                      unlocked: false,
                      detail: 'Platina',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Platina · Bloqueado'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('missing covers have accessible category placeholders', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              MediaPoster(url: '', kind: MediaKind.game),
              MediaPoster(url: '', kind: MediaKind.series),
              MediaPoster(url: '', kind: MediaKind.anime),
              MediaPoster(url: '', kind: MediaKind.film),
            ],
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.sports_esports_outlined), findsOneWidget);
    expect(find.byIcon(Icons.tv_rounded), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_rounded), findsOneWidget);
    expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
  });

  test(
    'game source labels reflect imported accounts, not catalog platforms',
    () {
      final steam = MediaEntry(
        id: 'steam:1',
        title: 'Steam game',
        kind: MediaKind.game,
        steamAppId: 1,
        platforms: ['PC', 'PlayStation 5'],
      );
      expect(gameSourceLabels(steam), ['Steam']);
      expect(hasGameAchievements(steam), isTrue);
      final ps = MediaEntry(
        id: 'ps:1',
        title: 'Console game',
        kind: MediaKind.game,
        playStation: {
          'one': const PlayStationGame(id: 'one', platform: 'PS5'),
          'two': const PlayStationGame(id: 'two', platform: 'PS5'),
        },
      );
      expect(gameSourceLabels(ps), ['PS5']);
      expect(hasGameAchievements(ps), isTrue);
      final catalog = MediaEntry(
        id: 'rawg:1',
        title: 'Catalog game',
        kind: MediaKind.game,
        platforms: ['Steam', 'PS5'],
      );
      expect(gameSourceLabels(catalog), isEmpty);
      expect(hasGameAchievements(catalog), isFalse);
    },
  );

  testWidgets('shows both linked platforms on a game', (tester) async {
    final entry = MediaEntry(
      id: 'game:both',
      title: 'Both platforms',
      kind: MediaKind.game,
      steamAppId: 1,
      playStation: {'one': const PlayStationGame(id: 'one', platform: 'PS5')},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GameSourceLabels(entry: entry)),
      ),
    );
    expect(find.text('Steam'), findsOneWidget);
    expect(find.text('PS5'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/home_section_order.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('planned films come first without losing the chosen sort', () {
    MediaEntry film(String title, MediaStatus status) => MediaEntry(
      id: title,
      title: title,
      kind: MediaKind.film,
      status: status,
    );

    final watching = film('A', MediaStatus.active);
    final plannedB = film('B', MediaStatus.planned);
    final plannedZ = film('Z', MediaStatus.planned);
    expect(
      sortHomeCategoryEntries(
        [watching, plannedZ, plannedB],
        HomeOrder.title,
        prioritizePlannedFilms: true,
      ),
      [plannedB, plannedZ, watching],
    );
  });

  test('each Home category can collapse independently of visibility', () async {
    SharedPreferences.setMockInitialValues({
      homeCollapsedCategoriesKey: ['unknown', 'game', 'game'],
    });
    final prefs = await SharedPreferences.getInstance();
    expect(readHomeCollapsedCategories(prefs), {MediaKind.game});
    expect(await setHomeCategoryCollapsed(prefs, MediaKind.book, true), isTrue);
    expect(readHomeCollapsedCategories(prefs), {
      MediaKind.game,
      MediaKind.book,
    });
    expect(
      await setHomeCategoryCollapsed(prefs, MediaKind.game, false),
      isTrue,
    );
    await prefs.reload();
    expect(readHomeCollapsedCategories(prefs), {MediaKind.book});
    expect(
      readHomeCategoryLayout(prefs).visible,
      containsAll(MediaKind.values),
    );
  });

  testWidgets('collapsed Home header still shows category and count', (
    tester,
  ) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeSectionCollapseButton(
            title: 'Jogos',
            count: 26,
            collapsed: true,
            onToggle: () => tapped++,
          ),
        ),
      ),
    );
    expect(find.byTooltip('Expandir Jogos'), findsOneWidget);
    await tester.tap(find.text('Jogos (26)'));
    expect(tapped, 1);
  });

  test(
    'activity order uses actual last play and leaves unknown dates last',
    () {
      final old = MediaEntry(
        id: 'old',
        title: 'Old',
        kind: MediaKind.game,
        steamLastPlayed: DateTime(2025),
      );
      final recent = MediaEntry(
        id: 'recent',
        title: 'Recent',
        kind: MediaKind.game,
        history: [ActivityRecord(DateTime(2026), null, 'Jogou')],
      );
      final unknown = MediaEntry(
        id: 'unknown',
        title: 'A',
        kind: MediaKind.game,
      );
      final entries = [unknown, old, recent];
      expect(sortHomeEntries(entries, HomeOrder.recent), [
        recent,
        old,
        unknown,
      ]);
      expect(sortHomeEntries(entries, HomeOrder.oldest), [
        old,
        recent,
        unknown,
      ]);
      expect(entries.first, unknown);
    },
  );

  test(
    'wishlist ordering is independent and preserves inclusion order',
    () async {
      SharedPreferences.setMockInitialValues({
        wishlistOrderKey(false): HomeOrder.title.name,
        wishlistOrderKey(true): HomeOrder.newestAdded.name,
      });
      final prefs = await SharedPreferences.getInstance();
      final first = MediaEntry(id: 'z', title: 'Z', kind: MediaKind.film);
      final second = MediaEntry(id: 'a', title: 'A', kind: MediaKind.series);
      final entries = [first, second];
      expect(sortHomeEntries(entries, HomeOrder.original), entries);
      expect(sortHomeEntries(entries, HomeOrder.newestAdded), [second, first]);
      expect(readWishlistOrder(prefs, false), HomeOrder.title);
      expect(readWishlistOrder(prefs, true), HomeOrder.newestAdded);
      expect(readHomeOrder(prefs, MediaKind.game), HomeOrder.original);
      expect(wishlistOrders(MediaKind.game), contains(HomeOrder.playtime));
      expect(wishlistOrders(MediaKind.series), contains(HomeOrder.watched));
      expect(
        wishlistOrders(MediaKind.game),
        isNot(contains(HomeOrder.watched)),
      );
    },
  );

  testWidgets('wishlist menu includes inclusion and alphabetical orders', (
    tester,
  ) async {
    HomeOrder? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeSectionOrderButton(
            kind: MediaKind.series,
            wishlist: true,
            value: HomeOrder.original,
            onChanged: (value) => chosen = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Ordenar Quero assistir'));
    await tester.pumpAndSettle();
    expect(find.text('Ordem de inclusão'), findsOneWidget);
    expect(find.text('Adições mais recentes'), findsOneWidget);
    await tester.tap(find.text('Ordem alfabética (Z–A)'));
    await tester.pumpAndSettle();
    expect(chosen, HomeOrder.titleDescending);
  });

  test('story and trophy progress remain distinct and unknown is not zero', () {
    final a = MediaEntry(
      id: 'a',
      title: 'A',
      kind: MediaKind.game,
      gameStoryPercent: 70,
      steamAchievements: 10,
      steamUnlocked: 2,
    );
    final b = MediaEntry(
      id: 'b',
      title: 'B',
      kind: MediaKind.game,
      gameStoryPercent: 0,
      steamAchievements: 10,
      steamUnlocked: 8,
    );
    final c = MediaEntry(id: 'c', title: 'C', kind: MediaKind.game);
    expect(sortHomeEntries([c, b, a], HomeOrder.story), [a, b, c]);
    expect(sortHomeEntries([c, b, a], HomeOrder.achievements), [b, a, c]);
    expect(decodeLibrary(encodeLibrary([a])).single.gameStoryPercent, 70);
    expect(MediaEntry.fromJson(c.toJson()).gameStoryPercent, isNull);
    expect(
      MediaEntry.fromJson({...a.toJson(), 'gameStoryPercent': 101})
          .gameStoryPercent,
      isNull,
    );
  });

  test(
    'hours use recorded totals without counting overlapping sessions twice',
    () {
      final a = MediaEntry(
        id: 'a',
        title: 'A',
        kind: MediaKind.game,
        steamMinutes: 120,
        history: [ActivityRecord(DateTime(2026), null, 'Jogou', minutes: 90)],
      );
      final b = MediaEntry(
        id: 'b',
        title: 'B',
        kind: MediaKind.game,
        history: [ActivityRecord(DateTime(2026), null, 'Jogou', minutes: 180)],
      );
      expect(homeGameMinutes(a), 120);
      expect(sortHomeEntries([a, b], HomeOrder.playtime), [b, a]);
    },
  );

  test('episodic ordering distinguishes watched counts and percentages', () {
    final a = MediaEntry(
      id: 'a',
      title: 'A',
      kind: MediaKind.anime,
      total: 100,
      progress: 30,
    );
    final b = MediaEntry(
      id: 'b',
      title: 'B',
      kind: MediaKind.anime,
      total: 10,
      progress: 8,
    );
    final c = MediaEntry(
      id: 'c',
      title: 'C',
      kind: MediaKind.anime,
      progress: 50,
    );
    expect(sortHomeEntries([a, b, c], HomeOrder.watched), [c, a, b]);
    expect(sortHomeEntries([a, b, c], HomeOrder.watchProgress), [b, a, c]);
  });

  testWidgets(
    'category menus persist independent choices and hide irrelevant options',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        homeOrderKey(MediaKind.game): HomeOrder.story.name,
        homeOrderKey(MediaKind.series): HomeOrder.watchProgress.name,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(readHomeOrder(prefs, MediaKind.game), HomeOrder.story);
      expect(readHomeOrder(prefs, MediaKind.series), HomeOrder.watchProgress);
      expect(readHomeOrder(prefs, MediaKind.film), HomeOrder.original);
      HomeOrder? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeSectionOrderButton(
              kind: MediaKind.game,
              value: readHomeOrder(prefs, MediaKind.game),
              onChanged: (order) => selected = order,
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Ordenar jogos'));
      await tester.pumpAndSettle();
      expect(find.text('Mais episódios assistidos'), findsNothing);
      await tester.tap(find.text('Mais horas jogadas'));
      await tester.pumpAndSettle();
      expect(selected, HomeOrder.playtime);
    },
  );
}

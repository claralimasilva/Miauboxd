// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/home_section_order.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_index.dart';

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

  test('film inclusion uses persisted sequence and respects filters', () async {
    SharedPreferences.setMockInitialValues({
      homeOrderKey(MediaKind.film): HomeOrder.newestAdded.name,
      homeOrderKey(MediaKind.game): HomeOrder.newestAdded.name,
    });
    final prefs = await SharedPreferences.getInstance();
    MediaEntry film(String id, String title, MediaStatus status, int year) =>
        MediaEntry(
          id: id,
          title: title,
          kind: MediaKind.film,
          status: status,
          releaseYear: '$year',
        );
    final old = film('z', 'Z', MediaStatus.planned, 2026);
    final active = film('m', 'M', MediaStatus.active, 2002);
    final newer = film('a', 'A', MediaStatus.planned, 1990);
    final completed = film('other', 'O', MediaStatus.completed, 2025);
    final game = MediaEntry(id: 'g', title: 'G', kind: MediaKind.game);
    final persisted = [old, active, newer, completed, game];
    final index = LibraryIndex(persisted);
    final visible = index.homeCandidates(kinds: {MediaKind.film});
    expect(
      sortHomeCategoryEntries(
        visible,
        HomeOrder.original,
        prioritizePlannedFilms: true,
      ),
      [old, newer, active],
    );
    expect(
      sortHomeCategoryEntries(
        visible,
        readHomeOrder(prefs, MediaKind.film),
        prioritizePlannedFilms: true,
      ),
      [newer, old, active],
    );
    expect(
      sortHomeCategoryEntries(
        visible,
        HomeOrder.release,
        prioritizePlannedFilms: true,
      ),
      [old, newer, active],
    );
    expect(persisted, [old, active, newer, completed, game]);
    expect(readHomeOrder(prefs, MediaKind.game), HomeOrder.original);
    expect(
      homeOrderLabel(HomeOrder.original, MediaKind.game),
      'Ordem original',
    );
    expect(wishlistOrders(MediaKind.series), contains(HomeOrder.newestAdded));
    await prefs.setString(
      homeOrderKey(MediaKind.film),
      HomeOrder.original.name,
    );
    await prefs.reload();
    expect(readHomeOrder(prefs, MediaKind.film), HomeOrder.original);
  });

  test(
    'books use reading activity and preserve persisted inclusion order',
    () async {
      SharedPreferences.setMockInitialValues({
        homeOrderKey(MediaKind.book): HomeOrder.newestAdded.name,
      });
      final prefs = await SharedPreferences.getInstance();
      final first = MediaEntry(
        id: 'a',
        title: 'Z',
        kind: MediaKind.book,
        status: MediaStatus.active,
        history: [
          ActivityRecord(DateTime(2026, 5), null, 'Progresso de leitura'),
        ],
      );
      final second = MediaEntry(
        id: 'b',
        title: 'A',
        kind: MediaKind.book,
        status: MediaStatus.active,
        history: [
          ActivityRecord(DateTime(2026, 1), null, 'Progresso de leitura'),
        ],
      );
      final noDate = MediaEntry(
        id: 'c',
        title: 'C',
        kind: MediaKind.book,
        status: MediaStatus.active,
        releaseYear: '2026',
      );
      final source = [first, second, noDate];
      expect(readHomeOrder(prefs, MediaKind.book), HomeOrder.newestAdded);
      expect(sortHomeEntries(source, HomeOrder.original), source);
      expect(sortHomeEntries(source, HomeOrder.newestAdded), [
        noDate,
        second,
        first,
      ]);
      expect(sortHomeEntries(source, HomeOrder.recent), [
        first,
        second,
        noDate,
      ]);
      expect(sortHomeEntries(source, HomeOrder.oldest), [
        second,
        first,
        noDate,
      ]);
      expect(
        homeOrderLabel(HomeOrder.recent, MediaKind.book),
        'Leitura mais recente',
      );
      expect(
        homeOrderLabel(HomeOrder.oldest, MediaKind.book),
        'Leitura há mais tempo',
      );
      expect(
        homeOrderLabel(HomeOrder.recent, MediaKind.book, wishlist: true),
        'Assistido mais recentemente',
      );
    },
  );

  for (final kind in [MediaKind.film, MediaKind.book]) {
    testWidgets('${kind.name} inclusion menu toggles one checked option', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var current = HomeOrder.original;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => HomeSectionOrderButton(
                kind: kind,
                value: current,
                onChanged: (order) => setState(() => current = order),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.tap(
          find.byTooltip(
            kind == MediaKind.film ? 'Ordenar filmes' : 'Ordenar livros',
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> select(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.text('Ordem de inclusão'), findsOneWidget);
      expect(find.text('Mais antigas primeiro'), findsOneWidget);
      expect(find.text('Adições mais recentes'), findsNothing);
      if (kind == MediaKind.book) {
        expect(find.text('Leitura mais recente'), findsOneWidget);
        expect(find.text('Leitura há mais tempo'), findsOneWidget);
      }
      await select('Ordem de inclusão');
      expect(current, HomeOrder.newestAdded);
      await open();
      expect(find.text('Mais novas primeiro'), findsOneWidget);
      expect(
        tester
            .widget<CheckedPopupMenuItem<HomeOrder>>(
              find.ancestor(
                of: find.text('Ordem de inclusão'),
                matching: find.byType(CheckedPopupMenuItem<HomeOrder>),
              ),
            )
            .checked,
        isTrue,
      );
      await select('Ordem de inclusão');
      expect(current, HomeOrder.original);
      await open();
      await select('Ordem alfabética (A–Z)');
      expect(current, HomeOrder.title);
      await open();
      await select('Ordem de inclusão');
      expect(current, HomeOrder.original);
      expect(tester.takeException(), isNull);
    });
  }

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

// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget browser(List<MediaEntry> entries, {double scale = 1}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: LibraryBrowserPage(
    entries: () => entries,
    pinned: <String>{},
    onPin: (_) async => true,
    onOpen: (_) async {},
    onFavorite: (_, _) async => true,
    onAccount: () {},
  ),
);

Future<void> category(WidgetTester tester, String name) async {
  await tester.tap(find.byTooltip('Escolher categoria'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(name).last);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets(
    'media-specific filters and status do not leak across categories',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        browser([
          MediaEntry(
            id: 'a',
            title: 'Livro lido',
            kind: MediaKind.book,
            status: MediaStatus.completed,
            genres: ['Literatura'],
          ),
          MediaEntry(
            id: 'b',
            title: 'Livro futuro',
            kind: MediaKind.book,
            status: MediaStatus.planned,
          ),
          MediaEntry(
            id: 'c',
            title: 'Filme curto',
            kind: MediaKind.film,
            runtimeMinutes: 30,
            genres: ['Cinema'],
          ),
          MediaEntry(id: 'd', title: 'Jogo', kind: MediaKind.game),
        ]),
      );
      await tester.pumpAndSettle();
      await category(tester, 'Filmes');
      await tester.tap(find.byTooltip('Filtros'));
      await tester.pumpAndSettle();
      expect(find.text('Duração máxima'), findsOneWidget);
      await category(tester, 'Livros');
      expect(find.text('Duração máxima'), findsNothing);
      expect(find.text('Status'), findsOneWidget);
      final status = find.byWidgetPredicate(
        (widget) => widget is DropdownButtonFormField<MediaStatus>,
      );
      await tester.ensureVisible(status);
      await tester.tap(status);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lido').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Filtros'));
      await tester.pumpAndSettle();
      expect(find.text('Livro lido'), findsOneWidget);
      expect(find.text('Livro futuro'), findsNothing);
      await category(tester, 'Jogos');
      await tester.tap(find.byTooltip('Filtros'));
      await tester.pumpAndSettle();
      expect(find.text('Duração máxima'), findsNothing);
      expect(find.text('Jogo'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final (width, scale) in [(420.0, 1.0), (320.0, 2.0), (1100.0, 1.0)]) {
    testWidgets('grid aligns cover and actions at $width dp, scale $scale', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        browser([
          MediaEntry(id: 'a', title: 'A', kind: MediaKind.book),
          MediaEntry(
            id: 'b',
            title: 'B com um título bem comprido',
            kind: MediaKind.book,
          ),
        ], scale: scale),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'initial list layout');
      await tester.tap(find.byTooltip('Alternar visualização'));
      await tester.pumpAndSettle();
      final cards = find.byType(Card);
      expect(cards, findsNWidgets(2));
      Rect rect(int index, Finder target) => tester.getRect(
        find.descendant(of: cards.at(index), matching: target),
      );
      final cover0 = rect(0, find.byType(MediaPoster));
      final cover1 = rect(1, find.byType(MediaPoster));
      expect(cover0.width, closeTo(cover1.width, 0.1));
      expect(cover0.height, closeTo(cover1.height, 0.1));
      expect(cover0.top, closeTo(cover1.top, 0.1));
      final first = rect(0, find.byTooltip('Favoritar'));
      final second = rect(1, find.byTooltip('Favoritar'));
      expect(first.center.dy, closeTo(second.center.dy, 0.1));
      expect(
        rect(0, find.byTooltip('Fixar no Início')).center.dy,
        closeTo(second.center.dy, 0.1),
      );
      expect(find.text('Favoritar'), findsOneWidget);
      expect(find.text('Fixar no Início'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

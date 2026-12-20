// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_awards.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/miau_awards_page.dart';

void main() {
  test('nominee opens with catalog identity rather than award UUID', () {
    const nominee = AwardNominee(
      workId: 'award-uuid',
      category: AwardCategory.bestFilm,
      title: 'Filme',
      releaseYear: 2026,
      moderation: AwardModeration.approved,
      catalogIds: ['imdb:tt123', 'tmdb:movie:42', 'steam:9'],
    );
    final entry = nominee.catalogEntry!;
    expect(entry.id, 'tmdb:movie:42');
    expect(catalogIdentifiers(entry), {'tmdb:movie:42', 'imdb:tt123'});
  });

  testWidgets('nominee opens before voting begins', (tester) async {
    MediaEntry? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: AwardCategoryPage(
          category: AwardCategory.bestGame,
          edition: const AwardEdition(
            year: 2026,
            nominees: [
              AwardNominee(
                workId: 'award-uuid',
                category: AwardCategory.bestGame,
                title: 'Jogo indicado',
                releaseYear: 2026,
                moderation: AwardModeration.approved,
                catalogIds: ['rawg:42'],
              ),
              AwardNominee(
                workId: 'legacy-award-uuid',
                category: AwardCategory.bestGame,
                title: 'Sem catálogo',
                releaseYear: 2026,
                moderation: AwardModeration.approved,
              ),
            ],
          ),
          onOpenWork: (entry) async {
            opened = entry;
          },
        ),
      ),
    );
    final legacy = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Sem catálogo'),
    );
    expect(legacy.onTap, isNull);
    expect(legacy.trailing, isNull);
    await tester.tap(find.text('Jogo indicado'));
    await tester.pumpAndSettle();
    expect(opened?.id, 'rawg:42');
    expect(find.text('Confirmar voto?'), findsNothing);
  });

  test('ten distinct categories and independent awards', () {
    expect(AwardCategory.values.length, 10);
    expect(AwardCategory.values.map((c) => c.key).toSet().length, 10);
    for (final prize in AwardPrize.values) {
      final categories = AwardCategory.values.where((c) => c.prize == prize);
      expect(categories.map((c) => c.kind).toSet().length, 5);
    }
  });

  test('book nominations keep a verified catalog ID', () {
    final book = MediaEntry(
      id: 'isbn:9786555657630',
      title: 'Livro',
      kind: MediaKind.book,
    );
    expect(awardCatalogId(book), 'isbn:9786555657630');
    expect(
      awardCatalogId(
        MediaEntry(id: 'steam:9', title: 'Livro', kind: MediaKind.book),
      ),
      isNull,
    );
    expect(
      awardCategoryFor(AwardPrize.gold, MediaKind.book),
      AwardCategory.bestBook,
    );
  });

  test('approved nominees from earlier years appear once per category', () {
    AwardNominee row(
      String id,
      AwardCategory category,
      int year,
      AwardModeration state,
    ) => AwardNominee(
      workId: id,
      category: category,
      title: 'Obra $id',
      releaseYear: year,
      moderation: state,
    );
    final edition = AwardEdition(
      year: 2027,
      nominees: [
        row('a', AwardCategory.bestFilm, 2027, AwardModeration.approved),
        row('a', AwardCategory.bestFilm, 2027, AwardModeration.approved),
        row('b', AwardCategory.bestFilm, 2026, AwardModeration.approved),
        row('c', AwardCategory.bestFilm, 2027, AwardModeration.pending),
        row('d', AwardCategory.bestFilm, 2027, AwardModeration.rejected),
        row('a', AwardCategory.worstFilm, 2027, AwardModeration.approved),
      ],
    );
    expect(
      edition.approvedFor(AwardCategory.bestFilm).map((row) => row.workId),
      ['a', 'b'],
    );
    expect(edition.approvedFor(AwardCategory.worstFilm).single.workId, 'a');
  });

  testWidgets(
    'visitor can open categories without authentication or data calls',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: MiauAwardsPage()));
      expect(find.text('Miau de Ouro'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Melhor Filme')).dy,
        tester.getTopLeft(find.text('Melhor Série')).dy,
      );
      expect(
        tester.getTopLeft(find.text('Melhor Anime')).dy,
        tester.getTopLeft(find.text('Melhor Jogo')).dy,
      );
      expect(
        tester.getTopLeft(find.text('Melhor Anime')).dy,
        greaterThan(tester.getTopLeft(find.text('Melhor Filme')).dy),
      );
      await tester.tap(find.text('Melhor Filme'));
      await tester.pumpAndSettle();
      expect(
        find.text('Os indicados ainda não foram publicados.'),
        findsOneWidget,
      );
      expect(find.text('Votação ainda indisponível.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'nomination window is independent of ballot and stops at Brasília midnight',
    () {
      final edition = AwardEdition(
        year: 2026,
        nominationsOpen: true,
        opensAt: DateTime.utc(2026, 12, 23, 3),
        isOpen: false,
      );
      expect(
        edition.acceptsSuggestions(DateTime.utc(2026, 12, 23, 2, 59)),
        isTrue,
      );
      expect(
        edition.acceptsSuggestions(DateTime.utc(2026, 12, 23, 3)),
        isFalse,
      );
      expect(edition.isOpen, isFalse);
      expect(
        awardCategoryFor(AwardPrize.hairball, MediaKind.anime),
        AwardCategory.worstAnime,
      );
      expect(
        awardCatalogId(
          MediaEntry(id: 'rawg:42', title: 'Game', kind: MediaKind.game),
        ),
        'rawg:42',
      );
      expect(
        awardCatalogId(
          MediaEntry(id: 'local-1', title: 'Game', kind: MediaKind.game),
        ),
        isNull,
      );
    },
  );
}

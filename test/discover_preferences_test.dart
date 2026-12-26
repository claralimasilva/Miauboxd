import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/discover_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_availability.dart';

void main() {
  test('fallback learns only from unrestricted sources, keeps candidates', () {
    MediaEntry entry(String id, String genre, String source, double rating) =>
        MediaEntry(
          id: id,
          title: id,
          kind: MediaKind.anime,
          genres: [genre],
          source: source,
          rating: rating,
        );
    final known = [
      entry('old1', 'Romance', 'Tenrai / MyAnimeList', 5),
      entry('old2', 'Romance', 'MAL', 5),
      entry('old3', 'Romance', 'Jikan', 5),
      entry('old4', 'Terror', 'AniList', 4),
    ];
    final romance = entry('new1', 'Romance', 'AniList', 0);
    final horror = entry('new2', 'Terror', 'Tenrai / MyAnimeList', 0);
    for (final adaptive in [false, true]) {
      expect(recommendDiscover([romance, horror], known, adaptive: adaptive), [
        horror,
        romance,
      ]);
    }
  });

  test('recommendations prefer liked genres and exclude known aliases', () {
    final known = MediaEntry(
      id: 'old',
      title: 'Old',
      kind: MediaKind.film,
      rating: 5,
      genres: ['Ação'],
      externalIds: ['alias'],
    );
    final match = MediaEntry(
      id: 'new',
      title: 'New',
      kind: MediaKind.film,
      genres: ['Action'],
    );
    final other = MediaEntry(
      id: 'other',
      title: 'Other',
      kind: MediaKind.film,
      genres: ['Drama'],
    );
    final alias = MediaEntry(id: 'alias', title: 'Old', kind: MediaKind.film);
    expect(
      recommendDiscover(
        [other, alias, match],
        [known],
      ).map((entry) => entry.id),
      ['new', 'other'],
    );
  });
  test(
    'recommendation distinguishes preference evidence from provider order',
    () {
      MediaEntry series(String id, String genre, {double rating = 0}) =>
          MediaEntry(
            id: id,
            title: id,
            kind: MediaKind.series,
            rating: rating,
            genres: [genre],
          );
      final generic = series('generic', 'Drama');
      final match = series('match', 'Terror');
      final known = series('known', 'Terror', rating: 5);
      final memo = DiscoverModelMemo();
      final noEvidence = recommendDiscoverResult(
        [generic, match],
        [],
        adaptive: false,
      );
      expect(noEvidence.entries, [generic, match]);
      expect(noEvidence.personalized, isFalse);
      final sameKindOnly = recommendDiscoverResult(
        [generic, match],
        [series('unmatched', 'Comédia', rating: 5)],
        adaptive: false,
      );
      expect(sameKindOnly.entries, [generic, match]);
      expect(sameKindOnly.personalized, isFalse);
      final withEvidence = recommendDiscoverResult(
        [generic, known, match],
        [known],
        memo: memo,
      );
      expect(withEvidence.entries, [match, generic]);
      expect(withEvidence.personalized, isTrue);
      final changedLibrary = recommendDiscoverResult(
        [generic, match],
        [series('new-known', 'Drama', rating: 5)],
        memo: memo,
      );
      expect(changedLibrary.entries, [generic, match]);
      expect(changedLibrary.personalized, isTrue);
    },
  );

  test('near-tied recommendation scores preserve provider order', () {
    MediaEntry series(String id, String genre, {double rating = 0}) =>
        MediaEntry(
          id: id,
          title: id,
          kind: MediaKind.series,
          rating: rating,
          genres: [genre],
        );
    final lower = series('lower', 'Drama');
    final higher = series('higher', 'Terror');
    final known = [
      series('known-drama', 'Drama', rating: 4.0),
      series('known-terror', 'Terror', rating: 4.0000000001),
    ];
    for (final candidates in [
      [lower, higher],
      [higher, lower],
    ]) {
      final result = recommendDiscoverResult(
        candidates,
        known,
        adaptive: false,
      );
      expect(result.personalized, isFalse);
      expect(result.entries, candidates);
    }
  });

  test(
    'subscription filter excludes purchases and accepts provider aliases',
    () {
      expect(
        matchesDiscoverSubscriptions(
          [const AvailabilityOffer('Disney+', 'Assinatura', '')],
          {'Disney Plus'},
        ),
        isTrue,
      );
      expect(
        matchesDiscoverSubscriptions(
          [const AvailabilityOffer('Netflix', 'Compra', '')],
          {'Netflix'},
        ),
        isFalse,
      );
    },
  );
}

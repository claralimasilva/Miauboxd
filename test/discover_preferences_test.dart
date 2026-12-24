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
      expect(
        recommendDiscover([romance, horror], known, adaptive: adaptive),
        [horror, romance],
      );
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

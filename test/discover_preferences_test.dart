import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/discover_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_availability.dart';

void main() {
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

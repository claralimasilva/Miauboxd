import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';

MediaEntry film(String id, {List<String> aliases = const []}) => MediaEntry(
  id: id,
  title: 'Same title',
  kind: MediaKind.film,
  externalIds: aliases,
);

void main() {
  test(
    'catalog duplicates retain verified aliases without changing first ID',
    () {
      final first = film('imdb:tt123');
      final bridge = film('tmdb:movie:42', aliases: ['IMDB:TT123']);
      final last = film('tmdb:movie:42');
      final rows = uniqueCatalogWorks([first, bridge, last]);
      expect(rows.single.id, first.id);
      expect(rows.single.externalIds, contains('tmdb:movie:42'));
      expect(first.externalIds, isEmpty);
    },
  );

  test('contradictory provider IDs prevent automatic deduplication', () {
    final a = film('imdb:tt123', aliases: ['tmdb:movie:42']);
    final b = film('imdb:tt999', aliases: ['tmdb:movie:42']);
    expect(sameCatalogWork(a, b), isFalse);
    expect(uniqueCatalogWorks([a, b]), hasLength(2));
  });

  test('ambiguous bridge does not collapse separate records', () {
    final a = film('imdb:tt123', aliases: ['tmdb:movie:42']);
    final b = film('imdb:tt999', aliases: ['tmdb:movie:42']);
    final bridge = film('tmdb:movie:42');
    expect(uniqueCatalogWorks([a, b, bridge]), hasLength(3));
  });

  test('Steam and PlayStation stay separate even with the same catalog ID', () {
    final steam = MediaEntry(
      id: 'steam:1',
      title: 'Game',
      kind: MediaKind.game,
      externalIds: ['rawg:42'],
    );
    final ps = MediaEntry(
      id: 'psn:NPWR1',
      title: 'Game',
      kind: MediaKind.game,
      externalIds: ['rawg:42'],
    );
    expect(sameCatalogWork(steam, ps), isFalse);
    expect(uniqueCatalogWorks([steam, ps]), hasLength(2));
  });
}

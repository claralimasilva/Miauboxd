import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/artist_search_results.dart';
import 'package:miauboxd/artist_catalog.dart';

void main() {
  test(
    'public artist search memo retains pagination and protects cached list',
    () {
      const artist = ArtistCredit(
        id: 'tmdb:person:42',
        name: 'Artista',
        role: ArtistRole.actor,
      );
      ArtistSearchMemo.store('test:query', [artist], 2, true);
      final hit = ArtistSearchMemo.read('test:query')!;
      expect(hit.$1.single.id, artist.id);
      expect(hit.$2, 2);
      expect(hit.$3, isTrue);
      hit.$1.clear();
      expect(ArtistSearchMemo.read('test:query')!.$1.single.id, artist.id);
      expect(ArtistSearchMemo.read('different:query'), isNull);
    },
  );
}

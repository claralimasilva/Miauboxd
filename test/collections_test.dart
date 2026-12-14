import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/collections.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('collections preserve mixed media, order, and metadata', () {
    final film = MediaEntry(id: 'f', title: 'Film', kind: MediaKind.film);
    final game = MediaEntry(id: 'g', title: 'Game', kind: MediaKind.game);
    final collection = MediaCollection(
      id: '1',
      title: 'Franchise',
      cover: 'cover',
      franchise: true,
      recommended: true,
      ids: ['f', 'g', 'f'],
    );
    collection.move(0, 2);
    final restored = decodeCollections(encodeCollections([collection])).single;
    expect(restored.ids, ['g', 'f']);
    expect(restored.works([film, game]), [game, film]);
    expect(restored.works([film]), [film]);
    expect(restored.cover, 'cover');
    expect(restored.franchise, isTrue);
    expect(restored.recommended, isTrue);
  });
}

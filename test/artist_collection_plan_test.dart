import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/artist_collection_plan.dart';
import 'package:miauboxd/collections.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('saved manual works can join collections without catalog requests', () {
    final work = MediaEntry(
      id: 'manual-1',
      title: 'Obra manual',
      kind: MediaKind.film,
      status: MediaStatus.completed,
      rating: 4,
    );
    final plan = planArtistCollection(
      library: [work],
      collections: [],
      works: [work],
      collectionId: 'c',
      newTitle: 'Minha coleção',
    );
    expect(plan.addedWorks, 0);
    expect(plan.entries.single, same(work));
    expect(plan.collections.single.ids, [work.id]);
    final again = planArtistCollection(
      library: plan.entries,
      collections: plan.collections,
      works: [work],
      collectionId: 'c',
    );
    expect(
      encodeCollections(again.collections),
      encodeCollections(plan.collections),
    );
  });

  test(
    'selection reuses saved aliases, preserves ratings and appends new planned works',
    () {
      final saved = MediaEntry(
        id: 'imdb:tt42',
        title: 'Saved',
        kind: MediaKind.film,
        status: MediaStatus.completed,
        rating: 4.5,
        review: 'Personal',
        externalIds: ['tmdb:movie:42'],
      );
      final duplicate = MediaEntry(
        id: 'tmdb:movie:42',
        title: 'Alternate title',
        kind: MediaKind.film,
      );
      final fresh = MediaEntry(
        id: 'tmdb:tv:7',
        title: 'New show',
        kind: MediaKind.series,
        status: MediaStatus.completed,
        rating: 5,
        progress: 3,
        total: 12,
      );
      final original = MediaCollection(
        id: 'c',
        title: 'Favorites',
        franchise: true,
        ids: ['other', saved.id],
      );
      final plan = planArtistCollection(
        library: [saved],
        collections: [original],
        works: [duplicate, fresh, fresh],
        collectionId: 'c',
      );
      expect(plan.addedWorks, 1);
      expect(plan.entries.first, same(saved));
      expect(plan.entries.first.rating, 4.5);
      expect(plan.entries.last.status, MediaStatus.planned);
      expect(plan.entries.last.progress, 0);
      expect(plan.entries.last.rating, 0);
      expect(plan.collections.single.ids, ['other', saved.id, fresh.id]);
      expect(plan.collections.single.franchise, isTrue);
      expect(original.ids, ['other', saved.id]);
    },
  );

  test(
    'create a named collection, reject missing destinations and unknown identities',
    () {
      final work = MediaEntry(
        id: 'mal:1',
        title: 'Anime',
        kind: MediaKind.anime,
      );
      final plan = planArtistCollection(
        library: [],
        collections: [],
        works: [work],
        collectionId: 'new',
        newTitle: '  Anime list  ',
      );
      expect(plan.collections.single.title, 'Anime list');
      expect(plan.collections.single.ids, [work.id]);
      expect(
        () => planArtistCollection(
          library: [],
          collections: [],
          works: [work],
          collectionId: 'missing',
        ),
        throwsFormatException,
      );
      expect(
        () => planArtistCollection(
          library: [],
          collections: [],
          works: [
            MediaEntry(id: 'manual', title: 'Unknown', kind: MediaKind.film),
          ],
          collectionId: 'new',
          newTitle: 'New',
        ),
        throwsFormatException,
      );
    },
  );
}

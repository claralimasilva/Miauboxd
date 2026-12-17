import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/discover_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_discover_model.dart';
import 'package:miauboxd/artist_feature_cache.dart';

MediaEntry sample(String id, String genre, double rating) => MediaEntry(
  id: id,
  title: id,
  kind: MediaKind.film,
  genres: [genre],
  rating: rating,
);

void main() {
  test('cached artist credits contribute without fetching additional data', () {
    MediaEntry film(int id, double rating) => MediaEntry(
      id: 'tmdb:movie:$id',
      title: 'Film $id',
      kind: MediaKind.film,
      rating: rating,
      genres: ['Drama'],
    );
    final history = [
      for (var i = 1; i <= 4; i++) film(i, 5),
      for (var i = 5; i <= 8; i++) film(i, 1),
    ];
    for (final entry in history.take(4)) {
      ArtistFeatureCache.remember(entry, ['tmdb:person:100']);
    }
    for (final entry in history.skip(4)) {
      ArtistFeatureCache.remember(entry, ['tmdb:person:200']);
    }
    final a = film(9, 0), b = film(10, 0);
    ArtistFeatureCache.remember(a, ['tmdb:person:100']);
    ArtistFeatureCache.remember(b, ['tmdb:person:200']);
    final memo = DiscoverModelMemo();
    expect(recommendDiscover([b, a], history, memo: memo), [a, b]);
    expect(identical(memo.read(history), memo.read(history)), isTrue);
    final edited = [...history]..removeLast();
    expect(identical(memo.read(history), memo.read(edited)), isFalse);
  });
  final history = [
    for (var i = 0; i < 4; i++) sample('liked$i', 'Romance', 5),
    for (var i = 0; i < 4; i++) sample('disliked$i', 'Terror', 1),
  ];
  final romance = sample('new-romance', 'Romance', 0);
  final horror = sample('new-horror', 'Terror', 0);
  final drama = sample('new-drama', 'Drama', 0);

  test('hybrid learns positive and negative genre preferences', () {
    final model = LocalDiscoverModel.train(history, discoverGenre)!;
    expect(
      model.score(romance, discoverGenre),
      greaterThan(model.score(drama, discoverGenre)),
    );
    expect(
      model.score(drama, discoverGenre),
      greaterThan(model.score(horror, discoverGenre)),
    );
    expect(recommendDiscover([horror, drama, romance], history), [
      romance,
      drama,
      horror,
    ]);
  });

  test(
    'opposite histories rank genres differently without cross-account state',
    () {
      final reversed = [
        for (var i = 0; i < 4; i++) sample('positive$i', 'Terror', 5),
        for (var i = 0; i < 4; i++) sample('negative$i', 'Romance', 1),
      ];
      expect(recommendDiscover([romance, horror], reversed).first, horror);
      expect(recommendDiscover([romance, horror], history).first, romance);
    },
  );

  test('cold start and opt out preserve prior ordering', () {
    expect(LocalDiscoverModel.train(history.take(1), discoverGenre), isNull);
    expect(recommendDiscover([horror, romance], []), [horror, romance]);
    expect(
      recommendDiscover([horror, drama, romance], history, adaptive: false),
      [romance, horror, drama],
    );
  });

  test(
    'missing interaction is not negative feedback and edits remove evidence',
    () {
      expect(LocalDiscoverModel.feedback(romance), isNull);
      final changed = [
        for (var i = 0; i < 4; i++) sample('liked$i', 'Romance', 0),
        ...history.skip(4),
      ];
      expect(LocalDiscoverModel.train(changed, discoverGenre), isNull);
      expect(
        LocalDiscoverModel.train(
          history.reversed,
          discoverGenre,
        )!.score(romance, discoverGenre),
        LocalDiscoverModel.train(
          history,
          discoverGenre,
        )!.score(romance, discoverGenre),
      );
    },
  );
}

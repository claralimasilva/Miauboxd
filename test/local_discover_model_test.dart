import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/discover_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_discover_model.dart';
import 'package:miauboxd/artist_feature_cache.dart';
import 'package:miauboxd/mal_catalog_api.dart';

MediaEntry sample(String id, String genre, double rating) => MediaEntry(
  id: id,
  title: id,
  kind: MediaKind.film,
  genres: [genre],
  rating: rating,
);

void main() {
  test('restricted source labels exclude evidence, not MAL IDs', () {
    for (final source in [
      'MAL',
      'mAl',
      'Jikan / MyAnimeList',
      'myanimelist',
      'AniList · Tenrai / MyAnimeList',
    ]) {
      final entry = MediaEntry.fromJson(
        sample('mal:124', 'Drama', 5).toJson()..['source'] = source,
      );
      expect(isRestrictedLearningSource(source), isTrue, reason: source);
      expect(LocalDiscoverModel.feedback(entry), isNull, reason: source);
    }
    for (final source in ['AniList', 'Manual', 'Open Library']) {
      final entry = MediaEntry.fromJson(
        sample('mal:124', 'Drama', 5).toJson()..['source'] = source,
      );
      expect(isRestrictedLearningSource(source), isFalse, reason: source);
      expect(LocalDiscoverModel.feedback(entry), isNotNull, reason: source);
    }
  });

  test('selected metadata preserves real source only when changed', () {
    String selected(String source, String candidate, bool changed) =>
        withRestrictedSelectionAttribution(source, candidate, changed: changed);
    expect(selected('Open Library', tenraiApiSource, false), 'Open Library');
    final marked = selected('Open Library', tenraiApiSource, true);
    expect(marked, 'Open Library · $tenraiApiSource');
    expect(selected(marked, tenraiApiSource, true), marked);
    expect(selected(marked, 'Google Books', true), marked);
    final legacy = selected('Open Library', 'Jikan / MyAnimeList', true);
    expect(legacy, 'Open Library · Jikan / MyAnimeList');
    expect(isTenraiSource(legacy), isFalse);
    expect(isRestrictedLearningSource(legacy), isTrue);
    expect(selected(legacy, 'Jikan / MyAnimeList', true), legacy);
    final saved = MediaEntry.fromJson(
      sample('book-cover', 'Drama', 5).toJson()..['source'] = legacy,
    );
    final restored = MediaEntry.fromJson(saved.toJson());
    expect(restored.source, legacy);
    expect(LocalDiscoverModel.feedback(restored), isNull);
  });

  test(
    'favorite artist improves cold start, removal and opt-out restore baseline',
    () {
      final a = MediaEntry(
        id: 'tmdb:movie:8001',
        title: 'A',
        kind: MediaKind.film,
      );
      final b = MediaEntry(
        id: 'tmdb:movie:8002',
        title: 'B',
        kind: MediaKind.film,
      );
      ArtistFeatureCache.remember(b, ['tmdb:person:800']);
      expect(
        recommendDiscover([a, b], [], favoriteArtists: {'tmdb:person:800'}),
        [b, a],
      );
      expect(recommendDiscover([a, b], [], favoriteArtists: {}), [a, b]);
      expect(
        recommendDiscover(
          [a, b],
          [],
          adaptive: false,
          favoriteArtists: {'tmdb:person:800'},
        ),
        [a, b],
      );
      expect(
        LocalDiscoverModel.favoriteAffinity(b, {'tmdb:person:800'}),
        lessThanOrEqualTo(.12),
      );
    },
  );

  test('episode ratings supply bounded work-level evidence without marking completion', () {
    final e = MediaEntry(
      id: 'show',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
      subRatings: {'episode:1': 4.5, 'episode:2': 5},
    );
    expect(LocalDiscoverModel.feedback(e), (1.0, .6));
    e.rating = 1;
    expect(LocalDiscoverModel.feedback(e), (0.0, 1.0));
  });

  test(
    'held-out synthetic ranking: rejection is ranked below unknown content',
    () {
      final training = [
        for (var i = 0; i < 5; i++) sample('p$i', 'Ação', 5),
        for (var i = 0; i < 5; i++) sample('n$i', 'Terror', 1),
      ];
      final unknown = sample('u', 'Drama', 0),
          rejected = sample('r', 'Terror', 0),
          liked = sample('l', 'Ação', 0);
      final candidates = [rejected, unknown, liked];
      final baseline = recommendDiscover(candidates, training, adaptive: false);
      final hybrid = recommendDiscover(candidates, training);
      expect(baseline, [liked, rejected, unknown]);
      expect(hybrid, [liked, unknown, rejected]);
      // Pairwise preference accuracy on held-out synthetic examples.
      int correct(List<MediaEntry> order) => [
        order.indexOf(liked) < order.indexOf(unknown),
        order.indexOf(liked) < order.indexOf(rejected),
        order.indexOf(unknown) < order.indexOf(rejected),
      ].where((ok) => ok).length;
      expect(correct(hybrid), 3);
      expect(correct(baseline), 2);
    },
  );

  test('Tenrai MAL credits do not become learned features', () {
    final anime = MediaEntry(
      id: 'anilist:987654321',
      title: 'AniList anime',
      kind: MediaKind.anime,
      source: 'AniList',
      rating: 5,
    );
    ArtistFeatureCache.remember(anime, [
      'mal:person:98765',
      'anilist:staff:98765',
      'tmdb:person:98765',
      'tvmaze:person:98765',
    ]);

    expect(LocalDiscoverModel.feedback(anime), isNotNull);
    final features = LocalDiscoverModel.contentFeatures(anime, discoverGenre);
    expect(features, isNot(contains('artist:mal:person:98765')));
    expect(features, contains('artist:anilist:staff:98765'));
    expect(features, contains('artist:tmdb:person:98765'));
    expect(features, contains('artist:tvmaze:person:98765'));
    expect(ArtistFeatureCache.read(anime), contains('mal:person:98765'));
    expect(
      LocalDiscoverModel.favoriteAffinity(anime, {'mal:person:98765'}),
      greaterThan(0),
    );
  });

  test('memo invalidates when metadata gains Tenrai attribution', () {
    final evidence = [
      for (var i = 0; i < 3; i++) sample('memo-positive$i', 'Romance', 5),
      for (var i = 0; i < 3; i++) sample('memo-negative$i', 'Terror', 1),
    ];
    final memo = DiscoverModelMemo();
    expect(memo.read(evidence), isNotNull);
    final attributed = MediaEntry.fromJson(
      evidence.first.toJson()..['source'] = 'AniList · Tenrai / MyAnimeList',
    );
    expect(memo.read([attributed, ...evidence.skip(1)]), isNull);
  });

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

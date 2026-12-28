import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/artist_feature_cache.dart';
import 'package:miauboxd/discover_evaluation.dart';
import 'package:miauboxd/library.dart';

List<MediaEntry> ratedWorks(
  String prefix,
  MediaKind kind, {
  int liked = 8,
  int disliked = 8,
  List<String> platforms = const [],
  bool tied = false,
}) => [
  for (final positive in [true, false])
    for (var i = 0; i < (positive ? liked : disliked); i++)
      MediaEntry(
        id: '$prefix-${positive ? 'liked' : 'disliked'}-$i',
        title: '$prefix ${positive ? 'liked' : 'disliked'} $i',
        kind: kind,
        rating: positive ? 5 : 1,
        genres: [if (tied || positive) 'Ação' else 'Terror'],
        platforms: platforms,
      ),
];

DiscoverCategoryEvaluation category(
  DiscoverOfflineEvaluation evaluation,
  DiscoverEvaluationCategory target,
) => evaluation.categories.singleWhere((row) => row.category == target);

String key(MediaEntry entry) => sha256
    .convert(utf8.encode('${entry.kind.name}\u0000${entry.id}'))
    .toString();

String rankOrder(MediaEntry entry) => sha256
    .convert(utf8.encode('offline-evaluation-rank:${key(entry)}'))
    .toString();

void main() {
  test('held-out ranking reports real top-five hits and chance baseline', () {
    final entries = ratedWorks('film', MediaKind.film, liked: 8, disliked: 28);
    final result = category(
      evaluateDiscoverOffline(entries),
      DiscoverEvaluationCategory.film,
    );
    expect(result.available, isTrue);
    expect(result.liked, 8);
    expect(result.disliked, 28);
    expect(result.training, 24);
    expect(result.heldOut, 12);
    expect(result.heldOutLiked, 5);
    expect(result.adaptiveHits, 5);
    expect(result.fallbackHits, 5);
    expect(result.precision, 1);
    expect(result.recall, 1);
    expect(result.expectedRandomHits, closeTo(25 / 12, .00001));
    expect(result.lowSample, isTrue);
  });

  test('categories do not borrow ratings; textual books stay separate', () {
    final entries = [
      ...ratedWorks('film', MediaKind.film),
      ...ratedWorks('game', MediaKind.game, liked: 1, disliked: 1),
      ...ratedWorks('book', MediaKind.book),
      ...ratedWorks('comic', MediaKind.book, platforms: const ['Mangá']),
    ];
    final evaluation = evaluateDiscoverOffline(entries);
    expect(category(evaluation, DiscoverEvaluationCategory.film).heldOut, 10);
    expect(category(evaluation, DiscoverEvaluationCategory.book).eligible, 16);
    expect(category(evaluation, DiscoverEvaluationCategory.comic).eligible, 16);
    expect(category(evaluation, DiscoverEvaluationCategory.book).heldOut, 10);
    expect(category(evaluation, DiscoverEvaluationCategory.comic).heldOut, 10);
    expect(
      category(evaluation, DiscoverEvaluationCategory.game).available,
      isFalse,
    );
    expect(
      category(evaluation, DiscoverEvaluationCategory.game).precision,
      isNull,
    );
    expect(category(evaluation, DiscoverEvaluationCategory.anime).eligible, 0);
  });

  test('insufficient samples never claim precision or recall', () {
    final result = category(
      evaluateDiscoverOffline(ratedWorks('small', MediaKind.film, liked: 7)),
      DiscoverEvaluationCategory.film,
    );
    expect(result.eligible, 15);
    expect(result.available, isFalse);
    expect(result.adaptiveHits, isNull);
    expect(result.fallbackHits, isNull);
    expect(result.precision, isNull);
    expect(result.recall, isNull);
    expect(result.expectedRandomHits, isNull);
  });

  test('restricted sources, unrated feedback and aliases are excluded', () {
    MediaEntry film(
      String id,
      String title,
      double rating, {
      List<String> ids = const [],
      String source = '',
      bool favorite = false,
    }) => MediaEntry(
      id: id,
      title: title,
      kind: MediaKind.film,
      rating: rating,
      source: source,
      externalIds: ids,
      status: MediaStatus.completed,
      favorite: favorite,
    );

    final entries = [
      ...ratedWorks('clean', MediaKind.film),
      film('a', 'Alias A', 5, ids: ['tmdb:movie:5001']),
      film('b', 'Alias B', 1, ids: ['TMDB:movie:05001']),
      film('c', 'Bridge left', 5, ids: ['tmdb:movie:5002']),
      film(
        'bridge',
        'Unrated bridge',
        0,
        ids: ['tmdb:movie:5002', 'tmdb:movie:5003'],
      ),
      film('d', 'Bridge right', 1, ids: ['tmdb:movie:5003']),
      film('raw-a', 'Raw A', 5, ids: ['unclassified:alias']),
      film('raw-b', 'Raw B', 1, ids: ['UNCLASSIFIED:ALIAS']),
      film('title-a', 'Same title', 5),
      film('title-b', '  SAME   TITLE ', 1),
      film('tenrai', 'Restricted A', 5, source: 'Tenrai / MyAnimeList'),
      film('legacy', 'Restricted B', 1, source: 'Jikan'),
      film('neutral', 'Neutral', 3),
      film('favorite', 'Unrated favorite', 0, favorite: true),
      film('nan', 'Invalid rating', double.nan),
      MediaEntry(
        id: 'software',
        title: 'Software',
        kind: MediaKind.game,
        status: MediaStatus.notGame,
        rating: 5,
      ),
    ];
    final evaluation = evaluateDiscoverOffline(entries);
    final result = category(evaluation, DiscoverEvaluationCategory.film);
    expect(evaluation.restrictedRated, 2);
    expect(evaluation.ambiguousRated, 8);
    expect(result.eligible, 16);
    expect(result.heldOut, 10);
    expect(category(evaluation, DiscoverEvaluationCategory.game).eligible, 0);
  });

  test('tied content does not rank by hidden labels or library order', () {
    final entries = ratedWorks('tie', MediaKind.film, tied: true);
    final positives = entries.where((entry) => entry.rating >= 4).toList()
      ..sort((a, b) => key(a).compareTo(key(b)));
    final negatives = entries.where((entry) => entry.rating <= 2.5).toList()
      ..sort((a, b) => key(a).compareTo(key(b)));
    final heldOut = [...positives.take(5), ...negatives.take(5)]
      ..sort((a, b) => rankOrder(a).compareTo(rankOrder(b)));
    final expected = heldOut.take(5).where((entry) => entry.rating >= 4).length;
    expect(expected, greaterThan(0));
    expect(expected, lessThan(5));
    final result = category(
      evaluateDiscoverOffline(entries),
      DiscoverEvaluationCategory.film,
    );
    final reversed = category(
      evaluateDiscoverOffline(entries.reversed),
      DiscoverEvaluationCategory.film,
    );
    expect(result.adaptiveHits, expected);
    expect(result.fallbackHits, expected);
    expect(reversed.adaptiveHits, expected);
    expect(reversed.fallbackHits, expected);
  });

  test('artist cache and personal feedback do not leak into projections', () {
    final entries = ratedWorks('artist', MediaKind.film, tied: true).indexed
        .map((pair) {
          final entry = pair.$2;
          return MediaEntry(
            id: entry.id,
            title: entry.title,
            kind: entry.kind,
            rating: entry.rating,
            genres: entry.genres,
            externalIds: ['tmdb:movie:${987654000 + pair.$1}'],
          );
        })
        .toList();
    final before = category(
      evaluateDiscoverOffline(entries),
      DiscoverEvaluationCategory.film,
    );
    for (final entry in entries) {
      entry.favorite = entry.rating >= 4;
      entry.status = entry.rating >= 4
          ? MediaStatus.completed
          : MediaStatus.dropped;
      ArtistFeatureCache.remember(entry, [
        entry.rating >= 4 ? 'tmdb:person:987654001' : 'tmdb:person:987654002',
      ]);
    }
    final snapshot = jsonEncode(
      entries.map((entry) => entry.toJson()).toList(),
    );
    final after = category(
      evaluateDiscoverOffline(entries),
      DiscoverEvaluationCategory.film,
    );
    expect(after.adaptiveHits, before.adaptiveHits);
    expect(after.fallbackHits, before.fallbackHits);
    expect(
      jsonEncode(entries.map((entry) => entry.toJson()).toList()),
      snapshot,
    );
  });

  test('bounded stratified sample counts are honest', () {
    final row = category(
      evaluateDiscoverOffline(
        ratedWorks('large', MediaKind.film, liked: 301, disliked: 301),
      ),
      DiscoverEvaluationCategory.film,
    );
    expect(row.eligible, 602);
    expect(row.sample, 600);
    expect(row.sampledLiked, 300);
    expect(row.sampledDisliked, 300);
    expect(row.training, 450);
    expect(row.heldOut, 150);
    expect(row.heldOutLiked, 75);
    expect(row.expectedRandomHits, 2.5);
    expect(row.lowSample, isFalse);
  });
}

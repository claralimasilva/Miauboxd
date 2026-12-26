import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'discover_comics.dart';
import 'discover_preferences.dart';
import 'library.dart';
import 'mal_catalog_api.dart';

enum DiscoverEvaluationCategory {
  series('Séries'),
  film('Filmes'),
  anime('Animes'),
  game('Jogos'),
  book('Livros'),
  comic('Quadrinhos');

  const DiscoverEvaluationCategory(this.label);
  final String label;

  static DiscoverEvaluationCategory of(MediaEntry entry) =>
      switch (entry.kind) {
        MediaKind.series => series,
        MediaKind.film => film,
        MediaKind.anime => anime,
        MediaKind.game => game,
        MediaKind.book => isDiscoverComic(entry) ? comic : book,
      };
}

/// Counts only: no work identity, raw rating, title, or recommendation list
/// leaves the evaluator. This is a bounded ranking experiment, not accuracy.
class DiscoverCategoryEvaluation {
  const DiscoverCategoryEvaluation({
    required this.category,
    required this.liked,
    required this.disliked,
    required this.sampledLiked,
    required this.sampledDisliked,
    this.training = 0,
    this.heldOut = 0,
    this.heldOutLiked = 0,
    this.adaptiveHits,
    this.fallbackHits,
  });

  final DiscoverEvaluationCategory category;
  final int liked;
  final int disliked;
  final int sampledLiked;
  final int sampledDisliked;
  final int training;
  final int heldOut;
  final int heldOutLiked;
  final int? adaptiveHits;
  final int? fallbackHits;

  int get eligible => liked + disliked;
  int get sample => sampledLiked + sampledDisliked;
  bool get available => adaptiveHits != null;
  bool get lowSample => available && heldOut < 30;
  double? get precision => adaptiveHits == null
      ? null
      : adaptiveHits! / DiscoverOfflineEvaluation.topK;
  double? get recall =>
      adaptiveHits == null ? null : adaptiveHits! / heldOutLiked;
  double? get expectedRandomHits => !available
      ? null
      : DiscoverOfflineEvaluation.topK * heldOutLiked / heldOut;
}

class DiscoverOfflineEvaluation {
  const DiscoverOfflineEvaluation({
    required this.categories,
    required this.restrictedRated,
    required this.ambiguousRated,
  });

  static const topK = 5;
  static const maxPerLabel = 300;
  static const minimumTrainPerLabel = 3;
  static const minimumTestPerLabel = 5;

  final List<DiscoverCategoryEvaluation> categories;
  final int restrictedRated;
  final int ambiguousRated;
}

bool? _explicitLabel(MediaEntry entry) {
  final rating = entry.rating;
  if (!rating.isFinite || rating <= 0 || rating > 5) return null;
  if (rating >= 4) return true;
  if (rating <= 2.5) return false;
  return null;
}

String _titleKey(MediaEntry entry) =>
    entry.title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Conservatively exclude overlapping identities rather than merging ratings.
/// Shared raw IDs and canonical provider IDs, even through unrated aliases,
/// cannot enter different sides of the experiment. Exact titles within a
/// media kind are also excluded when repeated; no fuzzy matching is inferred.
Set<String> _identityKeys(MediaEntry entry) => {
  for (final raw in [entry.id, ...entry.externalIds])
    if (raw.trim().isNotEmpty) 'raw:${raw.trim().toLowerCase()}',
  for (final id in catalogIdentifiers(entry)) 'catalog:$id',
  if (_titleKey(entry).isNotEmpty)
    'title:${entry.kind.name}:${_titleKey(entry)}',
};

String _stableKey(MediaEntry entry) => sha256
    .convert(utf8.encode('${entry.kind.name}\u0000${entry.id}'))
    .toString();

class _Example {
  _Example(this.entry, this.liked, this.key);

  final MediaEntry entry;
  final bool liked;
  final String key;
  late final String rankOrder = sha256
      .convert(utf8.encode('offline-evaluation-rank:$key'))
      .toString();

  // Use only the public content features available in the local record.
  // Anonymous non-catalog IDs deliberately prevent artist-cache lookup,
  // identity exclusion between splits, or reuse of a real work identifier.
  MediaEntry project({required bool training}) => MediaEntry(
    id: 'offline-evaluation-$key',
    title: '',
    kind: entry.kind,
    rating: training ? entry.rating : 0.0,
    genres: entry.genres,
    platforms: entry.platforms,
    releaseYear: entry.releaseYear,
    runtimeMinutes: entry.runtimeMinutes,
  );
}

int _holdoutSize(int count) => math.min(
  count - DiscoverOfflineEvaluation.minimumTrainPerLabel,
  math.max(
    DiscoverOfflineEvaluation.minimumTestPerLabel,
    (count * .25).round(),
  ),
);

/// Evaluate the existing adaptive and fallback ranking functions on the same
/// strictly held-out, explicitly rated works within each category. No artist
/// signals, status/favorite/history, provider calls, persistence, or telemetry.
/// Split each label stratum by a stable key. Candidate ties use a separately
/// salted key independent of labels.
DiscoverOfflineEvaluation evaluateDiscoverOffline(
  Iterable<MediaEntry> entries,
) {
  final rows = entries.toList(growable: false);
  final keys = [for (final row in rows) _identityKeys(row)];
  final frequency = <String, int>{};
  for (final set in keys) {
    for (final key in set) {
      frequency.update(key, (value) => value + 1, ifAbsent: () => 1);
    }
  }
  final categories = {
    for (final category in DiscoverEvaluationCategory.values)
      category: <_Example>[],
  };
  var restricted = 0;
  var ambiguous = 0;
  for (var i = 0; i < rows.length; i++) {
    final entry = rows[i];
    final label = _explicitLabel(entry);
    if (label == null || entry.isSoftware) continue;
    if (isRestrictedLearningSource(entry.source)) {
      restricted++;
      continue;
    }
    if (entry.id.trim().isEmpty ||
        keys[i].any((key) => (frequency[key] ?? 0) > 1)) {
      ambiguous++;
      continue;
    }
    categories[DiscoverEvaluationCategory.of(entry)]!.add(
      _Example(entry, label, _stableKey(entry)),
    );
  }
  return DiscoverOfflineEvaluation(
    categories: List.unmodifiable([
      for (final category in DiscoverEvaluationCategory.values)
        _evaluateCategory(category, categories[category]!),
    ]),
    restrictedRated: restricted,
    ambiguousRated: ambiguous,
  );
}

DiscoverCategoryEvaluation _evaluateCategory(
  DiscoverEvaluationCategory category,
  List<_Example> examples,
) {
  final positives = examples.where((example) => example.liked).toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final negatives = examples.where((example) => !example.liked).toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final sampledPositives = positives
      .take(DiscoverOfflineEvaluation.maxPerLabel)
      .toList();
  final sampledNegatives = negatives
      .take(DiscoverOfflineEvaluation.maxPerLabel)
      .toList();

  DiscoverCategoryEvaluation result({
    int training = 0,
    int heldOut = 0,
    int heldOutLiked = 0,
    int? adaptiveHits,
    int? fallbackHits,
  }) => DiscoverCategoryEvaluation(
    category: category,
    liked: positives.length,
    disliked: negatives.length,
    sampledLiked: sampledPositives.length,
    sampledDisliked: sampledNegatives.length,
    training: training,
    heldOut: heldOut,
    heldOutLiked: heldOutLiked,
    adaptiveHits: adaptiveHits,
    fallbackHits: fallbackHits,
  );

  const minimum =
      DiscoverOfflineEvaluation.minimumTrainPerLabel +
      DiscoverOfflineEvaluation.minimumTestPerLabel;
  if (sampledPositives.length < minimum || sampledNegatives.length < minimum) {
    return result();
  }

  final positiveHoldout = _holdoutSize(sampledPositives.length);
  final negativeHoldout = _holdoutSize(sampledNegatives.length);
  final train = [
    ...sampledPositives.skip(positiveHoldout),
    ...sampledNegatives.skip(negativeHoldout),
  ]..sort((a, b) => a.key.compareTo(b.key));
  final test = [
    ...sampledPositives.take(positiveHoldout),
    ...sampledNegatives.take(negativeHoldout),
  ]..sort((a, b) => a.rankOrder.compareTo(b.rankOrder));

  final training = [
    for (final example in train) example.project(training: true),
  ];
  final candidates = [
    for (final example in test) example.project(training: false),
  ];
  final likedIds = {
    for (var i = 0; i < test.length; i++)
      if (test[i].liked) candidates[i].id,
  };
  final candidateIds = candidates.map((entry) => entry.id).toSet();
  List<MediaEntry> rank(bool adaptive) =>
      recommendDiscover(candidates, training, adaptive: adaptive);
  final adaptive = rank(true);
  final fallback = rank(false);

  bool complete(List<MediaEntry> ranking) =>
      ranking.length == candidates.length &&
      ranking.map((entry) => entry.id).toSet().length == candidateIds.length &&
      ranking.every((entry) => candidateIds.contains(entry.id));

  if (candidateIds.length != candidates.length ||
      likedIds.length != positiveHoldout ||
      !complete(adaptive) ||
      !complete(fallback)) {
    return result(
      training: train.length,
      heldOut: test.length,
      heldOutLiked: positiveHoldout,
    );
  }

  int hits(List<MediaEntry> ranking) => ranking
      .take(DiscoverOfflineEvaluation.topK)
      .where((entry) => likedIds.contains(entry.id))
      .length;

  return result(
    training: train.length,
    heldOut: test.length,
    heldOutLiked: positiveHoldout,
    adaptiveHits: hits(adaptive),
    fallbackHits: hits(fallback),
  );
}

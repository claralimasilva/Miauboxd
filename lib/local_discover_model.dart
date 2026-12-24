import 'dart:math' as math;

import 'library.dart';
import 'artist_feature_cache.dart';
import 'mal_catalog_api.dart';

/// A compact, local content model. No network, persistent training state,
/// impression tracking, or cross-account data. Replaying the current library
/// lets edits and deletions remove old evidence rather than accumulating it.
class LocalDiscoverModel {
  LocalDiscoverModel._(this._weights, this._profile, this._features);

  static const maxExamples = 600;
  static const maxFeatures = 512;
  static const minExamples = 6;
  final Map<String, double> _weights;
  final Map<String, double> _profile;
  final Set<String> _features;

  static double favoriteAffinity(MediaEntry entry, Set<String> favorites) {
    if (favorites.isEmpty) return 0;
    final matches = ArtistFeatureCache.read(entry)
        .intersection(favorites)
        .length;
    return matches == 0 ? 0 : math.min(.12, .08 + .02 * (matches - 1));
  }

  static Map<String, double> contentFeatures(
    MediaEntry entry,
    String Function(String) normalizeGenre,
  ) {
    final genres =
        entry.genres
            .map(normalizeGenre)
            .where((g) => g.isNotEmpty && g.length <= 80)
            .toSet()
            .toList()
          ..sort();
    final year = int.tryParse(entry.releaseYear);
    final duration = entry.runtimeMinutes;
    final formats = entry.kind == MediaKind.anime
        ? entry.platforms
              .map((value) => value.trim().toLowerCase())
              .where(
                (value) => const {
                  'tv',
                  'movie',
                  'ova',
                  'ona',
                  'special',
                  'tv_special',
                  'music',
                }.contains(value),
              )
              .toSet()
              .toList()
        : const <String>[];
    // MAL artist credits may come from Tenrai, even for an AniList work.
    // Keep these IDs available for credits and explicit favorites, not ML.
    final artists =
        ArtistFeatureCache.read(entry)
            .where((id) => !id.startsWith('mal:person:'))
            .toList()
          ..sort();
    return {
      for (final artist in artists.take(12))
        'artist:$artist': .65 / math.sqrt(math.max(1, artists.take(12).length)),
      'kind:${entry.kind.name}': .5,
      for (final genre in genres.take(12))
        'genre:$genre': 1.0 / math.sqrt(math.max(1, genres.take(12).length)),
      if (year != null && year >= 1900 && year <= 2100)
        'decade:${year ~/ 10 * 10}': .35,
      if (duration != null && duration > 0)
        'duration:${entry.kind.name}:${duration < 30
                ? 'short'
                : duration < 60
                ? 'medium'
                : duration < 120
                ? 'long'
                : 'extended'}':
            .35,
      for (final format in formats) 'format:$format': .4,
    };
  }

  /// Explicit ratings dominate. Completion alone is not proof of enjoyment.
  /// No activity or rating is missing evidence, not a negative example.
  static (double, double)? feedback(MediaEntry entry) {
    if (entry.isSoftware || isTenraiSource(entry.source)) return null;
    final rating = entry.rating;
    if (rating.isFinite && rating > 0 && rating <= 5) {
      if (rating >= 4) return (1.0, 1.0);
      if (rating <= 2.5) return (0.0, 1.0);
      return null;
    }
    if (entry.favorite) return (1.0, .8);
    if (entry.status == MediaStatus.dropped) return (0.0, .35);
    if (entry.episodic) {
      final ratings = entry.subRatings.entries
          .where(
            (pair) =>
                pair.key.startsWith('episode:') &&
                pair.value.isFinite &&
                pair.value > 0 &&
                pair.value <= 5,
          )
          .map((pair) => pair.value)
          .toList();
      if (ratings.length >= 2) {
        final mean = ratings.fold<double>(0, (a, b) => a + b) / ratings.length;
        if (mean >= 4) return (1.0, .6);
        if (mean <= 2.5) return (0.0, .6);
      }
    }
    if (entry.status == MediaStatus.completed) return (1.0, .35);
    return null;
  }

  static LocalDiscoverModel? train(
    Iterable<MediaEntry> library,
    String Function(String) normalizeGenre,
  ) {
    final labeled = library.where((entry) => feedback(entry) != null).toList()
      ..sort((a, b) {
        final strength = feedback(b)!.$2.compareTo(feedback(a)!.$2);
        return strength != 0 ? strength : a.id.compareTo(b.id);
      });
    final seen = <String>{};
    final samples = <(Map<String, double>, double, double)>[];
    final counts = <String, int>{};
    for (final entry in labeled) {
      final ids = {entry.id, ...catalogIdentifiers(entry)};
      if (ids.any(seen.contains)) continue;
      seen.addAll(ids);
      final (label, strength) = feedback(entry)!;
      final features = contentFeatures(entry, normalizeGenre);
      samples.add((features, label, strength));
      for (final feature in features.keys) {
        counts.update(feature, (n) => n + 1, ifAbsent: () => 1);
      }
      if (samples.length >= maxExamples) break;
    }
    final positives = samples.where((sample) => sample.$2 == 1).length;
    if (samples.length < minExamples ||
        positives < 2 ||
        samples.length - positives < 2) {
      return null;
    }
    final ranked = counts.keys.toList()
      ..sort((a, b) {
        final count = counts[b]!.compareTo(counts[a]!);
        return count != 0 ? count : a.compareTo(b);
      });
    final features = ranked.take(maxFeatures).toSet();
    final weights = <String, double>{};
    final signed = <String, double>{};
    final mass = <String, double>{};
    for (final (vector, label, strength) in samples) {
      for (final feature in vector.entries.where(
        (f) => features.contains(f.key),
      )) {
        signed.update(
          feature.key,
          (v) => v + (2 * label - 1) * strength * feature.value,
          ifAbsent: () => (2 * label - 1) * strength * feature.value,
        );
        mass.update(
          feature.key,
          (v) => v + strength * feature.value,
          ifAbsent: () => strength * feature.value,
        );
      }
    }
    final profile = {
      for (final key in signed.keys) key: signed[key]! / (2 + mass[key]!),
    };
    // Online stochastic-gradient updates with L2 shrinkage on active weights.
    // Alternate order between epochs to reduce deterministic order bias.
    for (var epoch = 0; epoch < 8; epoch++) {
      final rate = .18 / (1 + epoch * .15);
      final sequence = epoch.isEven ? samples : samples.reversed;
      for (final (vector, label, strength) in sequence) {
        var logit = weights['bias'] ?? 0.0;
        for (final feature in vector.entries) {
          logit += (weights[feature.key] ?? 0) * feature.value;
        }
        final predicted = _sigmoid(logit);
        // Balance labels to keep a majority of positive ratings from
        // overwhelming the sparse negative examples.
        final classWeight = math.min(
          3.0,
          samples.length /
              (2 * (label == 1 ? positives : samples.length - positives)),
        );
        final error = (label - predicted) * strength * classWeight;
        weights['bias'] = (weights['bias'] ?? 0) + rate * error;
        for (final feature in vector.entries.where(
          (f) => features.contains(f.key),
        )) {
          final old = weights[feature.key] ?? 0.0;
          weights[feature.key] =
              (old + rate * (error * feature.value - .02 * old))
                  .clamp(-5.0, 5.0)
                  .toDouble();
        }
      }
    }
    return LocalDiscoverModel._(weights, profile, features);
  }

  static double _sigmoid(double value) =>
      1 / (1 + math.exp(-value.clamp(-20.0, 20.0)));

  /// Ranking affinity only, not a calibrated probability of liking a work.
  double score(MediaEntry entry, String Function(String) normalizeGenre) {
    final vector = contentFeatures(entry, normalizeGenre);
    var logit = _weights['bias'] ?? 0.0;
    var affinity = 0.0;
    var mass = 0.0;
    for (final feature in vector.entries.where(
      (f) => _features.contains(f.key),
    )) {
      logit += (_weights[feature.key] ?? 0) * feature.value;
      affinity += (_profile[feature.key] ?? 0) * feature.value;
      mass += feature.value;
    }
    final content = mass == 0 ? .5 : .5 + .5 * affinity / mass;
    return .7 * _sigmoid(logit) + .3 * content;
  }
}

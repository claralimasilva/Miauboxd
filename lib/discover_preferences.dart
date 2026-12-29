import 'dart:convert';

import 'library.dart';
import 'artist_feature_cache.dart';
import 'local_discover_model.dart';
import 'mal_catalog_api.dart';
import 'work_availability.dart';

const discoverSubscriptionsKey = 'discover_subscriptions_v1';
const discoverStreamingNames = [
  'Netflix',
  'Amazon Prime Video',
  'Disney Plus',
  'Max',
  'Apple TV+',
  'Crunchyroll',
  'Globoplay',
  'Paramount Plus',
  'MUBI',
];
String discoverGenre(String value) {
  final key = value.trim().toLowerCase();
  return const {
        'action': 'ação',
        'adventure': 'aventura',
        'comedy': 'comédia',
        'horror': 'terror',
        'fantasy': 'fantasia',
        'romance': 'romance',
        'sci-fi': 'ficção científica',
        'science fiction': 'ficção científica',
        'mystery': 'mistério',
        'thriller': 'suspense',
        'animation': 'animação',
      }[key] ??
      key;
}

bool isAnimeSpecial(MediaEntry entry) =>
    entry.kind == MediaKind.anime &&
    entry.platforms.any(
      (value) => const {
        'OVA',
        'ONA',
        'SPECIAL',
        'TV_SPECIAL',
      }.contains(value.toUpperCase().replaceAll(' ', '_').replaceAll('-', '_')),
    );
String _provider(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]'), '')
    .replaceAll('plus', '')
    .replaceAll('amazon', '')
    .replaceAll('hbo', '');
bool isPreferredStreamingOffer(
  AvailabilityOffer offer,
  Set<String> subscriptions,
) =>
    (offer.group == 'Assinatura' || offer.group == 'Streaming') &&
    subscriptions.any((name) => _provider(name) == _provider(offer.name));

bool matchesDiscoverSubscriptions(
  List<AvailabilityOffer> offers,
  Set<String> subscriptions,
) => offers.any((offer) => isPreferredStreamingOffer(offer, subscriptions));

/// Owned by one Discover screen; invalidated by current library evidence or
/// public credits cache revision, not by each section redraw.
class DiscoverModelMemo {
  String? _signature;
  LocalDiscoverModel? _model;

  LocalDiscoverModel? read(List<MediaEntry> library) {
    final signature = jsonEncode([
      ArtistFeatureCache.revision,
      for (final entry in library)
        [
          entry.id,
          entry.kind.index,
          entry.rating.isFinite ? entry.rating : 0,
          entry.favorite,
          entry.status.index,
          if (entry.episodic)
            {
              for (final pair in entry.subRatings.entries)
                if (pair.key.startsWith('episode:') && pair.value.isFinite)
                  pair.key: pair.value,
            },
          entry.source,
          entry.releaseYear,
          entry.runtimeMinutes,
          entry.genres,
          entry.platforms,
          ...(catalogIdentifiers(entry).toList()..sort()),
        ],
    ]);
    if (_signature != signature) {
      _signature = signature;
      _model = LocalDiscoverModel.train(library, discoverGenre);
    }
    return _model;
  }

  void clear() {
    _signature = null;
    _model = null;
  }
}

List<MediaEntry> recommendDiscover(
  Iterable<MediaEntry> candidates,
  Iterable<MediaEntry> library, {
  bool adaptive = true,
  DiscoverModelMemo? memo,
  Set<String> favoriteArtists = const {},
}) {
  return recommendDiscoverResult(
    candidates,
    library,
    adaptive: adaptive,
    memo: memo,
    favoriteArtists: favoriteArtists,
  ).entries;
}

/// Report whether preference evidence actually distinguished the available
/// candidates. A tied score is just the provider's original ordering.
({List<MediaEntry> entries, bool personalized}) recommendDiscoverResult(
  Iterable<MediaEntry> candidates,
  Iterable<MediaEntry> library, {
  bool adaptive = true,
  DiscoverModelMemo? memo,
  Set<String> favoriteArtists = const {},
}) {
  final known = library.toList();
  final ids = known.expand((entry) => [entry.id, ...entry.externalIds]).toSet();
  final model = adaptive
      ? (memo == null
            ? LocalDiscoverModel.train(known, discoverGenre)
            : memo.read(known))
      : null;
  final weights = <String, double>{};
  final kinds = <MediaKind, double>{};
  for (final entry in model == null ? known : const <MediaEntry>[]) {
    if (entry.isSoftware || isRestrictedLearningSource(entry.source)) {
      continue;
    }
    if (entry.rating > 0 && entry.rating < 3) continue;
    final weight =
        (entry.rating >= 3 ? entry.rating : 0.0) +
        (entry.favorite ? 3 : 0) +
        (entry.history.isNotEmpty ? 2 : 0) +
        (entry.status == MediaStatus.completed ? 1 : 0);
    if (weight <= 0) continue;
    kinds[entry.kind] = (kinds[entry.kind] ?? 0) + weight;
    for (final genre
        in entry.genres
            .map(discoverGenre)
            .where((name) => name.isNotEmpty)
            .toSet()) {
      weights[genre] = (weights[genre] ?? 0) + weight;
    }
  }
  double score(MediaEntry entry) =>
      (kinds[entry.kind] ?? 0) * .1 +
      entry.genres
          .map(discoverGenre)
          .toSet()
          .fold<double>(0, (sum, genre) => sum + (weights[genre] ?? 0));
  final result = candidates
      .where((entry) => ![entry.id, ...entry.externalIds].any(ids.contains))
      .toList();
  final scores = <MediaEntry, double>{
    for (final entry in result)
      entry: model?.score(entry, discoverGenre) ?? score(entry),
  };
  if (adaptive && favoriteArtists.isNotEmpty) {
    final maxScore = scores.values.fold<double>(0, (a, b) => a > b ? a : b);
    for (final entry in result) {
      final bonus = LocalDiscoverModel.favoriteAffinity(entry, favoriteArtists);
      if (bonus > 0) {
        scores[entry] = model == null
            ? (scores[entry]! / (maxScore > 0 ? maxScore : 1)) + bonus
            : (scores[entry]! + bonus).clamp(0.0, 1.12).toDouble();
      } else if (model == null && maxScore > 0) {
        scores[entry] = scores[entry]! / maxScore;
      }
    }
  }
  final personalized =
      scores.length > 1 &&
      scores.values.any((value) => (value - scores.values.first).abs() > 1e-9);
  if (personalized) {
    final order = {for (final (index, entry) in result.indexed) entry: index};
    result.sort((a, b) {
      final diff = scores[b]!.compareTo(scores[a]!);
      return diff == 0 ? order[a]!.compareTo(order[b]!) : diff;
    });
  }
  return (entries: result, personalized: personalized);
}

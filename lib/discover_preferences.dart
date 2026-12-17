import 'library.dart';
import 'local_discover_model.dart';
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
List<MediaEntry> recommendDiscover(
  Iterable<MediaEntry> candidates,
  Iterable<MediaEntry> library, {
  bool adaptive = true,
}) {
  final known = library.toList();
  final ids = known.expand((entry) => [entry.id, ...entry.externalIds]).toSet();
  final weights = <String, double>{};
  final kinds = <MediaKind, double>{};
  for (final entry in known) {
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
  final model = adaptive
      ? LocalDiscoverModel.train(known, discoverGenre)
      : null;
  final scores = {
    for (final entry in result)
      entry: model?.score(entry, discoverGenre) ?? score(entry),
  };
  final order = {for (final (index, entry) in result.indexed) entry.id: index};
  result.sort((a, b) {
    final diff = scores[b]!.compareTo(scores[a]!);
    return diff == 0 ? order[a.id]!.compareTo(order[b.id]!) : diff;
  });
  return result;
}

import 'library.dart';
import 'social_hidden_works.dart';

const socialEmotionKeys = [
  'happy',
  'love',
  'shocked',
  'sad',
  'scared',
  'angry',
];

/// Prefer a shared catalog namespace across platform instances. Never guess
/// identity from a title. Unlinked manual works are not community-rated.
String socialCatalogId(MediaEntry entry) {
  final ids = catalogIdentifiers(entry).toList()..sort();
  final priorities = switch (entry.kind) {
    MediaKind.series => ['tmdb:tv:', 'imdb:', 'tvmaze:', 'trakt:show:'],
    MediaKind.film => ['tmdb:movie:', 'imdb:', 'trakt:movie:'],
    MediaKind.anime => ['mal:', 'anilist:'],
    MediaKind.game => ['rawg:', 'steam:'],
    MediaKind.book => ['isbn:'],
  };
  for (final prefix in priorities) {
    final id = ids.where((id) => id.startsWith(prefix)).firstOrNull;
    if (id != null && id.length <= 80) return id;
  }
  return '';
}

/// One row per catalog work/episode per account. Stable instance ordering
/// selects one existing evaluation when the same work has multiple platforms.
/// No rating is represented as null, not zero.
List<Map<String, Object?>> socialReviewProjection(
  Iterable<MediaEntry> entries,
  Set<String> hidden,
) {
  final rows = <String, Map<String, Object?>>{};
  final sorted = entries.toList()..sort((a, b) => a.id.compareTo(b.id));
  for (final entry in sorted) {
    final workKey = socialWorkKey(entry);
    final catalog = socialCatalogId(entry);
    if (entry.isFanfic ||
        hidden.contains(workKey) ||
        catalog.isEmpty ||
        entry.title.trim().isEmpty) {
      continue;
    }
    void add(int episode, double? rating, String? review, String? emotion) {
      final half =
          rating != null && rating.isFinite && rating > 0 && rating <= 5
          ? (rating * 2).round().clamp(1, 10)
          : null;
      final comment = String.fromCharCodes(
        (review ?? '').trim().runes.take(2000),
      );
      final index = socialEmotionKeys.indexOf(emotion ?? '');
      if (half == null && comment.isEmpty && index < 0) return;
      rows.putIfAbsent(
        '${entry.kind.index}:$catalog:$episode',
        () => {
          'work_key': workKey,
          'kind': entry.kind.index,
          'catalog_id': catalog,
          'episode': episode,
          'rating': half,
          'review': comment,
          'emotion': index < 0 ? null : index,
        },
      );
    }

    if (!entry.privateReview) add(0, entry.rating, entry.review, null);
    if (!entry.episodic) continue;
    final keys = {
      ...entry.subRatings.keys,
      ...entry.subReviews.keys,
      ...entry.subEmotions.keys,
    }.toList()..sort();
    for (final key in keys) {
      if (!key.startsWith('episode:')) continue;
      final number = int.tryParse(key.substring(8));
      if (number == null ||
          number < 1 ||
          number > 100000 ||
          key != 'episode:$number' ||
          entry.privateEpisodeReviews.contains(number)) {
        continue;
      }
      add(
        number,
        entry.subRatings[key],
        entry.subReviews[key],
        entry.subEmotions[key],
      );
    }
  }
  final keys = rows.keys.toList()..sort();
  return [for (final key in keys) rows[key]!];
}

List<Map<String, Object>> privateSocialReviewKeys(
  Iterable<MediaEntry> entries,
) {
  final rows = <String, Map<String, Object>>{};
  for (final entry in entries) {
    if (!entry.privateReview && entry.privateEpisodeReviews.isEmpty) continue;
    final catalog = socialCatalogId(entry);
    if (catalog.isEmpty) continue;
    for (final episode in [
      if (entry.privateReview) 0,
      ...entry.privateEpisodeReviews,
    ]) {
      if (episode < 0 || episode > 100000) continue;
      final key = '${entry.kind.index}:$catalog:$episode';
      rows[key] = {
        'kind': entry.kind.index,
        'catalog_id': catalog,
        'episode': episode,
      };
    }
  }
  if (rows.isEmpty) return [];
  // A distinct public platform instance may retain its own evaluation.
  for (final row in socialReviewProjection(entries, {})) {
    rows.remove('${row['kind']}:${row['catalog_id']}:${row['episode']}');
  }
  return rows.values.toList();
}

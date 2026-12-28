// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Read-only catalog aggregate; never a local rating or a review.
class EpisodeExternalRating {
  const EpisodeExternalRating._(this.source, this.score, this.votes);

  final String source;
  final double? score;
  final int? votes;

  static double? _score(Object? raw) =>
      raw is num && raw.isFinite && raw > 0 && raw <= 10
      ? raw.toDouble()
      : null;

  static EpisodeExternalRating tmdb(Map row) {
    final votes = row['vote_count'];
    final count = votes is int && votes >= 0 ? votes : null;
    return EpisodeExternalRating._(
      'TMDB',
      count != null && count > 0 ? _score(row['vote_average']) : null,
      count,
    );
  }

  static EpisodeExternalRating tvmaze(Map row) {
    final rating = row['rating'];
    return EpisodeExternalRating._(
      'TVmaze (CC BY-SA)',
      rating is Map ? _score(rating['average']) : null,
      null,
    );
  }

  static EpisodeExternalRating? fromJson(Object? raw) {
    if (raw is! Map) return null;
    if (raw['source'] == 'TMDB') {
      return tmdb({'vote_average': raw['score'], 'vote_count': raw['votes']});
    }
    if (raw['source'] == 'TVmaze (CC BY-SA)') {
      return tvmaze({
        'rating': {'average': raw['score']},
      });
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'source': source,
    'score': score,
    'votes': votes,
  };

  String get shortLabel =>
      score?.toStringAsFixed(1).replaceAll('.', ',') ?? 'Sem nota';

  String get description =>
      '${score == null ? 'Sem nota' : '$shortLabel/10'}'
      '${votes == null ? '' : ' · $votes ${votes == 1 ? 'voto' : 'votos'}'}'
      ' · $source';
}

Color episodeRatingColor(ColorScheme colors, EpisodeExternalRating? rating) {
  final score = rating?.score;
  if (score == null) return colors.surfaceContainerHighest;
  return Color.lerp(
    colors.errorContainer,
    colors.primaryContainer,
    score / 10,
  )!;
}

class EpisodeExternalRatingLine extends StatelessWidget {
  const EpisodeExternalRatingLine({super.key, required this.rating});

  final EpisodeExternalRating? rating;

  @override
  Widget build(BuildContext context) => Text(
    'Nota externa: ${rating?.description ?? 'Sem nota'}',
    style: Theme.of(context).textTheme.bodyMedium,
  );
}

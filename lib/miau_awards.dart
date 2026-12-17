import 'library.dart';

enum AwardPrize {
  gold('Miau de Ouro'),
  hairball('Bola de Pelo de Ouro');

  const AwardPrize(this.label);
  final String label;
}

enum AwardCategory {
  bestFilm(AwardPrize.gold, MediaKind.film, 'Melhor Filme', 'best_film'),
  bestSeries(AwardPrize.gold, MediaKind.series, 'Melhor Série', 'best_series'),
  bestAnime(AwardPrize.gold, MediaKind.anime, 'Melhor Anime', 'best_anime'),
  bestGame(AwardPrize.gold, MediaKind.game, 'Melhor Jogo', 'best_game'),
  worstFilm(AwardPrize.hairball, MediaKind.film, 'Pior Filme', 'worst_film'),
  worstSeries(AwardPrize.hairball, MediaKind.series, 'Pior Série', 'worst_series'),
  worstAnime(AwardPrize.hairball, MediaKind.anime, 'Pior Anime', 'worst_anime'),
  worstGame(AwardPrize.hairball, MediaKind.game, 'Pior Jogo', 'worst_game');

  const AwardCategory(this.prize, this.kind, this.label, this.key);
  final AwardPrize prize;
  final MediaKind kind;
  final String label;
  final String key;
}

enum AwardModeration { pending, approved, rejected }

/// Approved by a trusted moderator, never by the visitor's device.
/// Canonical ID refers to the edition's server-side work registry.
class AwardNominee {
  const AwardNominee({
    required this.workId,
    required this.category,
    required this.title,
    required this.releaseYear,
    required this.moderation,
  });
  final String workId;
  final AwardCategory category;
  final String title;
  final int releaseYear;
  final AwardModeration moderation;
}

class AwardEdition {
  const AwardEdition({
    required this.year,
    this.nominees = const [],
  });
  final int year;
  final List<AwardNominee> nominees;

  List<AwardNominee> approvedFor(AwardCategory category) {
    final seen = <String>{};
    return nominees.where((row) {
      return row.category == category &&
          row.releaseYear == year &&
          row.title.trim().isNotEmpty &&
          row.workId.trim().isNotEmpty &&
          row.moderation == AwardModeration.approved &&
          seen.add(row.workId);
    }).toList()
      ..sort((a, b) {
        final order = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return order == 0 ? a.workId.compareTo(b.workId) : order;
      });
  }
}

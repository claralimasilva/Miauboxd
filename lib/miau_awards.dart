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
  bestBook(AwardPrize.gold, MediaKind.book, 'Melhor Livro', 'best_book'),
  worstFilm(AwardPrize.hairball, MediaKind.film, 'Pior Filme', 'worst_film'),
  worstSeries(
    AwardPrize.hairball,
    MediaKind.series,
    'Pior Série',
    'worst_series',
  ),
  worstAnime(AwardPrize.hairball, MediaKind.anime, 'Pior Anime', 'worst_anime'),
  worstGame(AwardPrize.hairball, MediaKind.game, 'Pior Jogo', 'worst_game'),
  worstBook(AwardPrize.hairball, MediaKind.book, 'Pior Livro', 'worst_book');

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
    this.poster = '',
    this.origin = 'community',
    this.catalogIds = const [],
  });
  final String workId;
  final AwardCategory category;
  final String title;
  final int releaseYear;
  final AwardModeration moderation;
  final String poster;
  final String origin;
  final List<String> catalogIds;

  /// The award UUID is never used as a library identity.
  MediaEntry? get catalogEntry {
    final ids = catalogIds
        .where(
          (id) =>
              awardCatalogId(
                MediaEntry(id: id, title: title, kind: category.kind),
              ) ==
              id,
        )
        .toSet()
        .toList();
    if (ids.isEmpty) return null;
    const priorities = [
      'isbn',
      'openlibrary',
      'google',
      'applebooks',
      'tmdb',
      'mal',
      'anilist',
      'rawg',
      'igdb',
      'imdb',
      'tvmaze',
      'steam',
    ];
    ids.sort((a, b) {
      final order = priorities
          .indexOf(a.split(':').first)
          .compareTo(priorities.indexOf(b.split(':').first));
      return order == 0 ? a.compareTo(b) : order;
    });
    final id = ids.first;
    final source = switch (id.split(':').first) {
      'isbn' => 'ISBN',
      'openlibrary' => 'Open Library',
      'google' => 'Google Books',
      'applebooks' => 'Apple Books',
      'tmdb' => 'TMDB',
      'imdb' => 'OMDb',
      'tvmaze' => 'TVMaze',
      'mal' => 'MAL',
      'anilist' => 'AniList',
      'rawg' => 'RAWG',
      'igdb' => 'IGDB',
      'steam' => 'Steam',
      _ => '',
    };
    return MediaEntry(
      id: id,
      title: title,
      kind: category.kind,
      poster: validCatalogPoster(poster) ? poster : '',
      releaseYear: releaseYear.toString(),
      source: source,
      externalIds: ids.skip(1).toList(),
    );
  }

  String get originLabel => switch (origin) {
    'award' => 'Premiação',
    'rating' => 'Avaliações externas',
    _ => 'Comunidade',
  };
}

class AwardEdition {
  const AwardEdition({
    required this.year,
    this.nominees = const [],
    this.rules = '',
    this.opensAt,
    this.closesAt,
    this.isOpen = false,
    this.nominationsOpen = false,
    this.hasResults = false,
    this.booksEnabled = false,
  });
  final int year;
  final bool booksEnabled;
  final List<AwardNominee> nominees;
  final String rules;
  final DateTime? opensAt, closesAt;
  final bool isOpen, hasResults, nominationsOpen;

  bool acceptsSuggestions(DateTime now) =>
      nominationsOpen && opensAt != null && now.isBefore(opensAt!);

  factory AwardEdition.fromJson(Map<String, dynamic> json) {
    final year = json['year'] as int;
    final rows = json['nominees'] as List;
    if (rows.length > 2000) throw const FormatException('Invalid slate');
    return AwardEdition(
      year: year,
      rules: json['rules'] as String,
      opensAt: DateTime.parse(json['opens_at'] as String),
      closesAt: DateTime.parse(json['closes_at'] as String),
      isOpen: json['is_open'] == true,
      nominationsOpen: json['nominations_open'] == true,
      booksEnabled: json['books_enabled'] == true,
      hasResults: json['has_results'] == true,
      nominees: [
        for (final row in rows)
          AwardNominee(
            workId: row['work_id'] as String,
            title: row['title'] as String,
            category: AwardCategory.values.firstWhere(
              (c) => c.key == row['category'],
            ),
            releaseYear: row['release_year'] as int,
            moderation: AwardModeration.approved,
            poster: row['poster'] as String? ?? '',
            origin: row['origin'] as String? ?? 'community',
            catalogIds:
                (row['catalog_ids'] as List?)?.whereType<String>().toList() ??
                const [],
          ),
      ],
    );
  }

  List<AwardNominee> approvedFor(AwardCategory category) {
    final seen = <String>{};
    return nominees.where((row) {
      return row.category == category &&
          row.releaseYear > 0 &&
          row.releaseYear <= year &&
          row.title.trim().isNotEmpty &&
          row.workId.trim().isNotEmpty &&
          row.moderation == AwardModeration.approved &&
          seen.add(row.workId);
    }).toList()..sort((a, b) {
      final order = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return order == 0 ? a.workId.compareTo(b.workId) : order;
    });
  }
}

/// Only identifiers accepted by the server's nomination guard.
String? awardCatalogId(MediaEntry entry) {
  if (entry.isSoftware) return null;
  final pattern = switch (entry.kind) {
    MediaKind.film => r'^(tmdb:movie:[1-9][0-9]{0,11}|imdb:tt[0-9]+)$',
    MediaKind.series =>
      r'^(tmdb:tv:[1-9][0-9]{0,11}|tvmaze:[1-9][0-9]{0,11}|imdb:tt[0-9]+)$',
    MediaKind.anime => r'^(mal|anilist):[1-9][0-9]{0,11}$',
    MediaKind.game => r'^(rawg|steam|igdb):[1-9][0-9]{0,11}$',
    MediaKind.book => 
      r'^(isbn:(978|979)[0-9]{10}|openlibrary:/works/OL[0-9]{1,12}W|google:[A-Za-z0-9_-]{1,40}|applebooks:[1-9][0-9]{0,11}),
  };
  final valid = RegExp(pattern);
  return [
    entry.id,
    ...catalogIdentifiers(entry),
  ].where(valid.hasMatch).firstOrNull;
}

AwardCategory awardCategoryFor(AwardPrize prize, MediaKind kind) =>
    AwardCategory.values.firstWhere((c) => c.prize == prize && c.kind == kind);
,
  };
  final valid = RegExp(pattern);
  return [
    entry.id,
    ...catalogIdentifiers(entry),
  ].where(valid.hasMatch).firstOrNull;
}

AwardCategory awardCategoryFor(AwardPrize prize, MediaKind kind) =>
    AwardCategory.values.firstWhere((c) => c.prize == prize && c.kind == kind);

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
    this.booksSupplementState = 'none',
    this.bookNominationsOpen = false,
  });
  final int year;
  final bool booksEnabled;
  final String booksSupplementState;
  final bool bookNominationsOpen;
  final List<AwardNominee> nominees;
  final String rules;
  final DateTime? opensAt, closesAt;
  final bool isOpen, hasResults, nominationsOpen;

  bool acceptsSuggestions(DateTime now) =>
      nominationsOpen && opensAt != null && now.isBefore(opensAt!);

  bool acceptsBookSupplementSuggestions(DateTime now) =>
      bookNominationsOpen && closesAt != null && now.isBefore(closesAt!);

  factory AwardEdition.fromJson(Map<String, dynamic> json) {
    final year = json['year'] as int;
    final rows = json['nominees'] as List;
    if (rows.length > 2000) throw const FormatException('Invalid slate');
    final parsedNominees = [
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
    ];
    return AwardEdition(
      year: year,
      rules: json['rules'] as String,
      opensAt: DateTime.parse(json['opens_at'] as String),
      closesAt: DateTime.parse(json['closes_at'] as String),
      isOpen: json['is_open'] == true,
      nominationsOpen: json['nominations_open'] == true,
      booksEnabled:
          json['books_enabled'] == true ||
          parsedNominees.any((n) => n.category.kind == MediaKind.book),
      booksSupplementState: json['books_supplement_state'] as String? ?? 'none',
      bookNominationsOpen: json['book_nominations_open'] == true,
      hasResults: json['has_results'] == true,
      nominees: parsedNominees,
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
    MediaKind.book => r'^(isbn:(978|979)[0-9]{10}|openlibrary:/works/OL[0-9]{1,12}W|google:[A-Za-z0-9_-]{1,40}|applebooks:[1-9][0-9]{0,11})$',
  };
  final valid = RegExp(pattern);
  return [
    entry.id,
    ...catalogIdentifiers(entry),
    ...entry.externalIds.map((id) => id.trim()),
  ].where(valid.hasMatch).firstOrNull;
}

AwardCategory awardCategoryFor(AwardPrize prize, MediaKind kind) =>
    AwardCategory.values.firstWhere((c) => c.prize == prize && c.kind == kind);

MediaKind awardMediaKindFromKey(String key) => switch (key) {
  'film' => MediaKind.film,
  'series' => MediaKind.series,
  'anime' => MediaKind.anime,
  'game' => MediaKind.game,
  'book' => MediaKind.book,
  _ => throw FormatException('Unknown award kind: $key'),
};

class AwardExistingWork {
  const AwardExistingWork({
    required this.workId,
    required this.kind,
    required this.title,
    required this.releaseYear,
    this.poster = '',
    this.catalogIds = const [],
    this.approvedCategories = const [],
  });
  final String workId;
  final MediaKind kind;
  final String title;
  final int releaseYear;
  final String poster;
  final List<String> catalogIds;
  final List<String> approvedCategories;

  bool isApprovedIn(AwardCategory category) =>
      approvedCategories.contains(category.key);

  factory AwardExistingWork.fromJson(Map<String, dynamic> json) =>
      AwardExistingWork(
        workId: json['work_id'] as String,
        kind: awardMediaKindFromKey(json['kind'] as String),
        title: json['title'] as String,
        releaseYear: json['release_year'] as int,
        poster: json['poster'] as String? ?? '',
        catalogIds:
            (json['catalog_ids'] as List?)?.whereType<String>().toList() ??
            const [],
        approvedCategories:
            (json['approved_categories'] as List?)
                ?.whereType<String>()
                .toList() ??
            const [],
      );
}

class AwardPendingSuggestion {
  const AwardPendingSuggestion({
    required this.year,
    required this.category,
    required this.catalogId,
    required this.title,
    required this.suggestionCount,
    this.firstSuggestedAt,
    this.lastSuggestedAt,
    this.matchedWorkId,
    this.matchedTitle,
    this.matchedPoster = '',
    this.matchedReleaseYear,
    this.alreadyInCategory = false,
    this.existingAliases = const [],
  });
  final int year;
  final AwardCategory category;
  final String catalogId;
  final String title;
  final int suggestionCount;
  final DateTime? firstSuggestedAt, lastSuggestedAt;
  final String? matchedWorkId, matchedTitle;
  final String matchedPoster;
  final int? matchedReleaseYear;
  final bool alreadyInCategory;
  final List<String> existingAliases;

  String get displayTitle =>
      (matchedTitle != null && matchedTitle!.trim().isNotEmpty)
      ? matchedTitle!
      : title;

  factory AwardPendingSuggestion.fromJson(Map<String, dynamic> json) =>
      AwardPendingSuggestion(
        year: json['year'] as int,
        category: AwardCategory.values.firstWhere(
          (c) => c.key == json['category'],
        ),
        catalogId: json['catalog_id'] as String,
        title: json['title'] as String,
        suggestionCount: (json['suggestion_count'] as num?)?.toInt() ?? 1,
        firstSuggestedAt: json['first_suggested_at'] is String
            ? DateTime.tryParse(json['first_suggested_at'] as String)
            : null,
        lastSuggestedAt: json['last_suggested_at'] is String
            ? DateTime.tryParse(json['last_suggested_at'] as String)
            : null,
        matchedWorkId: json['matched_work_id'] as String?,
        matchedTitle: json['matched_title'] as String?,
        matchedPoster: json['matched_poster'] as String? ?? '',
        matchedReleaseYear: (json['matched_release_year'] as num?)?.toInt(),
        alreadyInCategory: json['already_in_category'] == true,
        existingAliases:
            (json['existing_aliases'] as List?)?.whereType<String>().toList() ??
            const [],
      );
}

class AwardModerationQueue {
  const AwardModerationQueue({
    required this.year,
    required this.published,
    required this.canModerate,
    this.canModerateBooksSupplement = false,
    this.canStartBooksSupplement = false,
    this.canOpenBooksSupplement = false,
    this.booksSupplementState = 'none',
    this.bestBookApprovedCount = 0,
    this.worstBookApprovedCount = 0,
    this.items = const [],
    this.existingWorks = const [],
  });
  final int year;
  final bool published;
  final bool canModerate;
  final bool canModerateBooksSupplement;
  final bool canStartBooksSupplement;
  final bool canOpenBooksSupplement;
  final String booksSupplementState;
  final int bestBookApprovedCount;
  final int worstBookApprovedCount;
  final List<AwardPendingSuggestion> items;
  final List<AwardExistingWork> existingWorks;

  bool canApproveItem(AwardPendingSuggestion item) =>
      canModerate ||
      (canModerateBooksSupplement && item.category.kind == MediaKind.book);

  List<AwardExistingWork> approvedWorksForCategory(AwardCategory category) =>
      existingWorks
          .where((w) => w.kind == category.kind && w.isApprovedIn(category))
          .toList();

  factory AwardModerationQueue.fromJson(
    Map<String, dynamic> json,
  ) => AwardModerationQueue(
    year: json['year'] as int,
    published: json['published'] == true,
    canModerate: json['can_moderate'] == true,
    canModerateBooksSupplement: json['can_moderate_books_supplement'] == true,
    canStartBooksSupplement: json['can_start_books_supplement'] == true,
    canOpenBooksSupplement: json['can_open_books_supplement'] == true,
    booksSupplementState: json['books_supplement_state'] as String? ?? 'none',
    bestBookApprovedCount:
        (json['best_book_approved_count'] as num?)?.toInt() ?? 0,
    worstBookApprovedCount:
        (json['worst_book_approved_count'] as num?)?.toInt() ?? 0,
    items: [
      for (final row in (json['items'] as List? ?? const []))
        AwardPendingSuggestion.fromJson(row as Map<String, dynamic>),
    ],
    existingWorks: [
      for (final row in (json['existing_works'] as List? ?? const []))
        AwardExistingWork.fromJson(row as Map<String, dynamic>),
    ],
  );
}

class AwardModerationOutcome {
  const AwardModerationOutcome({
    required this.decision,
    this.workId,
    required this.updatedSuggestions,
    this.deduplicated = false,
  });
  final String decision;
  final String? workId;
  final int updatedSuggestions;
  final bool deduplicated;

  factory AwardModerationOutcome.fromJson(Map<String, dynamic> json) =>
      AwardModerationOutcome(
        decision: json['decision'] as String,
        workId: json['work_id'] as String?,
        updatedSuggestions: (json['updated_suggestions'] as num?)?.toInt() ?? 0,
        deduplicated: json['deduplicated'] == true,
      );
}

part of 'library.dart';

Map<String, Object?> _encodeMediaEntry(MediaEntry entry) => {
  'id': entry.id,
  if (entry.incarnationId case final id?) incarnationIdKey: id,
  'title': entry.title,
  'kind': entry.kind.name,
  'synopsis': entry.synopsis,
  'status': entry.status.name,
  'total': entry.total,
  'progress': entry.progress,
  'rating': entry.rating,
  'review': entry.review,
  if (entry.privateReview) 'privateReview': true,
  if (entry.privateEpisodeReviews.isNotEmpty)
    'privateEpisodeReviews': entry.privateEpisodeReviews.toList()..sort(),
  'poster': entry.poster,
  'externalRating': entry.externalRating,
  'source': entry.source,
  'sourceUrl': entry.sourceUrl,
  'externalIds': entry.externalIds,
  'releaseYear': entry.releaseYear,
  'runtimeMinutes': entry.runtimeMinutes,
  if (entry.kind == MediaKind.book) ...{
    'bookAuthor': entry.bookAuthor,
    if (entry.comicCatalogTitles.isNotEmpty)
      'comicCatalogTitles': entry.comicCatalogTitles,
    if (entry.isFanfic) 'bookFanfic': true,
    if (entry.bookCharacters.isNotEmpty)
      'bookCharacters': normalizeBookCharacters(entry.bookCharacters),
    'bookPublisher': entry.bookPublisher,
    'bookIsbn': entry.bookIsbn,
    'bookLanguage': entry.bookLanguage,
    if (entry.bookImportDetails.isNotEmpty)
      'bookImportDetails': entry.bookImportDetails,
    if (entry._bookPercent != null) 'bookPercent': entry._bookPercent,
  },
  if (entry.reminder != null) 'reminder': entry.reminder!.toJson(),
  'genres': entry.genres,
  'platforms': entry.platforms,
  'history': entry.history.map((record) => record.toJson()).toList(),
  'playtimeSnapshots': entry.playtimeSnapshots
      .map((row) => row.toJson())
      .toList(),
  'watchedEpisodes': entry.watchedEpisodes.toList()..sort(),
  'favorite': entry.favorite,
  if (entry.gameStoryPercent != null)
    'gameStoryPercent': entry.gameStoryPercent,
  'gameHundredPercent': entry.gameHundredPercent,
  'gamePlatinum': entry.gamePlatinum,
  'favoriteEpisodes': entry.favoriteEpisodes.toList()..sort(),
  'playStation': entry.playStation.map(
    (id, game) => MapEntry(id, game.toJson()),
  ),
  'steamAppId': entry.steamAppId,
  'steamMinutes': entry.steamMinutes,
  'steamUnlocked': entry.steamUnlocked,
  'steamAchievements': entry.steamAchievements,
  'steamLastPlayed': entry.steamLastPlayed?.toUtc().toIso8601String(),
  'subRatings': entry.subRatings,
  'subReviews': entry.subReviews,
  'subEmotions': entry.subEmotions,
};

MediaEntry _decodeMediaEntry(Map<String, dynamic> json) => MediaEntry(
  id: json['id'] as String,
  incarnationId: switch (json[incarnationIdKey]) {
    final String id => id,
    _ => null,
  },
  title: json['title'] as String,
  kind: MediaKind.values.byName(json['kind'] as String),
  synopsis: json['synopsis'] as String,
  status: MediaStatus.values.byName(json['status'] as String),
  total: json['total'] as int,
  progress: json['progress'] as int,
  rating: (json['rating'] as num).toDouble(),
  review: json['review'] as String,
  privateReview: json['privateReview'] == true,
  privateEpisodeReviews: (json['privateEpisodeReviews'] as List? ?? [])
      .whereType<int>()
      .where((n) => n > 0)
      .toSet(),
  poster: json['poster'] as String? ?? '',
  externalRating: json['externalRating'] as String? ?? '',
  source: json['source'] as String? ?? '',
  sourceUrl: json['sourceUrl'] as String? ?? '',
  externalIds: (json['externalIds'] as List? ?? [])
      .whereType<String>()
      .toList(),
  releaseYear: json['releaseYear'] as String? ?? '',
  runtimeMinutes: json['runtimeMinutes'] as int?,
  bookAuthor: json['bookAuthor'] as String? ?? '',
  comicCatalogTitles: (json['comicCatalogTitles'] as List? ?? [])
      .whereType<String>()
      .toList(),
  bookFanfic: json['bookFanfic'] == true,
  bookCharacters: normalizeBookCharacters(
    json['bookCharacters'] is List ? json['bookCharacters'] as List : const [],
  ),
  bookPublisher: json['bookPublisher'] as String? ?? '',
  bookIsbn: json['bookIsbn'] as String? ?? '',
  bookLanguage: json['bookLanguage'] as String? ?? '',
  bookImportDetails: _decodeBookImportDetails(json['bookImportDetails']),
  bookPercent: json['bookPercent'] as int?,
  reminder: json['reminder'] == null
      ? null
      : WorkReminder.fromJson(json['reminder'] as Map<String, dynamic>),
  genres: (json['genres'] as List? ?? []).whereType<String>().toList(),
  platforms: (json['platforms'] as List? ?? []).whereType<String>().toList(),
  watchedEpisodes: (json['watchedEpisodes'] as List?)?.cast<int>().toSet(),
  favorite: json['favorite'] as bool? ?? false,
  gameStoryPercent:
      json['gameStoryPercent'] is int &&
          (json['gameStoryPercent'] as int) >= 0 &&
          (json['gameStoryPercent'] as int) <= 100
      ? json['gameStoryPercent'] as int
      : null,
  gameHundredPercent: json['gameHundredPercent'] == true,
  gamePlatinum: json['gamePlatinum'] == true,
  favoriteEpisodes: (json['favoriteEpisodes'] as List? ?? [])
      .whereType<int>()
      .where((number) => number > 0)
      .toSet(),
  playStation: (json['playStation'] as Map<String, dynamic>?)?.map(
    (id, value) =>
        MapEntry(id, PlayStationGame.fromJson(value as Map<String, dynamic>)),
  ),
  steamAppId: json['steamAppId'] as int?,
  steamMinutes: json['steamMinutes'] as int?,
  steamUnlocked: json['steamUnlocked'] as int?,
  steamAchievements: json['steamAchievements'] as int?,
  steamLastPlayed: DateTime.tryParse(json['steamLastPlayed'] as String? ?? ''),
  subRatings: (json['subRatings'] as Map<String, dynamic>?)?.map(
    (key, value) => MapEntry(key, (value as num).toDouble()),
  ),
  subReviews: (json['subReviews'] as Map<String, dynamic>?)
      ?.cast<String, String>(),
  subEmotions: (json['subEmotions'] as Map<String, dynamic>?)
      ?.cast<String, String>(),
  playtimeSnapshots: (json['playtimeSnapshots'] as List? ?? [])
      .map((row) => PlaytimeSnapshot.fromJson(row as Map<String, dynamic>))
      .toList(),
  history: (json['history'] as List? ?? [])
      .map((record) => ActivityRecord.fromJson(record as Map<String, dynamic>))
      .toList(),
);

Map<String, String> _decodeBookImportDetails(Object? value) {
  if (value is! Map) return const {};
  const allowed = {
    'sourceId',
    'authorSort',
    'averageRating',
    'binding',
    'originalYear',
    'shelves',
    'shelfPositions',
    'originalStatus',
    'privateNotes',
    'readCount',
    'ownedCopies',
    'dateAdded',
    'dateStarted',
    'dateRead',
    'spoiler',
  };
  return Map.unmodifiable({
    for (final key in allowed)
      if (value[key] case final String field)
        if (field.length <= (key == 'privateNotes' ? 16384 : 4096)) key: field,
  });
}

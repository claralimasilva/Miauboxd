import 'dart:convert';

enum MediaKind { series, film, anime, game }

enum MediaStatus { planned, active, completed, paused, dropped }

class ActivityRecord {
  const ActivityRecord(this.at, this.episode, this.label, {this.minutes});

  final DateTime at;
  final int? episode;
  final String label;
  final int? minutes;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'episode': episode,
    'label': label,
    'minutes': minutes,
  };

  factory ActivityRecord.fromJson(Map<String, dynamic> json) => ActivityRecord(
    DateTime.parse(json['at'] as String),
    json['episode'] as int?,
    json['label'] as String,
    minutes: json['minutes'] as int?,
  );
}

class PlayStationGame {
  const PlayStationGame({
    required this.id,
    required this.platform,
    this.minutes,
    this.lastPlayed,
    this.progress,
    this.bronze,
    this.silver,
    this.gold,
    this.platinum,
  });

  final String id;
  final String platform;
  final int? minutes;
  final DateTime? lastPlayed;
  final int? progress;
  final int? bronze;
  final int? silver;
  final int? gold;
  final int? platinum;

  Map<String, Object?> toJson() => {
    'id': id,
    'platform': platform,
    'minutes': minutes,
    'lastPlayed': lastPlayed?.toUtc().toIso8601String(),
    'progress': progress,
    'bronze': bronze,
    'silver': silver,
    'gold': gold,
    'platinum': platinum,
  };

  factory PlayStationGame.fromJson(Map<String, dynamic> json) =>
      PlayStationGame(
        id: json['id'] as String,
        platform: json['platform'] as String,
        minutes: json['minutes'] as int?,
        lastPlayed: DateTime.tryParse(json['lastPlayed'] as String? ?? ''),
        progress: json['progress'] as int?,
        bronze: json['bronze'] as int?,
        silver: json['silver'] as int?,
        gold: json['gold'] as int?,
        platinum: json['platinum'] as int?,
      );

  PlayStationGame merge(PlayStationGame next) => PlayStationGame(
    id: id,
    platform: next.platform,
    minutes: next.minutes ?? minutes,
    lastPlayed: next.lastPlayed ?? lastPlayed,
    progress: next.progress ?? progress,
    bronze: next.bronze ?? bronze,
    silver: next.silver ?? silver,
    gold: next.gold ?? gold,
    platinum: next.platinum ?? platinum,
  );
}

class PlaytimeSnapshot {
  const PlaytimeSnapshot(this.source, this.at, this.minutes);
  final String source;
  final DateTime at;
  final int minutes;

  Map<String, Object?> toJson() => {
    'source': source,
    'at': at.toUtc().toIso8601String(),
    'minutes': minutes,
  };

  factory PlaytimeSnapshot.fromJson(Map<String, dynamic> json) =>
      PlaytimeSnapshot(
        json['source'] as String,
        DateTime.parse(json['at'] as String),
        json['minutes'] as int,
      );
}

class MediaEntry {
  MediaEntry({
    required this.id,
    required this.title,
    required this.kind,
    this.synopsis = '',
    this.status = MediaStatus.planned,
    this.total = 0,
    this.progress = 0,
    this.rating = 0,
    this.review = '',
    this.poster = '',
    this.externalRating = '',
    this.source = '',
    this.sourceUrl = '',
    this.externalIds = const [],
    this.releaseYear = '',
    this.runtimeMinutes,
    this.genres = const [],
    this.platforms = const [],
    List<ActivityRecord>? history,
    List<PlaytimeSnapshot>? playtimeSnapshots,
    Set<int>? watchedEpisodes,
    Set<int>? favoriteEpisodes,
    this.favorite = false,
    this.gameHundredPercent = false,
    this.gamePlatinum = false,
    this.steamAppId,
    this.steamMinutes,
    this.steamUnlocked,
    this.steamAchievements,
    this.steamLastPlayed,
    Map<String, PlayStationGame>? playStation,
    Map<String, double>? subRatings,
    Map<String, String>? subReviews,
    Map<String, String>? subEmotions,
  }) : playStation = {...?playStation},
       history = [...?history],
       playtimeSnapshots = [...?playtimeSnapshots],
       favoriteEpisodes = {...?favoriteEpisodes},
       subRatings = {...?subRatings},
       subReviews = {...?subReviews},
       subEmotions = {...?subEmotions},
       watchedEpisodes = Set<int>.of(
         watchedEpisodes ?? {for (var i = 1; i <= progress; i++) i},
       );

  final String id;
  final String title;
  final MediaKind kind;
  final String synopsis;
  final String poster;
  final String externalRating;
  final String source;
  final String sourceUrl;
  final List<String> externalIds;
  final String releaseYear;
  final int? runtimeMinutes;
  final List<String> genres;
  final List<String> platforms;
  final List<ActivityRecord> history;
  final List<PlaytimeSnapshot> playtimeSnapshots;
  final Set<int> watchedEpisodes;
  final Set<int> favoriteEpisodes;
  bool favorite;
  bool gameHundredPercent;
  bool gamePlatinum;
  final Map<String, PlayStationGame> playStation;
  int? steamAppId;
  int? steamMinutes;
  int? steamUnlocked;
  int? steamAchievements;
  DateTime? steamLastPlayed;
  final Map<String, double> subRatings;
  final Map<String, String> subReviews;
  final Map<String, String> subEmotions;
  MediaStatus status;
  int total;
  int progress;
  double rating;
  String review;

  int get manualGameMinutes => kind != MediaKind.game
      ? 0
      : history.fold(0, (sum, record) => sum + (record.minutes ?? 0));

  void capturePlaytime(DateTime at) {
    if (kind != MediaKind.game) return;
    // Index the last record for each source once instead of scanning the
    // entire playtime history separately for every linked platform.
    final latest = <String, PlaytimeSnapshot>{
      for (final row in playtimeSnapshots) row.source: row,
    };
    void capture(String source, int? minutes) {
      if (minutes == null || minutes < 0) return;
      final previous = latest[source];
      if (previous != null && !at.isAfter(previous.at)) return;
      if (previous != null &&
          previous.minutes == minutes &&
          previous.at.toLocal().year == at.toLocal().year &&
          previous.at.toLocal().month == at.toLocal().month &&
          previous.at.toLocal().day == at.toLocal().day) {
        return;
      }
      final snapshot = PlaytimeSnapshot(source, at, minutes);
      playtimeSnapshots.add(snapshot);
      latest[source] = snapshot;
    }

    if (steamAppId != null) capture('Steam:$steamAppId', steamMinutes);
    for (final game in playStation.values) {
      capture('${game.platform}:${game.id}', game.minutes);
    }
  }

  bool get episodic => kind == MediaKind.series || kind == MediaKind.anime;

  int get nextUnwatched {
    var number = 1;
    while (watchedEpisodes.contains(number)) {
      number++;
    }
    return number;
  }

  void setEpisodeFavorite(int number, bool value) {
    if (!episodic || number < 1) return;
    if (value) {
      if (total > 0 && number > total) return;
      favoriteEpisodes.add(number);
    } else {
      favoriteEpisodes.remove(number);
    }
  }

  void syncEpisodeProgress() {
    progress = watchedEpisodes.length;
    status = total > 0 && progress >= total
        ? MediaStatus.completed
        : MediaStatus.active;
  }

  void setEpisodeWatched(
    int number,
    bool watched, {
    DateTime? at,
    int? minutes,
  }) {
    if (!episodic || number < 1 || (total > 0 && number > total)) return;
    if (watched) {
      if (watchedEpisodes.add(number) && at != null) {
        history.add(
          ActivityRecord(
            at,
            number,
            history.any((record) => record.episode == number)
                ? 'Episódio $number reassistido'
                : 'Episódio $number assistido',
            minutes: minutes != null && minutes > 0 ? minutes : null,
          ),
        );
      }
    } else {
      watchedEpisodes.remove(number);
    }
    syncEpisodeProgress();
  }

  void markEpisodes(Iterable<int> numbers) {
    for (final number in numbers) {
      setEpisodeWatched(number, true);
    }
  }

  /// Clear only the selected episodes, preserving historical activity and feedback.
  void unmarkEpisodes(Iterable<int> numbers) {
    if (!episodic) return;
    final changed = numbers.toSet().intersection(watchedEpisodes);
    if (changed.isEmpty) return;
    watchedEpisodes.removeAll(changed);
    syncEpisodeProgress();
  }

  void startRewatch() {
    if (!episodic) return;
    watchedEpisodes.clear();
    syncEpisodeProgress();
  }

  void advance() {
    if (status == MediaStatus.completed) return;
    if (episodic) {
      setEpisodeWatched(nextUnwatched, true);
    } else {
      status = MediaStatus.completed;
    }
  }

  void recordActivity(DateTime at, {bool gameSession = false}) {
    if (gameSession &&
        kind == MediaKind.game &&
        status != MediaStatus.completed) {
      status = MediaStatus.active;
      history.add(ActivityRecord(at, null, 'Jogou'));
      return;
    }
    if (status == MediaStatus.completed) {
      if (kind == MediaKind.film) {
        history.add(ActivityRecord(at, null, 'Filme reassistido'));
      }
      return;
    }
    if (episodic) {
      setEpisodeWatched(nextUnwatched, true, at: at);
    } else {
      advance();
      history.add(
        ActivityRecord(
          at,
          null,
          kind == MediaKind.game ? 'Jogo concluído' : 'Filme assistido',
        ),
      );
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'kind': kind.name,
    'synopsis': synopsis,
    'status': status.name,
    'total': total,
    'progress': progress,
    'rating': rating,
    'review': review,
    'poster': poster,
    'externalRating': externalRating,
    'source': source,
    'sourceUrl': sourceUrl,
    'externalIds': externalIds,
    'releaseYear': releaseYear,
    'runtimeMinutes': runtimeMinutes,
    'genres': genres,
    'platforms': platforms,
    'history': history.map((record) => record.toJson()).toList(),
    'playtimeSnapshots': playtimeSnapshots.map((row) => row.toJson()).toList(),
    'watchedEpisodes': watchedEpisodes.toList()..sort(),
    'favorite': favorite,
    'gameHundredPercent': gameHundredPercent,
    'gamePlatinum': gamePlatinum,
    'favoriteEpisodes': favoriteEpisodes.toList()..sort(),
    'playStation': playStation.map((id, game) => MapEntry(id, game.toJson())),
    'steamAppId': steamAppId,
    'steamMinutes': steamMinutes,
    'steamUnlocked': steamUnlocked,
    'steamAchievements': steamAchievements,
    'steamLastPlayed': steamLastPlayed?.toUtc().toIso8601String(),
    'subRatings': subRatings,
    'subReviews': subReviews,
    'subEmotions': subEmotions,
  };

  factory MediaEntry.fromJson(Map<String, dynamic> json) => MediaEntry(
    id: json['id'] as String,
    title: json['title'] as String,
    kind: MediaKind.values.byName(json['kind'] as String),
    synopsis: json['synopsis'] as String,
    status: MediaStatus.values.byName(json['status'] as String),
    total: json['total'] as int,
    progress: json['progress'] as int,
    rating: (json['rating'] as num).toDouble(),
    review: json['review'] as String,
    poster: json['poster'] as String? ?? '',
    externalRating: json['externalRating'] as String? ?? '',
    source: json['source'] as String? ?? '',
    sourceUrl: json['sourceUrl'] as String? ?? '',
    externalIds: (json['externalIds'] as List? ?? [])
        .whereType<String>()
        .toList(),
    releaseYear: json['releaseYear'] as String? ?? '',
    runtimeMinutes: json['runtimeMinutes'] as int?,
    genres: (json['genres'] as List? ?? []).whereType<String>().toList(),
    platforms: (json['platforms'] as List? ?? []).whereType<String>().toList(),
    watchedEpisodes: (json['watchedEpisodes'] as List?)?.cast<int>().toSet(),
    favorite: json['favorite'] as bool? ?? false,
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
    steamLastPlayed: DateTime.tryParse(
      json['steamLastPlayed'] as String? ?? '',
    ),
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
        .map(
          (record) => ActivityRecord.fromJson(record as Map<String, dynamic>),
        )
        .toList(),
  );
}

String encodeLibrary(List<MediaEntry> items) =>
    jsonEncode(items.map((item) => item.toJson()).toList());

List<MediaEntry> decodeLibrary(String raw) => (jsonDecode(raw) as List<dynamic>)
    .map((item) => MediaEntry.fromJson(item as Map<String, dynamic>))
    .toList();

bool sameCatalogWork(MediaEntry a, MediaEntry b) {
  if (a.kind != b.kind) return false;
  if (a.kind == MediaKind.game &&
      ((a.steamAppId != null && b.playStation.isNotEmpty) ||
          (b.steamAppId != null && a.playStation.isNotEmpty))) {
    return false;
  }
  final ids = {a.id, ...a.externalIds};
  return ids.contains(b.id) || b.externalIds.any(ids.contains);
}

List<MediaEntry> uniqueCatalogWorks(Iterable<MediaEntry> entries) {
  final result = <MediaEntry>[];
  for (final entry in entries) {
    if (!result.any((other) => sameCatalogWork(other, entry))) {
      result.add(entry);
    }
  }
  return result;
}

/// Preserve unclassified personal history on the original record only.
List<MediaEntry> separateGameAccounts(List<MediaEntry> entries) {
  final result = <MediaEntry>[];
  final occupied = entries.map((entry) => entry.id).toSet();
  for (final entry in entries) {
    if (entry.kind != MediaKind.game ||
        entry.steamAppId == null ||
        entry.playStation.isEmpty) {
      result.add(MediaEntry.fromJson(entry.toJson()));
      continue;
    }
    final keepPs = entry.id.startsWith('psn:') || entry.source == 'PlayStation';
    final steamId = entry.steamAppId!;
    final psId = entry.playStation.keys.first;
    final steam = entry.toJson()
      ..['playtimeSnapshots'] = entry.playtimeSnapshots
          .where((row) => row.source.startsWith('Steam:'))
          .map((row) => row.toJson())
          .toList()
      ..['playStation'] = <String, dynamic>{}
      ..['source'] = 'Steam'
      ..['sourceUrl'] = 'https://store.steampowered.com/app/$steamId/';
    final ps = entry.toJson()
      ..['playtimeSnapshots'] = entry.playtimeSnapshots
          .where((row) => !row.source.startsWith('Steam:'))
          .map((row) => row.toJson())
          .toList()
      ..['steamAppId'] = null
      ..['steamMinutes'] = null
      ..['steamUnlocked'] = null
      ..['steamAchievements'] = null
      ..['steamLastPlayed'] = null
      ..['source'] = 'PlayStation'
      ..['sourceUrl'] = '';
    final original = keepPs ? ps : steam;
    final separated = keepPs ? steam : ps;
    final base = keepPs ? 'steam:$steamId' : 'psn:$psId';
    var id = base;
    var suffix = 1;
    while (occupied.contains(id)) {
      id = '$base:separated:${suffix++}';
    }
    occupied.add(id);
    separated
      ..['id'] = id
      ..['history'] = []
      ..['rating'] = 0
      ..['review'] = ''
      ..['subRatings'] = <String, dynamic>{}
      ..['subReviews'] = <String, dynamic>{}
      ..['subEmotions'] = <String, dynamic>{}
      ..['gameHundredPercent'] = false
      ..['gamePlatinum'] = false
      ..['favorite'] = false
      ..['status'] =
          (keepPs
              ? (entry.steamMinutes ?? 0) > 0
              : entry.playStation.values.any(
                  (game) => (game.minutes ?? 0) > 0 || (game.progress ?? 0) > 0,
                ))
          ? 'active'
          : 'planned';
    result.add(MediaEntry.fromJson(original));
    result.add(MediaEntry.fromJson(separated));
  }
  return result;
}

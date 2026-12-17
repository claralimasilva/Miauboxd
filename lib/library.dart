import 'dart:convert';

part 'library_records.dart';
part 'library_codec.dart';
part 'library_reminder.dart';
part 'library_playtime.dart';
part 'library_episode_progress.dart';
part 'library_activity.dart';
part 'library_identity.dart';

enum MediaKind { series, film, anime, game }

enum MediaStatus { planned, active, completed, paused, dropped, notGame }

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
    this.privateReview = false,
    Set<int>? privateEpisodeReviews,
    this.poster = '',
    this.externalRating = '',
    this.source = '',
    this.sourceUrl = '',
    this.externalIds = const [],
    this.releaseYear = '',
    this.runtimeMinutes,
    this.reminder,
    this.genres = const [],
    this.platforms = const [],
    List<ActivityRecord>? history,
    List<PlaytimeSnapshot>? playtimeSnapshots,
    Set<int>? watchedEpisodes,
    Set<int>? favoriteEpisodes,
    this.favorite = false,
    this.gameStoryPercent,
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
       privateEpisodeReviews = {...?privateEpisodeReviews},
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
  final WorkReminder? reminder;
  final List<String> genres;
  final List<String> platforms;
  final List<ActivityRecord> history;
  final List<PlaytimeSnapshot> playtimeSnapshots;
  final Set<int> watchedEpisodes;
  final Set<int> favoriteEpisodes;
  bool favorite;
  int? gameStoryPercent;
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
  bool get isSoftware =>
      kind == MediaKind.game && status == MediaStatus.notGame;
  int total;
  int progress;
  double rating;
  String review;
  bool privateReview;
  final Set<int> privateEpisodeReviews;

  int get manualGameMinutes => _MediaPlaytime(this).manualGameMinutes;
  void capturePlaytime(DateTime at) => _MediaPlaytime(this).capturePlaytime(at);

  bool get episodic => _MediaEpisodeProgress(this).episodic;
  int get nextUnwatched => _MediaEpisodeProgress(this).nextUnwatched;
  void setEpisodeFavorite(int number, bool value) =>
      _MediaEpisodeProgress(this).setEpisodeFavorite(number, value);
  void syncEpisodeProgress() =>
      _MediaEpisodeProgress(this).syncEpisodeProgress();
  void setEpisodeWatched(
    int number,
    bool watched, {
    DateTime? at,
    int? minutes,
  }) => _MediaEpisodeProgress(
    this,
  ).setEpisodeWatched(number, watched, at: at, minutes: minutes);
  void markEpisodes(Iterable<int> numbers) =>
      _MediaEpisodeProgress(this).markEpisodes(numbers);
  void unmarkEpisodes(Iterable<int> numbers) =>
      _MediaEpisodeProgress(this).unmarkEpisodes(numbers);
  void startRewatch() => _MediaEpisodeProgress(this).startRewatch();

  void advance() => _MediaActivity(this).advance();
  void recordActivity(DateTime at, {bool gameSession = false}) =>
      _MediaActivity(this).recordActivity(at, gameSession: gameSession);

  Map<String, Object?> toJson() => _encodeMediaEntry(this);

  factory MediaEntry.fromJson(Map<String, dynamic> json) =>
      _decodeMediaEntry(json);
}

String encodeLibrary(List<MediaEntry> items) =>
    jsonEncode(items.map((item) => item.toJson()).toList());

List<MediaEntry> decodeLibrary(String raw) => (jsonDecode(raw) as List<dynamic>)
    .map((item) => MediaEntry.fromJson(item as Map<String, dynamic>))
    .toList();

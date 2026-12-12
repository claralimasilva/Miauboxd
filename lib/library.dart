import 'dart:convert';

enum MediaKind { series, film, anime, game }

enum MediaStatus { planned, active, completed, paused, dropped }

class ActivityRecord {
  const ActivityRecord(this.at, this.episode, this.label);

  final DateTime at;
  final int? episode;
  final String label;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'episode': episode,
    'label': label,
  };

  factory ActivityRecord.fromJson(Map<String, dynamic> json) => ActivityRecord(
    DateTime.parse(json['at'] as String),
    json['episode'] as int?,
    json['label'] as String,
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
    List<ActivityRecord>? history,
    Set<int>? watchedEpisodes,
  }) : history = [...?history],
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
  final List<ActivityRecord> history;
  final Set<int> watchedEpisodes;
  MediaStatus status;
  int total;
  int progress;
  double rating;
  String review;

  bool get episodic => kind == MediaKind.series || kind == MediaKind.anime;

  int get nextUnwatched {
    var number = 1;
    while (watchedEpisodes.contains(number)) {
      number++;
    }
    return number;
  }

  void syncEpisodeProgress() {
    progress = watchedEpisodes.length;
    status = total > 0 && progress >= total
        ? MediaStatus.completed
        : MediaStatus.active;
  }

  void setEpisodeWatched(int number, bool watched, {DateTime? at}) {
    if (!episodic || number < 1 || (total > 0 && number > total)) return;
    if (watched) {
      if (watchedEpisodes.add(number) && at != null) {
        history.add(ActivityRecord(at, number, 'Episódio $number assistido'));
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
    if (gameSession && kind == MediaKind.game && status == MediaStatus.active) {
      history.add(ActivityRecord(at, null, 'Jogou'));
      return;
    }
    if (status == MediaStatus.completed) return;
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

  Map<String, Object> toJson() => {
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
    'history': history.map((record) => record.toJson()).toList(),
    'watchedEpisodes': watchedEpisodes.toList()..sort(),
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
    watchedEpisodes: (json['watchedEpisodes'] as List?)?.cast<int>().toSet(),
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

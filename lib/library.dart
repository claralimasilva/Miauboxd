import 'dart:convert';

enum MediaKind { series, film, anime, game }

enum MediaStatus { planned, active, completed, paused, dropped }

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
  });

  final String id;
  final String title;
  final MediaKind kind;
  final String synopsis;
  final String poster;
  final String externalRating;
  final String source;
  final String sourceUrl;
  MediaStatus status;
  int total;
  int progress;
  double rating;
  String review;

  bool get episodic => kind == MediaKind.series || kind == MediaKind.anime;

  void advance() {
    if (status == MediaStatus.completed) return;
    if (episodic) {
      if (total == 0 || progress < total) progress++;
      status = total > 0 && progress == total
          ? MediaStatus.completed
          : MediaStatus.active;
    } else {
      status = MediaStatus.completed;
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
  );
}

String encodeLibrary(List<MediaEntry> items) =>
    jsonEncode(items.map((item) => item.toJson()).toList());

List<MediaEntry> decodeLibrary(String raw) => (jsonDecode(raw) as List<dynamic>)
    .map((item) => MediaEntry.fromJson(item as Map<String, dynamic>))
    .toList();

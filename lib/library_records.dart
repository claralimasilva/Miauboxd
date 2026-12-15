part of 'library.dart';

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


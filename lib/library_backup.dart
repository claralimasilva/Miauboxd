import 'dart:convert';
import 'library.dart';

class LibraryBackup {
  static String encode(List<MediaEntry> entries) => jsonEncode({
    'format': 'miauboxd-library',
    'version': 1,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'entries': entries.map((entry) => entry.toJson()).toList(),
  });

  static List<MediaEntry> decode(String raw) {
    if (raw.length > 10 * 1024 * 1024) {
      throw const FormatException('Backup muito grande.');
    }
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> ||
        data['format'] != 'miauboxd-library' ||
        data['version'] != 1 ||
        data['entries'] is! List) {
      throw const FormatException('Formato de backup não reconhecido.');
    }
    final entries = <MediaEntry>[];
    final ids = <String>{};
    for (final row in data['entries'] as List) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Registro inválido.');
      }
      final entry = MediaEntry.fromJson(row);
      if (entry.id.isEmpty ||
          entry.title.trim().isEmpty ||
          !ids.add(entry.id) ||
          entry.total < 0 ||
          entry.progress < 0 ||
          (entry.total > 0 && entry.progress > entry.total) ||
          (entry.episodic && entry.watchedEpisodes.length != entry.progress) ||
          entry.watchedEpisodes.any(
            (n) => n < 1 || (entry.total > 0 && n > entry.total),
          ) ||
          entry.subRatings.values.any(
            (rating) =>
                !rating.isFinite ||
                rating < 0 ||
                rating > 5 ||
                rating * 2 != (rating * 2).roundToDouble(),
          ) ||
          entry.history.any(
            (record) =>
                record.minutes != null &&
                (record.minutes! < 1 || record.minutes! > 100000),
          ) ||
          (entry.steamAppId != null &&
              (entry.kind != MediaKind.game || entry.steamAppId! <= 0)) ||
          (entry.steamMinutes != null && entry.steamMinutes! < 0) ||
          (entry.steamAchievements != null && entry.steamAchievements! < 0) ||
          (entry.steamUnlocked != null &&
              (entry.steamUnlocked! < 0 ||
                  entry.steamAchievements == null ||
                  entry.steamUnlocked! > entry.steamAchievements!)) ||
          (entry.playStation.isNotEmpty && entry.kind != MediaKind.game) ||
          entry.playStation.entries.any((pair) {
            final game = pair.value;
            return pair.key != game.id ||
                game.id.isEmpty ||
                game.platform.isEmpty ||
                (game.progress != null &&
                    (game.progress! < 0 || game.progress! > 100)) ||
                [
                  game.minutes,
                  game.bronze,
                  game.silver,
                  game.gold,
                  game.platinum,
                ].any((n) => n != null && n < 0);
          }) ||
          !entry.rating.isFinite ||
          entry.rating < 0 ||
          entry.rating > 5) {
        throw const FormatException('Obra inválida ou duplicada.');
      }
      entries.add(entry);
    }
    return entries;
  }

  static List<MediaEntry> merge(
    List<MediaEntry> current,
    List<MediaEntry> imported,
  ) => {
    for (final entry in imported) entry.id: entry,
    for (final entry in current) entry.id: entry,
  }.values.toList();
}

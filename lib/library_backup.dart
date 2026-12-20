import 'dart:convert';

import 'library.dart';

class LibraryBackup {
  static const credentialKeys = <String>{
    'omdb',
    'rawg',
    'tmdb',
    'steam_api_key',
    'steam_id',
    'psn_access_token',
    'psn_authorization_v1',
    'igdb_client_id',
    'igdb_client_secret',
  };

  static String encode(
    List<MediaEntry> entries, {
    Map<String, String>? credentials,
  }) => jsonEncode({
    'format': 'miauboxd-library',
    'version': 1,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'entries': entries.map((entry) => entry.toJson()).toList(),
    if (credentials != null)
      'credentials': {
        for (final pair in credentials.entries)
          if (credentialKeys.contains(pair.key)) pair.key: pair.value,
      },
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
      final entry = decodeEntry(row);
      if (!ids.add(entry.id)) {
        throw const FormatException('Obra duplicada.');
      }
      entries.add(entry);
    }
    return separateGameAccounts(entries);
  }

  /// Validate untrusted records before constructing potentially large sets.
  static MediaEntry decodeEntry(Map<String, dynamic> row) {
    final progress = row['progress'];
    final total = row['total'];
    final watched = row['watchedEpisodes'];
    if (progress is! int ||
        total is! int ||
        progress < 0 ||
        progress > 100000 ||
        total < 0 ||
        (watched is List && watched.length > 100000)) {
      throw const FormatException('Progresso inválido.');
    }
    late final MediaEntry entry;
    try {
      entry = MediaEntry.fromJson(row);
    } catch (_) {
      throw const FormatException('Registro de obra inválido.');
    }
    if (entry.id.isEmpty ||
        entry.title.trim().isEmpty ||
        entry.total < 0 ||
        entry.progress < 0 ||
        (entry.total > 0 && entry.progress > entry.total) ||
        (entry.episodic && entry.watchedEpisodes.length != entry.progress) ||
        entry.watchedEpisodes.any(
          (n) => n < 1 || (entry.total > 0 && n > entry.total),
        ) ||
        (entry.runtimeMinutes != null && entry.runtimeMinutes! <= 0) ||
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
    return entry;
  }

  static ({int works, int activities, int ratings, int reviews, int reactions})
  summary(List<MediaEntry> entries) => (
    works: entries.length,
    activities: entries.fold<int>(
      0,
      (sum, entry) => sum + entry.history.length,
    ),
    ratings: entries.fold<int>(
      0,
      (sum, entry) =>
          sum +
          (entry.rating > 0 ? 1 : 0) +
          entry.subRatings.values.where((value) => value > 0).length,
    ),
    reviews: entries.fold<int>(
      0,
      (sum, entry) =>
          sum +
          (entry.review.trim().isNotEmpty ? 1 : 0) +
          entry.subReviews.values
              .where((value) => value.trim().isNotEmpty)
              .length,
    ),
    reactions: entries.fold<int>(
      0,
      (sum, entry) =>
          sum +
          entry.subEmotions.values.where((value) => value.isNotEmpty).length,
    ),
  );

  static Map<String, String> decodeCredentials(String raw) {
    final data = jsonDecode(raw) as Map<String, dynamic>;
    final values = data['credentials'];
    if (values == null) return {};
    if (values is! Map<String, dynamic>) {
      throw const FormatException('Credenciais inválidas.');
    }
    final result = <String, String>{};
    for (final pair in values.entries) {
      if (!credentialKeys.contains(pair.key)) continue;
      final value = pair.value;
      if (value is! String || value.length > 16384) {
        throw const FormatException('Credencial inválida.');
      }
      if (value.isNotEmpty) result[pair.key] = value;
    }
    return result;
  }

  static List<MediaEntry> merge(
    List<MediaEntry> current,
    List<MediaEntry> imported,
  ) => separateGameAccounts(
    {
      for (final entry in imported) entry.id: entry,
      for (final entry in current) entry.id: entry,
    }.values.toList(),
  );
}

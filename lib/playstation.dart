import 'dart:convert';

import 'package:http/http.dart' as http;
import 'library.dart';

// Dart adaptation of the read-only endpoints documented by psn-api
// (https://github.com/achievements-app/psn-api, MIT).
// No account password is collected. An existing authorization token is required.
class PlayStationApi {
  PlayStationApi(this.client, this.accessToken);
  final http.Client client;
  final String accessToken;

  Future<Map<String, dynamic>> request(String path, int offset, {Map<String, String> query = const {}}) async {
    final response = await client
        .get(
          Uri.https('m.np.playstation.com', path, {
            'limit': '100',
            'offset': '$offset',
            ...query,
          }),
          headers: {
            'Authorization': 'Bearer $accessToken',
            'Accept': 'application/json',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError(
        response.statusCode == 401 || response.statusCode == 403
            ? 'Autorização expirada ou indisponível.'
            : 'PlayStation indisponível.',
      );
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (data['error'] != null) throw StateError('PlayStation indisponível.');
    return data;
  }

  Future<List<Map<String, dynamic>>> pages(String path, String key, {Map<String, String> query = const {}}) async {
    final rows = <Map<String, dynamic>>[];
    var offset = 0;
    for (var page = 0; page < 100; page++) {
      final data = await request(path, offset, query: query);
      if (data[key] is! List) {
        throw StateError('Resposta inesperada da PlayStation.');
      }
      rows.addAll((data[key] as List).whereType<Map<String, dynamic>>());
      final next = data['nextOffset'];
      if (next is! int || next <= offset) return rows;
      offset = next;
    }
    throw StateError('Limite de páginas atingido.');
  }

  Future<List<MediaEntry>> played() async {
    final rows = await pages('/api/gamelist/v2/users/me/titles', 'titles');
    return [
      for (final row in rows)
        if (row['titleId'] is String &&
            row['name'] is String &&
            (row['category'] == 'ps4_game' ||
                row['category'] == 'ps5_native_game'))
          MediaEntry(
            id: 'psn:played:${row['titleId']}',
            title: row['localizedName'] as String? ?? row['name'] as String,
            kind: MediaKind.game,
            status: (parsePlayDuration(row['playDuration']) ?? 0) > 0
                ? MediaStatus.active
                : MediaStatus.planned,
            source: 'PlayStation',
            poster:
                row['localizedImageUrl'] as String? ??
                row['imageUrl'] as String? ??
                '',
            playStation: {
              'played:${row['titleId']}': PlayStationGame(
                id: 'played:${row['titleId']}',
                platform: row['category'] == 'ps4_game' ? 'PS4' : 'PS5',
                minutes: parsePlayDuration(row['playDuration']),
                lastPlayed: DateTime.tryParse(
                  row['lastPlayedDateTime'] as String? ?? '',
                ),
              ),
            },
          ),
    ];
  }

  Future<List<({String name, String type, bool unlocked})>> trophyDetails(
    PlayStationGame game,
  ) async {
    if (!game.id.startsWith('trophy:')) return [];
    final id = game.id.substring(7);
    if (!RegExp(r'^NPWR[0-9]+_[0-9]+$').hasMatch(id)) {
      throw const FormatException('Lista de troféus inválida.');
    }
    final query = {
      'npServiceName': game.platform.contains('PS5') ? 'trophy2' : 'trophy',
    };
    const path = '/api/trophy/v1';
    final definitions = await pages(
      '$path/npCommunicationIds/$id/trophyGroups/all/trophies',
      'trophies',
      query: query,
    );
    final earned = await pages(
      '$path/users/me/npCommunicationIds/$id/trophyGroups/all/trophies',
      'trophies',
      query: query,
    );
    final states = {
      for (final row in earned) row['trophyId']: row['earned'] == true,
    };
    return [
      for (final row in definitions)
        if (row['trophyId'] is int)
          (
            name: row['trophyHidden'] == true && states[row['trophyId']] != true
                ? 'Troféu oculto'
                : row['trophyName'] as String? ?? 'Troféu',
            type: row['trophyType'] as String? ?? '',
            unlocked: states[row['trophyId']] == true,
          ),
    ];
  }

  Future<List<MediaEntry>> trophies() async {
    final rows = await pages(
      '/api/trophy/v1/users/me/trophyTitles',
      'trophyTitles',
    );
    final result = <MediaEntry>[];
    for (final row in rows) {
      final platform = row['trophyTitlePlatform'];
      final id = row['npCommunicationId'];
      final title = row['trophyTitleName'];
      if (platform is! String || id is! String || title is! String) continue;
      if (!platform
          .split(',')
          .any((p) => p.trim() == 'PS4' || p.trim() == 'PS5')) {
        continue;
      }
      final earned = row['earnedTrophies'] as Map<String, dynamic>?;
      result.add(
        MediaEntry(
          id: 'psn:trophy:$id',
          title: title,
          kind: MediaKind.game,
          source: 'PlayStation',
          poster: row['trophyTitleIconUrl'] as String? ?? '',
          playStation: {
            'trophy:$id': PlayStationGame(
              id: 'trophy:$id',
              platform: platform,
              progress: row['progress'] as int?,
              bronze: earned?['bronze'] as int?,
              silver: earned?['silver'] as int?,
              gold: earned?['gold'] as int?,
              platinum: earned?['platinum'] as int?,
            ),
          },
        ),
      );
    }
    return result;
  }
}

int? parsePlayDuration(Object? value) {
  if (value is! String) return null;
  final match = RegExp(
    r'^P(?:(\d+)D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$',
  ).firstMatch(value);
  if (match == null || [1, 2, 3, 4].every((i) => match[i] == null)) return null;
  int n(int i) => int.tryParse(match[i] ?? '') ?? 0;
  return n(1) * 1440 + n(2) * 60 + n(3) + n(4) ~/ 60;
}

List<MediaEntry> mergePlayStation(
  List<MediaEntry> current,
  List<MediaEntry> incoming, {
  bool addNew = true,
}) {
  final result = current
      .map((entry) => MediaEntry.fromJson(entry.toJson()))
      .toList();
  for (final game in incoming) {
    if (game.playStation.isEmpty) continue;
    final matches = result
        .where(
          (entry) =>
              entry.kind == MediaKind.game &&
              game.playStation.keys.any(entry.playStation.containsKey),
        )
        .toList();
    if (matches.isEmpty) {
      if (addNew) result.add(MediaEntry.fromJson(game.toJson()));
    } else if (matches.length == 1) {
      final entry = matches.single;
      for (final item in game.playStation.entries) {
        entry.playStation[item.key] =
            entry.playStation[item.key]?.merge(item.value) ?? item.value;
      }
    }
  }
  return result;
}
).hasMatch(id)) {
      throw const FormatException('Lista de troféus inválida.');
    }
    final query = {
      'npServiceName': game.platform.contains('PS5') ? 'trophy2' : 'trophy',
    };
    final path = '/api/trophy/v1';
    final definitions = await pages(
      '$path/npCommunicationIds/$id/trophyGroups/all/trophies',
      'trophies',
      query: query,
    );
    final earned = await pages(
      '$path/users/me/npCommunicationIds/$id/trophyGroups/all/trophies',
      'trophies',
      query: query,
    );
    final states = {for (final row in earned) row['trophyId']: row['earned'] == true};
    return [
      for (final row in definitions)
        if (row['trophyId'] is int)
          (
            name: row['trophyHidden'] == true && states[row['trophyId']] != true
                ? 'Troféu oculto'
                : row['trophyName'] as String? ?? 'Troféu',
            type: row['trophyType'] as String? ?? '',
            unlocked: states[row['trophyId']] == true,
          ),
    ];
  }

  Future<List<MediaEntry>> trophies() async {
    final rows = await pages(
      '/api/trophy/v1/users/me/trophyTitles',
      'trophyTitles',
    );
    final result = <MediaEntry>[];
    for (final row in rows) {
      final platform = row['trophyTitlePlatform'];
      final id = row['npCommunicationId'];
      final title = row['trophyTitleName'];
      if (platform is! String || id is! String || title is! String) continue;
      if (!platform
          .split(',')
          .any((p) => p.trim() == 'PS4' || p.trim() == 'PS5')) {
        continue;
      }
      final earned = row['earnedTrophies'] as Map<String, dynamic>?;
      result.add(
        MediaEntry(
          id: 'psn:trophy:$id',
          title: title,
          kind: MediaKind.game,
          source: 'PlayStation',
          poster: row['trophyTitleIconUrl'] as String? ?? '',
          playStation: {
            'trophy:$id': PlayStationGame(
              id: 'trophy:$id',
              platform: platform,
              progress: row['progress'] as int?,
              bronze: earned?['bronze'] as int?,
              silver: earned?['silver'] as int?,
              gold: earned?['gold'] as int?,
              platinum: earned?['platinum'] as int?,
            ),
          },
        ),
      );
    }
    return result;
  }
}

int? parsePlayDuration(Object? value) {
  if (value is! String) return null;
  final match = RegExp(
    r'^P(?:(\d+)D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$',
  ).firstMatch(value);
  if (match == null || [1, 2, 3, 4].every((i) => match[i] == null)) return null;
  int n(int i) => int.tryParse(match[i] ?? '') ?? 0;
  return n(1) * 1440 + n(2) * 60 + n(3) + n(4) ~/ 60;
}

List<MediaEntry> mergePlayStation(
  List<MediaEntry> current,
  List<MediaEntry> incoming, {
  bool addNew = true,
}) {
  final result = current
      .map((entry) => MediaEntry.fromJson(entry.toJson()))
      .toList();
  for (final game in incoming) {
    if (game.playStation.isEmpty) continue;
    final matches = result
        .where(
          (entry) =>
              entry.kind == MediaKind.game &&
              game.playStation.keys.any(entry.playStation.containsKey),
        )
        .toList();
    if (matches.isEmpty) {
      if (addNew) result.add(MediaEntry.fromJson(game.toJson()));
    } else if (matches.length == 1) {
      final entry = matches.single;
      for (final item in game.playStation.entries) {
        entry.playStation[item.key] =
            entry.playStation[item.key]?.merge(item.value) ?? item.value;
      }
    }
  }
  return result;
}

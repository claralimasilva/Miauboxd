import 'app_failure.dart';

import 'dart:convert';

import 'integration_http.dart';

import 'package:http/http.dart' as http;

import 'library.dart';
import 'game_details_cache.dart';

class SteamApi {
  SteamApi(this.client, this.key, this.steamId, {this.cache});
  final GameDetailsCache? cache;
  final http.Client client;
  final String key;
  final String steamId;

  Future<Map<String, dynamic>> request(
    String path,
    Map<String, String> query,
  ) async {
    final response = await IntegrationHttp(client, const Duration(seconds: 15))
        .get(
          Uri.https('api.steampowered.com', path, {
            'key': key,
            'steamid': steamId,
            ...query,
          }),
        );
    if (response.statusCode != 200) {
      throw AppFailure(AppFailure.fromStatus(response.statusCode));
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<List<MediaEntry>> owned() async {
    final json = await request('/IPlayerService/GetOwnedGames/v1/', {
      'include_appinfo': '1',
      'include_played_free_games': '1',
    });
    final response = json['response'] as Map<String, dynamic>?;
    if (response == null || !response.containsKey('game_count')) {
      throw StateError(
        'Biblioteca indisponível. Confira a privacidade do perfil.',
      );
    }
    return _games(response);
  }

  Future<List<MediaEntry>> recentlyPlayed() async {
    final json = await request(
      '/IPlayerService/GetRecentlyPlayedGames/v1/',
      {},
    );
    final response = json['response'] as Map<String, dynamic>?;
    if (response == null ||
        response['total_count'] is! int ||
        (response['total_count'] != 0 && response['games'] is! List)) {
      throw StateError('Jogos recentes indisponíveis.');
    }
    if ((response['games'] as List? ?? []).length <
        (response['total_count'] as int)) {
      return owned();
    }
    return _games(response);
  }

  List<MediaEntry> _games(Map<String, dynamic> response) => [
    for (final row in (response['games'] as List? ?? []))
      if (row is Map<String, dynamic> &&
          row['appid'] is int &&
          row['name'] is String)
        MediaEntry(
          id: 'steam:${row['appid']}',
          title: row['name'] as String,
          kind: MediaKind.game,
          status:
              const [
                'software',
                'application',
                'tool',
                'video',
                'music',
              ].contains(row['type'])
              ? MediaStatus.notGame
              : (row['playtime_forever'] as int? ?? 0) > 0
              ? MediaStatus.active
              : MediaStatus.planned,
          source: 'Steam',
          sourceUrl: 'https://store.steampowered.com/app/${row['appid']}/',
          poster:
              'https://cdn.cloudflare.steamstatic.com/steam/apps/${row['appid']}/library_600x900.jpg',
          steamAppId: row['appid'] as int,
          steamMinutes: row['playtime_forever'] as int?,
          steamLastPlayed:
              row['rtime_last_played'] is int &&
                  (row['rtime_last_played'] as int) > 0
              ? DateTime.fromMillisecondsSinceEpoch(
                  (row['rtime_last_played'] as int) * 1000,
                  isUtc: true,
                )
              : null,
        ),
  ];

  Future<List<({String name, bool unlocked, String description})>?>
  achievementDetails(
    int appId, {
    bool force = false,
    bool includeRarity = false,
  }) async {
    final store = cache;
    if (store == null) {
      return _achievementDetails(appId, includeRarity: includeRarity);
    }
    final rows = await store.load(
      'steam',
      steamId,
      includeRarity ? '$appId:rarity' : '$appId',
      () async {
        final details = await _achievementDetails(
          appId,
          includeRarity: includeRarity,
        );
        return details
            ?.map(
              (row) => <String, dynamic>{
                'name': row.name,
                'unlocked': row.unlocked,
                'description': row.description,
              },
            )
            .toList();
      },
      force: force,
    );
    return rows
        ?.map(
          (row) => (
            name: row['name'] as String,
            unlocked: row['unlocked'] as bool,
            description: row['description'] as String,
          ),
        )
        .toList();
  }

  Future<List<({String name, bool unlocked, String description})>?>
  _achievementDetails(int appId, {bool includeRarity = false}) async {
    final json = await request('/ISteamUserStats/GetPlayerAchievements/v1/', {
      'appid': '$appId',
      'l': 'brazilian',
    });
    final stats = json['playerstats'] as Map<String, dynamic>?;
    if (stats?['success'] != true || stats?['achievements'] is! List) {
      return null;
    }
    final rows = (stats!['achievements'] as List)
        .whereType<Map<String, dynamic>>()
        .toList();
    final definitions = <String, Map<String, dynamic>>{};
    if (rows.any(
      (row) =>
          row['apiname'] is String &&
          (row['description']?.toString().trim() ?? '').isEmpty,
    )) {
      try {
        final schema = await request('/ISteamUserStats/GetSchemaForGame/v2/', {
          'appid': '$appId',
          'l': 'brazilian',
        });
        final game = schema['game'] as Map<String, dynamic>?;
        final stats = game?['availableGameStats'] as Map<String, dynamic>?;
        for (final row
            in (stats?['achievements'] as List? ?? [])
                .whereType<Map<String, dynamic>>()) {
          if (row['name'] is String) definitions[row['name'] as String] = row;
        }
      } catch (_) {
        // Player progress remains available if schema lookup fails.
      }
    }
    final rarity = <String, double>{};
    if (includeRarity) {
      try {
        final global = await request(
          '/ISteamUserStats/GetGlobalAchievementPercentagesForApp/v2/',
          {'gameid': '$appId'},
        );
        final percentages =
            global['achievementpercentages'] as Map<String, dynamic>?;
        rarity.addAll(
          steamAchievementPercentages(percentages?['achievements']),
        );
      } catch (_) {
        // Global statistics are optional; preserve personal achievements.
      }
    }
    return [
      for (final row in rows)
        (
          name:
              (row['name'] ??
                      definitions[row['apiname']]?['displayName'] ??
                      row['apiname'] ??
                      'Conquista')
                  .toString(),
          description: [
            ((row['description']?.toString().trim() ?? '').isNotEmpty
                    ? row['description']
                    : definitions[row['apiname']]?['description'] ?? '')
                .toString(),
            if (rarity.containsKey(row['apiname']))
              'Raridade: ${rarity[row['apiname']]!.toStringAsFixed(1)}% dos jogadores',
          ].where((value) => value.isNotEmpty).join(' · '),
          unlocked: row['achieved'] == 1,
        ),
    ];
  }

  Future<({int unlocked, int total})?> achievements(
    int appId, {
    bool force = false,
  }) async {
    final rows = await achievementDetails(appId, force: force);
    if (rows == null) return null;
    return (
      unlocked: rows.where((row) => row.unlocked).length,
      total: rows.length,
    );
  }
}

List<MediaEntry> mergeSteam(
  List<MediaEntry> current,
  List<MediaEntry> imported, {
  bool addNew = true,
  DateTime? syncedAt,
}) {
  final result = separateGameAccounts(current);
  for (final game in imported) {
    final id = game.steamAppId;
    if (id == null || id <= 0) continue;
    final matches = result
        .where(
          (entry) =>
              entry.kind == MediaKind.game &&
              (entry.steamAppId == id || entry.id == 'steam:$id'),
        )
        .toList();
    if (matches.isEmpty) {
      if (addNew) {
        result.add(
          MediaEntry.fromJson(game.toJson())
            ..capturePlaytime(syncedAt ?? DateTime.now()),
        );
      }
    } else if (matches.length == 1) {
      final original = matches.single;
      final entry = fillMissingWorkMetadata(original, game);
      result[result.indexOf(original)] = entry;
      entry.steamAppId = id;
      entry.steamMinutes = game.steamMinutes ?? entry.steamMinutes;
      entry.steamLastPlayed = game.steamLastPlayed ?? entry.steamLastPlayed;
      entry.steamUnlocked = game.steamUnlocked ?? entry.steamUnlocked;
      entry.steamAchievements =
          game.steamAchievements ?? entry.steamAchievements;
      if (game.steamMinutes != null) {
        entry.capturePlaytime(syncedAt ?? DateTime.now());
      }
    }
  }
  return result;
}

Map<String, double> steamAchievementPercentages(Object? raw) {
  final result = <String, double>{};
  if (raw is! List) return result;
  for (final row in raw.whereType<Map<String, dynamic>>()) {
    final name = row['name'];
    final percent = double.tryParse('${row['percent']}');
    if (name is String &&
        percent != null &&
        percent.isFinite &&
        percent >= 0 &&
        percent <= 100) {
      result[name] = percent;
    }
  }
  return result;
}

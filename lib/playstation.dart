import 'app_failure.dart';
import 'dart:convert';
import 'integration_http.dart';

import 'package:http/http.dart' as http;
import 'library.dart';
import 'game_details_cache.dart';

// Dart adaptation of the read-only endpoints documented by psn-api
// (https://github.com/achievements-app/psn-api, MIT).
// No account password is collected. An existing authorization token is required.
class PlayStationApi {
  PlayStationApi(this.client, this.accessToken, {this.cache});
  final GameDetailsCache? cache;
  final http.Client client;
  final String accessToken;

  Future<Map<String, dynamic>> request(
    String path,
    int offset, {
    Map<String, String> query = const {},
  }) async {
    final response = await IntegrationHttp(client, const Duration(seconds: 15))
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
        );
    if (response.statusCode != 200) {
      throw AppFailure(
        AppFailure.fromStatus(response.statusCode, account: true),
      );
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    if (data['error'] != null) throw StateError('PlayStation indisponível.');
    return data;
  }

  Future<List<Map<String, dynamic>>> pages(
    String path,
    String key, {
    Map<String, String> query = const {},
    DateTime? since,
    String? updatedField,
  }) async {
    var ordered = true;
    DateTime? previous;
    final rows = <Map<String, dynamic>>[];
    var offset = 0;
    for (var page = 0; page < 100; page++) {
      final data = await request(path, offset, query: query);
      if (data[key] is! List) {
        throw StateError('Resposta inesperada da PlayStation.');
      }
      final pageRows = (data[key] as List)
          .whereType<Map<String, dynamic>>()
          .toList();
      rows.addAll(pageRows);
      if (since != null && updatedField != null) {
        for (final row in pageRows) {
          final value = row[updatedField];
          final date = value is String ? DateTime.tryParse(value) : null;
          if (date == null || (previous != null && date.isAfter(previous))) {
            ordered = false;
          }
          if (date != null) previous = date;
        }
        if (ordered &&
            pageRows.isNotEmpty &&
            previous != null &&
            previous.isBefore(since) &&
            pageRows.every((row) {
              final value = row[updatedField];
              final date = value is String ? DateTime.tryParse(value) : null;
              return date != null && date.isBefore(since);
            })) {
          return rows;
        }
      }
      final next = data['nextOffset'];
      if (next == null) return rows;
      if (next is! int || next <= offset) {
        throw StateError('Paginação inválida da PlayStation.');
      }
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
            poster: [
              row['localizedImageUrl'],
              row['imageUrl'],
            ].whereType<String>().firstWhere(
              validCatalogPoster,
              orElse: () => '',
            ),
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

  /// Resolve played title IDs to trophy sets using PSN's exact mapping.
  Future<Map<String, List<PlayStationGame>>> resolveTrophyLinks(
    Iterable<String> titleIds,
  ) async {
    final ids = titleIds
        .where((id) => RegExp(r'^[A-Z]{4}[0-9]+(?:_[0-9]+)?$').hasMatch(id))
        .toSet()
        .toList();
    final links = <String, List<PlayStationGame>>{};
    for (var start = 0; start < ids.length; start += 5) {
      final batch = ids.skip(start).take(5).toList();
      final data = await request(
        '/api/trophy/v1/users/me/titles/trophyTitles',
        0,
        query: {'npTitleIds': batch.join(',')},
      );
      final titles = data['titles'];
      if (titles is! List) {
        throw StateError('Resposta inesperada dos vínculos PSN.');
      }
      for (final row in titles.whereType<Map<String, dynamic>>()) {
        final titleId = row['npTitleId'];
        if (titleId is! String || !batch.contains(titleId)) continue;
        final sets = row['trophyTitles'];
        if (sets is! List) continue;
        for (final trophy in sets.whereType<Map<String, dynamic>>()) {
          final id = trophy['npCommunicationId'];
          final service = trophy['npServiceName'];
          if (id is! String ||
              !RegExp(r'^NPWR[0-9]+_[0-9]+$').hasMatch(id) ||
              (service != 'trophy' && service != 'trophy2')) {
            continue;
          }
          final earned = trophy['earnedTrophies'];
          final counts = earned is Map<String, dynamic>
              ? earned
              : const <String, dynamic>{};
          links
              .putIfAbsent(titleId, () => [])
              .add(
                PlayStationGame(
                  id: 'trophy:$id',
                  platform: service == 'trophy2' ? 'PS5' : 'PS4',
                  progress: trophy['progress'] as int?,
                  bronze: counts['bronze'] as int?,
                  silver: counts['silver'] as int?,
                  gold: counts['gold'] as int?,
                  platinum: counts['platinum'] as int?,
                ),
              );
        }
      }
    }
    return links;
  }

  Future<List<PlayStationGame>> resolveEntryTrophies(MediaEntry entry) async {
    final links = await resolveTrophyLinks(
      entry.playStation.values
          .where((game) => game.id.startsWith('played:'))
          .map((game) => game.id.substring(7)),
    );
    return [for (final rows in links.values) ...rows];
  }

  Future<List<({String name, String type, bool unlocked, String description})>>
  trophyDetails(PlayStationGame game, {bool force = false}) async {
    final store = cache;
    if (store == null) return _trophyDetails(game);
    final rows = await store.load(
      'psn',
      accessToken,
      '${game.platform}:${game.id}',
      () async {
        final details = await _trophyDetails(game);
        return details
            .map(
              (row) => <String, dynamic>{
                'name': row.name,
                'type': row.type,
                'unlocked': row.unlocked,
                'description': row.description,
              },
            )
            .toList();
      },
      force: force,
    );
    if (rows == null) throw StateError('Conta desconectada.');
    return rows
        .map(
          (row) => (
            name: row['name'] as String,
            type: row['type'] as String,
            unlocked: row['unlocked'] as bool,
            description: row['description'] as String,
          ),
        )
        .toList();
  }

  Future<List<({String name, String type, bool unlocked, String description})>>
  _trophyDetails(PlayStationGame game) async {
    if (!game.id.startsWith('trophy:')) return [];
    final id = game.id.substring(7);
    if (!RegExp(r'^NPWR[0-9]+_[0-9]+$').hasMatch(id)) {
      throw const FormatException('Lista de troféus inválida.');
    }
    final query = {
      'npServiceName': game.platform.contains('PS5') ? 'trophy2' : 'trophy',
    };
    const path = '/api/trophy/v1';
    final results = await Future.wait([
      pages(
        '$path/npCommunicationIds/$id/trophyGroups/all/trophies',
        'trophies',
        query: query,
      ),
      pages(
        '$path/users/me/npCommunicationIds/$id/trophyGroups/all/trophies',
        'trophies',
        query: query,
      ),
    ]);
    final definitions = results[0];
    final earned = results[1];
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
            description:
                row['trophyHidden'] == true && states[row['trophyId']] != true
                ? ''
                : [
                    row['trophyDetail'] as String? ?? '',
                    if (row['trophyEarnedRate'] != null)
                      'Raridade: ${row['trophyEarnedRate']}% dos jogadores',
                  ].where((value) => value.isNotEmpty).join(' · '),
            type: row['trophyType'] as String? ?? '',
            unlocked: states[row['trophyId']] == true,
          ),
    ];
  }

  Future<({List<MediaEntry> played, List<MediaEntry> trophies, bool partial})>
  syncLibrary({
    DateTime? since,
    Set<String> trackedPlayedIds = const {},
    bool fullLinks = false,
  }) async {
    var failures = 0;
    final failureKinds = <FailureKind>[];
    Future<List<MediaEntry>> recover(Future<List<MediaEntry>> work) async {
      try {
        return await work;
      } catch (error) {
        failures++;
        failureKinds.add(
          AppFailure.classify(error, fallback: FailureKind.unavailable),
        );
        return [];
      }
    }

    final results = await Future.wait([
      recover(played()),
      recover(trophies(since: since)),
    ]);
    if (failures == 2) {
      throw AppFailure(
        failureKinds.toSet().length == 1
            ? failureKinds.first
            : FailureKind.unavailable,
      );
    }
    final linked = <String>{};
    // Bound the additional work; older entries can resolve on opening details.
    final candidates = fullLinks
        ? results[0]
        : <MediaEntry>[
            ...results[0].where(
              (entry) => entry.playStation.keys.any(trackedPlayedIds.contains),
            ),
            ...results[0]
                .where(
                  (entry) =>
                      !entry.playStation.keys.any(trackedPlayedIds.contains),
                )
                .take(25),
          ];
    try {
      final mappings = await resolveTrophyLinks(
        candidates.expand(
          (entry) => entry.playStation.keys
              .where((id) => id.startsWith('played:'))
              .map((id) => id.substring(7)),
        ),
      );
      final summaries = {
        for (final entry in results[1])
          for (final game in entry.playStation.values) game.id: game,
      };
      for (final entry in candidates) {
        for (final id in entry.playStation.keys.toList()) {
          if (!id.startsWith('played:')) continue;
          for (final game
              in mappings[id.substring(7)] ?? const <PlayStationGame>[]) {
            entry.playStation[game.id] = game.merge(summaries[game.id] ?? game);
            linked.add(game.id);
          }
        }
      }
    } catch (_) {
      // Keep the independent results even when mapping is unavailable.
      failures++;
    }
    return (
      played: results[0],
      trophies: results[1]
          .where((entry) => !entry.playStation.keys.any(linked.contains))
          .toList(),
      partial: failures != 0,
    );
  }

  Future<List<MediaEntry>> trophies({DateTime? since}) async {
    final rows = await pages(
      '/api/trophy/v1/users/me/trophyTitles',
      'trophyTitles',
      since: since,
      updatedField: 'lastUpdatedDateTime',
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
  DateTime? syncedAt,
}) {
  final result = separateGameAccounts(current);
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
      for (final item in game.playStation.entries) {
        entry.playStation[item.key] =
            entry.playStation[item.key]?.merge(item.value) ?? item.value;
      }
      if (game.playStation.values.any((row) => row.minutes != null)) {
        entry.capturePlaytime(syncedAt ?? DateTime.now());
      }
    }
  }
  return result;
}

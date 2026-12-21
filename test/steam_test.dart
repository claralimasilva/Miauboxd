import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/steam.dart';

void main() {
  test('imports owned games and reads achievements', () async {
    final client = MockClient((request) async {
      if (request.url.path.contains('GetOwnedGames')) {
        return http.Response(
          jsonEncode({
            'response': {
              'game_count': 1,
              'games': [
                {
                  'appid': 10,
                  'name': 'Game',
                  'playtime_forever': 125,
                  'rtime_last_played': 1700000000,
                },
              ],
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'playerstats': {
            'success': true,
            'achievements': [
              {'achieved': 1},
              {'achieved': 0},
            ],
          },
        }),
        200,
      );
    });
    final api = SteamApi(client, 'test', '76561198000000000');
    final game = (await api.owned()).single;
    expect(game.steamAppId, 10);
    expect(game.steamMinutes, 125);
    expect(game.steamLastPlayed, isNotNull);
    expect(await api.achievements(10), (unlocked: 1, total: 2));
  });

  test('merges repeated imports by AppID without modifying local records', () {
    final existing = MediaEntry(
      id: 'rawg:1',
      title: 'Game',
      kind: MediaKind.game,
      steamAppId: 10,
      favorite: true,
      rating: 4.5,
      review: 'Review',
      status: MediaStatus.completed,
      history: [ActivityRecord(DateTime(2026), null, 'Jogou', minutes: 30)],
    );
    final imported = MediaEntry(
      id: 'steam:10',
      title: 'Game',
      kind: MediaKind.game,
      steamAppId: 10,
      steamMinutes: 125,
    );
    final result = mergeSteam(mergeSteam([existing], [imported]), [imported]);
    expect(result.length, 1);
    expect(result.single.id, existing.id);
    expect(result.single.rating, 4.5);
    expect(result.single.favorite, true);
    expect(result.single.review, 'Review');
    expect(result.single.status, MediaStatus.completed);
    expect(result.single.history.single.minutes, 30);
    expect(result.single.steamMinutes, 125);
    expect(existing.steamMinutes, isNull);
    expect(decodeLibrary(encodeLibrary(result)).single.steamAppId, 10);
  });

  test('private response is not treated as an empty library', () async {
    final api = SteamApi(
      MockClient((_) async => http.Response('{"response":{}}', 200)),
      'test',
      '76561198000000000',
    );
    await expectLater(api.owned(), throwsStateError);
  });

  test('uses player descriptions and schema fallback', () async {
    final api = SteamApi(
      MockClient((request) async {
        if (request.url.path.contains('GetSchemaForGame')) {
          return http.Response(
            '{"game":{"availableGameStats":{"achievements":[{"name":"SECOND","displayName":"Second","description":"Find a treasure"}]}}}',
            200,
          );
        }
        return http.Response(
          '{"playerstats":{"success":true,"achievements":[{"apiname":"FIRST","name":"First","description":"Win a match","achieved":1},{"apiname":"SECOND","achieved":0}]}}',
          200,
        );
      }),
      'test',
      'user',
    );
    final rows = (await api.achievementDetails(10))!;
    expect(rows.first.description, 'Win a match');
    expect(rows.last.description, 'Find a treasure');
    expect(rows.last.name, 'Second');
    expect(rows.last.unlocked, isFalse);
  });
}

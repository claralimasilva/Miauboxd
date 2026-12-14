import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/steam.dart';
import 'package:miauboxd/playstation.dart';

void main() {
  test('Steam recent games preserve accumulated minutes', () async {
    final client = MockClient((request) async {
      expect(request.url.path, contains('GetRecentlyPlayedGames'));
      return http.Response(
        jsonEncode({
          'response': {
            'total_count': 1,
            'games': [
              {
                'appid': 42,
                'name': 'Game',
                'playtime_2weeks': 10,
                'playtime_forever': 240,
              },
            ],
          },
        }),
        200,
      );
    });
    addTearDown(client.close);
    final games = await SteamApi(client, 'key', 'account').recentlyPlayed();
    expect(games.single.steamMinutes, 240);
  });

  test('PSN stops after an entirely older ordered trophy page', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response(
        jsonEncode({
          'trophyTitles': [
            {
              'npCommunicationId': 'NPWR1_00',
              'trophyTitleName': 'Game',
              'trophyTitlePlatform': 'PS5',
              'lastUpdatedDateTime': '2026-01-01T00:00:00Z',
            },
          ],
          'nextOffset': 100,
        }),
        200,
      );
    });
    addTearDown(client.close);
    final games = await PlayStationApi(
      client,
      'token',
    ).trophies(since: DateTime.utc(2026, 12, 1));
    expect(games, hasLength(1));
    expect(calls, 1);
  });

  test('PSN missing dates disable early stop', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return http.Response(
        jsonEncode({
          'trophyTitles': [
            {
              'npCommunicationId': 'NPWR${calls}_00',
              'trophyTitleName': 'Game',
              'trophyTitlePlatform': 'PS5',
            },
          ],
          if (calls == 1) 'nextOffset': 100,
        }),
        200,
      );
    });
    addTearDown(client.close);
    final games = await PlayStationApi(
      client,
      'token',
    ).trophies(since: DateTime.utc(2026, 12, 1));
    expect(games, hasLength(2));
    expect(calls, 2);
  });
}

import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/playstation.dart';

void main() {
  test('parses PlayStation ISO durations', () {
    expect(parsePlayDuration('PT228H56M33S'), 13736);
    expect(parsePlayDuration('PT0S'), 0);
    expect(parsePlayDuration('invalid'), isNull);
  });
  test('loads games and trophy data independently', () async {
    final api = PlayStationApi(
      MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer test');
        if (request.url.path.contains('gamelist')) {
          return http.Response(
            jsonEncode({
              'titles': [
                {
                  'titleId': 'PPSA123_00',
                  'name': 'Game',
                  'category': 'ps5_native_game',
                  'playDuration': 'PT24H30M',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'trophyTitles': [
              {
                'npCommunicationId': 'NPWR123_00',
                'trophyTitleName': 'Game',
                'trophyTitlePlatform': 'PS5',
                'progress': 100,
                'earnedTrophies': {
                  'bronze': 24,
                  'silver': 17,
                  'gold': 2,
                  'platinum': 1,
                },
              },
            ],
          }),
          200,
        );
      }),
      'test',
    );
    expect((await api.played()).single.playStation.values.single.minutes, 1470);
    expect((await api.trophies()).single.playStation.values.single.platinum, 1);
  });
  test(
    'updates linked title without duplicating or overwriting Steam and local review',
    () {
      final existing = MediaEntry(
        id: 'rawg:1',
        title: 'Game',
        kind: MediaKind.game,
        rating: 4.5,
        review: 'Review',
        steamAppId: 42,
        playStation: {
          'played:abc': const PlayStationGame(
            id: 'played:abc',
            platform: 'PS5',
            minutes: 60,
          ),
        },
      );
      final incoming = MediaEntry(
        id: 'psn:played:abc',
        title: 'Game',
        kind: MediaKind.game,
        playStation: {
          'played:abc': const PlayStationGame(
            id: 'played:abc',
            platform: 'PS5',
            minutes: 90,
          ),
        },
      );
      final result = mergePlayStation([existing], [incoming, incoming]);
      expect(result.length, 1);
      expect(result.single.review, 'Review');
      expect(result.single.steamAppId, 42);
      expect(result.single.playStation.values.single.minutes, 90);
      expect(
        decodeLibrary(
          encodeLibrary(result),
        ).single.playStation.values.single.minutes,
        90,
      );
    },
  );
  test('expired token returns error', () async {
    final api = PlayStationApi(
      MockClient((_) async => http.Response('{}', 401)),
      'test',
    );
    await expectLater(api.played(), throwsStateError);
  });
}

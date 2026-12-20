import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/playstation.dart';
import 'package:miauboxd/app_failure.dart';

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
  test('splits mixed account data without duplicating local review', () {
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
    expect(result.length, 2);
    final steam = result.singleWhere((entry) => entry.steamAppId == 42);
    final ps = result.singleWhere((entry) => entry.playStation.isNotEmpty);
    expect(steam.review, 'Review');
    expect(steam.playStation, isEmpty);
    expect(ps.steamAppId, isNull);
    expect(ps.review, isEmpty);
    expect(ps.playStation.values.single.minutes, 90);
    expect(mergePlayStation(result, [incoming]).length, 2);
    expect(decodeLibrary(encodeLibrary(result)).length, 2);
  });
  test('expired token returns error', () async {
    final api = PlayStationApi(
      MockClient((_) async => http.Response('{}', 401)),
      'test',
    );
    await expectLater(
      api.played(),
      throwsA(
        isA<AppFailure>().having(
          (error) => error.kind,
          'kind',
          FailureKind.authentication,
        ),
      ),
    );
  });
  test(
    'trophy details distinguish earned, locked and hidden trophies',
    () async {
      final api = PlayStationApi(
        MockClient((request) async {
          expect(request.url.queryParameters['npServiceName'], 'trophy2');
          final personal = request.url.path.contains('/users/me/');
          return http.Response(
            jsonEncode({
              'trophies': personal
                  ? [
                      {'trophyId': 0, 'earned': true},
                      {'trophyId': 1, 'earned': false},
                    ]
                  : [
                      {
                        'trophyId': 0,
                        'trophyName': 'All done',
                        'trophyType': 'platinum',
                        'trophyDetail': 'Complete everything',
                      },
                      {
                        'trophyId': 1,
                        'trophyName': 'Secret',
                        'trophyType': 'gold',
                        'trophyHidden': true,
                        'trophyDetail': 'Secret requirement',
                      },
                    ],
            }),
            200,
          );
        }),
        'test',
      );
      final rows = await api.trophyDetails(
        const PlayStationGame(id: 'trophy:NPWR123_00', platform: 'PS5'),
      );
      expect(rows.first.unlocked, isTrue);
      expect(rows.first.type, 'platinum');
      expect(rows.first.description, 'Complete everything');
      expect(rows.last.unlocked, isFalse);
      expect(rows.last.name, 'Troféu oculto');
      expect(rows.last.description, isEmpty);
    },
  );

  test(
    'resolves trophy sets by exact title ID without matching game names',
    () async {
      final api = PlayStationApi(
        MockClient((request) async {
          expect(
            request.url.path,
            '/api/trophy/v1/users/me/titles/trophyTitles',
          );
          expect(request.url.queryParameters['npTitleIds'], 'PPSA123_00');
          return http.Response(
            jsonEncode({
              'titles': [
                {
                  'npTitleId': 'PPSA123_00',
                  'trophyTitles': [
                    {
                      'npCommunicationId': 'NPWR456_00',
                      'npServiceName': 'trophy2',
                      'progress': 50,
                      'earnedTrophies': {'bronze': 4},
                    },
                  ],
                },
                {
                  'npTitleId': 'PPSA999_00',
                  'trophyTitles': [
                    {
                      'npCommunicationId': 'NPWR999_00',
                      'npServiceName': 'trophy2',
                    },
                  ],
                },
              ],
            }),
            200,
          );
        }),
        'test',
      );
      final game = MediaEntry(
        id: 'psn:played:PPSA123_00',
        title: 'Game',
        kind: MediaKind.game,
        playStation: {
          'played:PPSA123_00': const PlayStationGame(
            id: 'played:PPSA123_00',
            platform: 'PS5',
            minutes: 60,
          ),
        },
      );
      final links = await api.resolveEntryTrophies(game);
      expect(links.single.id, 'trophy:NPWR456_00');
      expect(links.single.bronze, 4);
      expect(game.playStation.values.single.minutes, 60);
    },
  );
}

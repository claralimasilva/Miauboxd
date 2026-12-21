import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/igdb.dart';
import 'package:miauboxd/library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final game = MediaEntry(
    id: 'rawg:99',
    title: 'Example Game',
    kind: MediaKind.game,
    releaseYear: '2024',
  );
  final released = DateTime.utc(2024, 6).millisecondsSinceEpoch ~/ 1000;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({
      IgdbClient.clientIdKey: 'test-id',
      IgdbClient.secretKey: 'test-secret',
    });
  });

  test('formats seconds without exposing seconds or invented zero times', () {
    expect(formatGameSeconds(null), 'Não disponível');
    expect(formatGameSeconds(0), 'Não disponível');
    expect(formatGameSeconds(-1), 'Não disponível');
    expect(formatGameSeconds(2700), '45min');
    expect(formatGameSeconds(5400), '1h 30min');
    expect(formatGameSeconds(90000), '25h');
    expect(formatGameSeconds(147600), '41h');
    expect(formatGameSeconds(1), '1min');
  });

  test('rejects ambiguous titles and different release years', () {
    final candidate = {
      'id': 99,
      'name': 'Example Game',
      'first_release_date': released,
    };
    expect(matchIgdbGame(game, [candidate]), 99);
    expect(
      matchIgdbGame(game, [
        candidate,
        {...candidate, 'id': 100},
      ]),
      isNull,
    );
    expect(
      matchIgdbGame(game, [
        {
          ...candidate,
          'first_release_date':
              DateTime.utc(1999).millisecondsSinceEpoch ~/ 1000,
        },
      ]),
      isNull,
    );
    expect(
      matchIgdbGame(game, [
        {...candidate, 'name': 'Example Game 2'},
      ]),
      isNull,
    );
  });

  test('authenticates, fetches estimates and reuses cache', () async {
    final prefs = await SharedPreferences.getInstance();
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (request.url.host == 'id.twitch.tv') {
        expect(request.bodyFields['grant_type'], 'client_credentials');
        return http.Response(
          '{"access_token":"test-token","expires_in":3600}',
          200,
        );
      }
      expect(request.headers['Authorization'], 'Bearer test-token');
      expect(request.headers['Client-ID'], 'test-id');
      if (request.url.path.endsWith('/games')) {
        return http.Response(
          jsonEncode([
            {'id': 99, 'name': 'Example Game', 'first_release_date': released},
          ]),
          200,
        );
      }
      expect(request.url.path, '/v4/game_time_to_beats');
      expect(request.body, contains('game_id = 99'));
      return http.Response(
        '[{"game_id":99,"hastily":90000,"normally":147600,"completely":239400,"count":12}]',
        200,
      );
    });
    addTearDown(client.close);
    final api = IgdbClient(client, prefs);
    final estimate = await api.estimate(game);
    expect(estimate?.main, 90000);
    expect(estimate?.extras, 147600);
    expect(estimate?.complete, 239400);
    expect(estimate?.count, 12);
    expect(calls, 3);
    expect((await api.estimate(game))?.main, 90000);
    expect(calls, 3);
  });

  test('renews rejected token once', () async {
    final prefs = await SharedPreferences.getInstance();
    var auth = 0;
    var requests = 0;
    final client = MockClient((request) async {
      if (request.url.host == 'id.twitch.tv') {
        auth++;
        return http.Response(
          jsonEncode({'access_token': 'token-$auth', 'expires_in': 3600}),
          200,
        );
      }
      requests++;
      return requests == 1 ? http.Response('', 401) : http.Response('[]', 200);
    });
    addTearDown(client.close);
    await IgdbClient(client, prefs).testConnection();
    expect(auth, 2);
    expect(requests, 2);
  });

  test('without credentials does not contact the network', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = MockClient(
      (_) async => throw StateError('Unexpected network call'),
    );
    addTearDown(client.close);
    expect(await IgdbClient(client, prefs).estimate(game), isNull);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/discover_game_identity.dart';
import 'package:miauboxd/library.dart';

const _title = 'The Witcher 3: Wild Hunt';
const _steamUrl = 'https://store.steampowered.com/app/292030/The_Witcher_3/';
const _psUrl =
    'https://store.playstation.com/pt-br/product/UP4497-PPSA12345_00-TESTWITCHER3BASE';
const _otherPsUrl =
    'https://store.playstation.com/en-us/product/UP4497-PPSA12345_00-TESTWITCHER3GOTY';

MediaEntry _catalog({List<String> ids = const []}) => MediaEntry(
  id: 'rawg:3328',
  title: _title,
  kind: MediaKind.game,
  releaseYear: '2015',
  externalIds: ids,
);

MediaEntry _steam({
  String title = _title,
  String year = '',
  List<String> ids = const [],
}) => MediaEntry(
  id: 'steam:292030',
  title: title,
  kind: MediaKind.game,
  releaseYear: year,
  source: 'Steam',
  steamAppId: 292030,
  steamMinutes: 730,
  steamUnlocked: 5,
  externalIds: ids,
  history: [ActivityRecord(DateTime.utc(2025), null, 'Steam', minutes: 30)],
);

MediaEntry _playStation({
  String title = _title,
  bool includePlayed = true,
  List<String> ids = const [],
}) => MediaEntry(
  id: includePlayed ? 'psn:played:PPSA12345_00' : 'psn:trophy:NPWR12345_00',
  title: title,
  kind: MediaKind.game,
  source: 'PlayStation',
  externalIds: ids,
  playStation: {
    if (includePlayed)
      'played:PPSA12345_00': const PlayStationGame(
        id: 'played:PPSA12345_00',
        platform: 'PS5',
        minutes: 360,
      ),
    'trophy:NPWR12345_00': const PlayStationGame(
      id: 'trophy:NPWR12345_00',
      platform: 'PS5',
      gold: 3,
    ),
  },
  history: [ActivityRecord(DateTime.utc(2026), null, 'PS5', minutes: 20)],
);

void main() {
  test('The Witcher 3 opens original Steam and PS5 records independently', () {
    final steam = _steam();
    final ps = _playStation(title: 'The Witcher 3 – Wild Hunt');
    final library = [steam, ps];
    final before = encodeLibrary(library);

    expect(discoverGameStoreLookup(_catalog(), library), 'rawg:3328');
    final matches = discoverGameRecords(
      _catalog(),
      library,
      storeLinks: [_steamUrl, _psUrl],
    );

    expect(matches, [same(steam), same(ps)]);
    expect(matches.first.steamMinutes, 730);
    expect(matches.first.steamUnlocked, 5);
    expect(matches.first.playStation, isEmpty);
    expect(matches.first.history.single.minutes, 30);
    expect(matches.last.playStation['played:PPSA12345_00']?.minutes, 360);
    expect(matches.last.playStation['trophy:NPWR12345_00']?.gold, 3);
    expect(matches.last.steamMinutes, isNull);
    expect(matches.last.history.single.minutes, 20);
    expect(encodeLibrary(library), before);
    expect(sameCatalogWork(steam, ps), isFalse);
  });

  test('a single verified platform returns its original entry', () {
    final steam = _steam();
    final ps = _playStation();
    expect(
      discoverGameRecords(_catalog(), [steam], storeLinks: [_steamUrl]).single,
      same(steam),
    );
    expect(
      discoverGameRecords(_catalog(), [ps], storeLinks: [_psUrl]).single,
      same(ps),
    );
  });

  test('older Steam records can use their namespaced AppID', () {
    final steam = _steam()..steamAppId = null;
    expect(discoverGameStoreLookup(_catalog(), [steam]), 'rawg:3328');
    expect(
      discoverGameRecords(_catalog(), [steam], storeLinks: [_steamUrl]).single,
      same(steam),
    );
  });

  test('existing official catalog aliases work without store calls', () {
    final work = _catalog(ids: ['igdb:1942']);
    final steam = _steam(ids: ['rawg:3328']);
    final ps = _playStation(ids: ['igdb:1942'], includePlayed: false);
    expect(discoverGameStoreLookup(work, [steam, ps]), isNull);
    expect(discoverGameRecords(work, [steam, ps]), [same(steam), same(ps)]);
    expect(discoverGameRecords(work, [steam, ps, work]), [same(work)]);
  });

  test('a title, trophy set, or lookalike domain cannot prove identity', () {
    final steam = _steam();
    final psTrophies = _playStation(includePlayed: false);
    expect(discoverGameRecords(_catalog(), [steam, psTrophies]), isEmpty);
    expect(
      discoverGameRecords(
        _catalog(),
        [psTrophies],
        storeLinks: [
          _psUrl,
          'https://store.playstation.com/pt-br/concept/12345',
        ],
      ),
      isEmpty,
    );
    expect(
      discoverGameRecords(
        _catalog(),
        [steam, _playStation()],
        storeLinks: [
          'https://store.steampowered.com.example/app/292030/',
          'https://store.playstation.com.example/pt-br/product/'
              'UP4497-PPSA12345_00-TESTWITCHER3BASE',
        ],
      ),
      isEmpty,
    );
  });

  test('editions, DLCs, remakes and conflicting catalog IDs stay separate', () {
    final cases = [
      _steam(title: '$_title - Complete Edition'),
      _steam(title: '$_title - Blood and Wine'),
      _steam(title: '$_title Remake'),
      _steam(year: '2026'),
      _steam(ids: ['rawg:9999']),
      _playStation(title: '$_title - Complete Edition'),
      _playStation(ids: ['rawg:9999']),
    ];
    expect(discoverGameStoreLookup(_catalog(), cases), isNull);
    expect(
      discoverGameRecords(_catalog(), cases, storeLinks: [_steamUrl, _psUrl]),
      isEmpty,
    );
  });

  test('overlapping but contradictory provider IDs never auto-select a game', () {
    final savedWithConflicts = [
      _steam(ids: ['rawg:3328', 'rawg:9999']),
      _steam(ids: ['rawg:3328', 'igdb:1942', 'igdb:9999']),
      _steam(ids: ['rawg:3328', 'steam:12345']),
      _playStation(ids: ['igdb:1942', 'igdb:9999']),
    ];
    final work = _catalog(ids: ['igdb:1942']);
    for (final saved in savedWithConflicts) {
      // The existing shared identity function would accept the overlap.
      expect(sameCatalogWork(work, saved), isTrue);
      expect(discoverGameStoreLookup(work, [saved]), isNull);
      expect(
        discoverGameRecords(work, [saved], storeLinks: [_steamUrl, _psUrl]),
        isEmpty,
      );
    }

    final saved = _steam(ids: ['rawg:3328']);
    for (final ambiguousWork in [
      _catalog(ids: ['rawg:9999']),
      _catalog(ids: ['igdb:1942', 'igdb:9999']),
      _catalog(ids: ['steam:292030', 'steam:12345']),
    ]) {
      expect(discoverGameStoreLookup(ambiguousWork, [saved]), isNull);
      expect(
        discoverGameRecords(ambiguousWork, [saved], storeLinks: [_steamUrl]),
        isEmpty,
      );
    }

    // Recheck a previously confirmed record after a refresh changed its IDs.
    final before = discoverGameRecords(work, [saved], storeLinks: [_steamUrl]);
    expect(before, [same(saved)]);
    final changed = _steam(ids: ['rawg:3328', 'rawg:9999']);
    final after = discoverGameRecords(work, [changed], storeLinks: [_steamUrl]);
    expect(after.where((entry) => entry.id == before.single.id), isEmpty);

    // Exact record identity still opens itself without inferring another link.
    final exact = _catalog(ids: ['rawg:9999']);
    expect(discoverGameRecords(work, [exact, saved]), [same(exact)]);
  });

  test('multiple store products are ambiguous even with shared title IDs', () {
    expect(
      discoverGameRecords(
        _catalog(),
        [_steam(), _playStation()],
        storeLinks: [
          _steamUrl,
          'https://store.steampowered.com/app/12345/',
          _psUrl,
          _otherPsUrl,
        ],
      ),
      isEmpty,
    );
  });

  test('catalog refuses incomplete or malformed store evidence', () async {
    const otherStore = 'https://www.gog.com/en/game/synthetic';
    var responses = 0;
    var payload = <String, Object?>{};
    final client = MockClient((request) async {
      responses++;
      return http.Response(jsonEncode(payload), 200);
    });
    addTearDown(client.close);
    final catalog = Catalog(client);

    for (final malformed in <Object?>[
      null,
      7,
      'not a store row',
      {'id': 1},
      {'url': null},
      {'url': 1},
      {'url': ''},
      {'url': '/app/292030'},
      {'url': 'ftp://example.invalid/product'},
      {'url': 'https://name:secret@example.invalid/product'},
    ]) {
      payload = {
        'next': null,
        'results': [
          {'url': _steamUrl},
          malformed,
        ],
      };
      final result = await catalog.rawgGameStores('rawg:3328', 'test');
      expect(result.urls, [_steamUrl]);
      expect(result.complete, isFalse, reason: 'One missing row is ambiguous');
      expect(
        discoverGameRecords(_catalog(), [
          _steam(),
        ], storeLinks: result.complete ? result.urls : const []),
        isEmpty,
      );
    }
    for (final invalid in <Map<String, Object?>>[
      {'next': null, 'results': null},
      {
        'next': null,
        'results': {'url': _steamUrl},
      },
      {
        'results': [
          {'url': _steamUrl},
        ],
      },
      {
        'next': null,
        'count': 2,
        'results': [
          {'url': _steamUrl},
        ],
      },
      {
        'next': null,
        'count': '1',
        'results': [
          {'url': _steamUrl},
        ],
      },
    ]) {
      payload = invalid;
      final result = await catalog.rawgGameStores('rawg:3328', 'test');
      expect(result.complete, isFalse);
    }

    payload = {
      'next': null,
      'count': 2,
      'results': [
        {'url': _steamUrl},
        {'url': otherStore},
      ],
    };
    final complete = await catalog.rawgGameStores('rawg:3328', 'test');
    expect(complete.complete, isTrue);
    expect(complete.urls, [_steamUrl, otherStore]);
    expect(
      discoverGameRecords(_catalog(), [_steam()], storeLinks: complete.urls),
      hasLength(1),
    );
    expect(responses, 16);
  });

  test('catalog reuses one bounded RAWG store request', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      expect(request.url.path, '/api/games/3328/stores');
      expect(request.url.queryParameters['page_size'], '20');
      return http.Response(
        jsonEncode({
          'next': 'https://api.rawg.io/api/games/3328/stores?page=2',
          'results': [
            {'url': _steamUrl},
            {'url': _psUrl},
          ],
        }),
        200,
      );
    });
    addTearDown(client.close);
    final result = await Catalog(client).rawgGameStores('rawg:3328', 'test');
    expect(result.urls, [_steamUrl, _psUrl]);
    expect(result.complete, isFalse);
    expect(calls, 1);
  });
}

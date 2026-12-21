// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'dart:convert';

import 'package:miauboxd/game_prices.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Map<String, Object?> payload(int id) => {
    'appId': '$id',
    'region': 'br',
    'checkedAt': DateTime.now().toUtc().toIso8601String(),
    'offer': <String, Object?>{
      'url': 'https://gg.deals/game/example/',
      'currency': 'BRL',
      'currentRetail': 0,
      'currentKeyshops': 2990,
      'historicalRetail': 1990,
      'historicalKeyshops': 990,
    },
  };

  test('Steam prices can use exact store links without guessing by title', () {
    final game = MediaEntry(id: 'rawg:7', title: 'Game', kind: MediaKind.game);
    const steam = 'https://store.steampowered.com/app/42/Game/';
    expect(steamAppIdFromStoreUrl(steam), 42);
    expect(steamAppIdFromStoreUrl('http://store.steampowered.com/app/42/'), 42);
    expect(
      steamAppIdFromStoreUrl('https://store.steampowered.com/agecheck/app/42/'),
      42,
    );
    expect(
      steamAppIdFromStoreUrl('https://store.steampowered.com:444/app/42/'),
      isNull,
    );
    expect(
      steamPriceAppIdForOffers(
        MediaEntry(id: 'psn:42', title: 'Console', kind: MediaKind.game),
        [steam],
      ),
      isNull,
    );
    expect(
      steamPriceAppIdForOffers(
        MediaEntry(
          id: 'rawg:8',
          title: 'Game',
          kind: MediaKind.game,
          sourceUrl: steam,
        ),
        [],
      ),
      42,
    );
    expect(steamPriceAppIdForOffers(game, [steam]), 42);
    expect(
      steamPriceAppIdForOffers(game, [
        steam,
        'https://store.steampowered.com/app/43/Other/',
      ]),
      isNull,
    );
    expect(steamAppIdFromStoreUrl('https://fake.example/app/42/'), isNull);
    expect(
      steamAppIdFromStoreUrl('https://store.steampowered.com/search/?term=42'),
      isNull,
    );
  });

  test('exact ID, BRL, zero and missing price remain distinct', () {
    final quote = GamePriceQuote.fromJson(payload(42), 42);
    expect(quote.retail, 0);
    expect(quote.keyshops, 2990);
    final missing = payload(42);
    (missing['offer'] as Map)['currentKeyshops'] = null;
    expect(GamePriceQuote.fromJson(missing, 42).keyshops, isNull);
    expect(formatGamePrice(0), 'Gratuito');
    expect(formatGamePrice(1990), r'R$ 19,90');
    expect(
      () => GamePriceQuote.fromJson(payload(43), 42),
      throwsFormatException,
    );
    final wrong = payload(42);
    (wrong['offer'] as Map)['currency'] = 'USD';
    expect(() => GamePriceQuote.fromJson(wrong, 42), throwsFormatException);
    (wrong['offer'] as Map)['currency'] = 'BRL';
    (wrong['offer'] as Map)['url'] = 'https://example.org/';
    expect(() => GamePriceQuote.fromJson(wrong, 42), throwsFormatException);
  });

  test('concurrent and repeated reads share one request', () async {
    var count = 0;
    final service = GamePriceService(
      request: (request) async {
        count++;
        expect(request['params'], {'ids': '42', 'region': 'br'});
        return http.Response(jsonEncode(payload(42)), 200);
      },
    );
    await Future.wait([service.read(42), service.read(42)]);
    await service.read(42);
    expect(count, 1);
  });

  Map<String, Object?> steamPayload(int id, {int cut = 50}) => {
    'source': 'itad',
    'appId': '$id',
    'region': 'br',
    'checkedAt': DateTime.now().toUtc().toIso8601String(),
    'offer': <String, Object?>{
      'url': 'https://isthereanydeal.com/game/example/info/',
      'currency': 'BRL',
      'currentRetail': 1990,
      'regularRetail': cut == 0 ? 1990 : 3980,
      'discount': cut,
      'expiry': null,
      'dealUrl': 'https://itad.link/example/?ref=miauboxd',
    },
  };

  testWidgets(
    'Steam discount is primary and other prices load only on expansion',
    (tester) async {
      var count = 0;
      var steamCount = 0;
      final service = GamePriceService(
        request: (_) async {
          count++;
          return http.Response(jsonEncode(payload(42)), 200);
        },
      );
      final steam = GamePriceService(
        steam: true,
        request: (request) async {
          steamCount++;
          expect(request['provider'], 'itad');
          return http.Response(jsonEncode(steamPayload(42)), 200);
        },
      );
      Widget panel() => MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GamePricesPanel(
              appId: 42,
              service: service,
              steamService: steam,
            ),
          ),
        ),
      );
      await tester.pumpWidget(panel());
      await tester.pumpAndSettle();
      expect(steamCount, 1);
      expect(count, 0);
      expect(find.text(r'R$ 19,90'), findsOneWidget);
      final old = tester.widget<Text>(find.text(r'R$ 39,80'));
      expect(old.style?.decoration, TextDecoration.lineThrough);
      expect(find.text('(-50%)'), findsOneWidget);
      expect(find.text('Lojas oficiais: Gratuito'), findsNothing);
      await tester.tap(find.text('Ver mais'));
      await tester.pumpAndSettle();
      expect(find.text('Lojas oficiais: Gratuito'), findsOneWidget);
      expect(find.text('Fonte: GG.deals'), findsOneWidget);
      expect(find.text(r'Revendedores de chaves: R$ 29,90'), findsOneWidget);
      expect(count, 1);
      await tester.tap(find.text('Ver menos'));
      await tester.pumpAndSettle();
      expect(find.text('Lojas oficiais: Gratuito'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(panel());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver mais'));
      await tester.pumpAndSettle();
      expect(steamCount, 1);
      expect(count, 1);
    },
  );

  test(
    'provider deal links preserve attribution and reject arbitrary hosts',
    () {
      final data = steamPayload(42);
      final quote = GamePriceQuote.fromJson(data, 42, steam: true);
      expect(
        quote.dealLink.toString(),
        'https://itad.link/example/?ref=miauboxd',
      );
      (data['offer'] as Map)['dealUrl'] = 'https://example.com/';
      expect(
        () => GamePriceQuote.fromJson(data, 42, steam: true),
        throwsFormatException,
      );
    },
  );

  test('normal price has no discount and expired discounts are not active', () {
    final ordinary = GamePriceQuote.fromJson(
      steamPayload(42, cut: 0),
      42,
      steam: true,
    );
    expect(ordinary.discounted, isFalse);
    final expired = steamPayload(42);
    (expired['offer'] as Map)['expiry'] = '2000-01-01T00:00:00Z';
    expect(
      GamePriceQuote.fromJson(expired, 42, steam: true).discounted,
      isFalse,
    );
    expect(
      () => GamePriceQuote.fromJson(payload(42), 42, steam: true),
      throwsFormatException,
    );
  });

  test('24-hour disk cache survives service recreation', () async {
    SharedPreferences.setMockInitialValues({});
    var count = 0;
    final quote = payload(42);
    quote['checkedAt'] = DateTime.now()
        .subtract(const Duration(hours: 23))
        .toUtc()
        .toIso8601String();
    Future<http.Response> request(Map<String, Object> _) async {
      count++;
      return http.Response(jsonEncode(quote), 200);
    }

    await GamePriceService(request: request, persist: true).read(42);
    final cached = await GamePriceService(
      request: request,
      persist: true,
    ).read(42);
    expect(cached.retail, 0);
    expect(count, 1);
  });

  test(
    'exact Steam alias is accepted, conflicting IDs and consoles are not',
    () {
      MediaEntry game({
        List<String> aliases = const [],
        int? steam,
        String source = '',
        MediaStatus status = MediaStatus.planned,
      }) => MediaEntry(
        id: 'manual',
        title: 'Game',
        kind: MediaKind.game,
        externalIds: aliases,
        steamAppId: steam,
        source: source,
        status: status,
      );
      expect(steamPriceAppId(game(aliases: ['steam:42'])), 42);
      expect(steamPriceAppId(game(steam: 42, aliases: ['steam:43'])), isNull);
      expect(steamPriceAppId(game(steam: 42, source: 'PlayStation')), isNull);
      expect(
        steamPriceAppId(game(steam: 42, status: MediaStatus.notGame)),
        isNull,
      );
    },
  );

  test('Steam cache uses confirmed expiry with seven day upper bound', () {
    final now = DateTime.utc(2026, 12, 17);
    final confirmed = GamePriceQuote(
      checkedAt: now,
      retail: 1990,
      regularRetail: 3980,
      discount: 50,
      expiry: now.add(const Duration(days: 3)),
    );
    expect(
      confirmed.freshAt(now.add(const Duration(days: 2)), steam: true),
      isTrue,
    );
    expect(
      confirmed.freshAt(now.add(const Duration(days: 3)), steam: true),
      isFalse,
    );
    final long = GamePriceQuote(
      checkedAt: now,
      retail: 1990,
      regularRetail: 3980,
      discount: 50,
      expiry: now.add(const Duration(days: 10)),
    );
    expect(long.freshAt(now.add(const Duration(days: 6)), steam: true), isTrue);
    expect(
      long.freshAt(now.add(const Duration(days: 7)), steam: true),
      isFalse,
    );
    final unknown = GamePriceQuote(checkedAt: now, retail: 1990, discount: 50);
    expect(
      unknown.freshAt(now.add(const Duration(days: 1)), steam: true),
      isFalse,
    );
  });
}

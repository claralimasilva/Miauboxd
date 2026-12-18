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
    'offer': {
      'url': 'https://gg.deals/game/example/',
      'currency': 'BRL',
      'currentRetail': 0,
      'currentKeyshops': 2990,
      'historicalRetail': 1990,
      'historicalKeyshops': 990,
    },
  };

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

  testWidgets('prices load automatically on opening details', (tester) async {
    var count = 0;
    final service = GamePriceService(
      request: (_) async {
        count++;
        return http.Response(jsonEncode(payload(42)), 200);
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GamePricesPanel(appId: 42, service: service)),
      ),
    );
    await tester.pumpAndSettle();
    expect(count, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: GamePricesPanel(appId: 42, service: service)),
      ),
    );
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text('Lojas oficiais: Gratuito'), findsOneWidget);
    expect(find.text('Comparar preços • GG.deals'), findsOneWidget);
    expect(find.text('Revendedores de chaves: R\$ 29,90'), findsNothing);
    await tester.tap(find.text('Ver mais'));
    await tester.pumpAndSettle();
    expect(find.text('Revendedores de chaves: R\$ 29,90'), findsOneWidget);
    expect(find.text('Menor histórico (chaves): R\$ 9,90'), findsOneWidget);
    await tester.tap(find.text('Ver menos'));
    await tester.pumpAndSettle();
    expect(find.text('Revendedores de chaves: R\$ 29,90'), findsNothing);
    expect(count, 1);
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
}

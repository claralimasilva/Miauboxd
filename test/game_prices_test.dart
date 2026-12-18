// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:miauboxd/game_prices.dart';

void main() {
  Map<String, Object?> payload(int id) => {
    'appId': '$id',
    'region': 'br',
    'checkedAt': DateTime.now().toUtc().toIso8601String(),
    'offer': {
      'url': 'https://gg.deals/game/example/',
      'currency': 'BRL',
      'currentRetail': 0,
      'currentKeyshops': null,
      'historicalRetail': 1990,
      'historicalKeyshops': null,
    },
  };

  test('exact ID, BRL, zero and missing price remain distinct', () {
    final quote = GamePriceQuote.fromJson(payload(42), 42);
    expect(quote.retail, 0);
    expect(quote.keyshops, isNull);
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

  testWidgets('prices load only after explicit tap', (tester) async {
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
    expect(count, 0);
    await tester.tap(find.text('Consultar preços'));
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text('Lojas oficiais: Gratuito'), findsOneWidget);
    expect(find.text('Comparar preços • GG.deals'), findsOneWidget);
  });
}

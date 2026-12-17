// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_availability.dart';

void main() {
  test(
    'watch providers select Brazil and distinguish subscription and rental',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/3/movie/42/watch/providers');
        return http.Response(
          '{"results":{"BR":{"link":"https://www.themoviedb.org/movie/42/watch","flatrate":[{"provider_name":"Netflix"}],"rent":[{"provider_name":"Apple TV"}]},"US":{"flatrate":[{"provider_name":"Other"}]}}}',
          200,
        );
      });
      final offers = await WorkAvailability(client).load(
        MediaEntry(id: 'tmdb:movie:42', title: 'Film', kind: MediaKind.film),
        tmdb: 'key',
      );
      expect(offers.map((offer) => offer.name), ['Netflix', 'Apple TV']);
      expect(offers.map((offer) => offer.group), ['Assinatura', 'Aluguel']);
      expect(
        offers.map((offer) => offer.url),
        everyElement('https://www.themoviedb.org/movie/42/watch'),
      );
    },
  );

  test('anime uses exact MAL identifier and legal streaming links', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'graphql.anilist.co');
      expect(request.body, contains('idMal'));
      return http.Response(
        '{"data":{"Media":{"streamingEpisodes":[{"site":"Crunchyroll","url":"https://www.crunchyroll.com/watch/1"},{"site":"Crunchyroll","url":"https://www.crunchyroll.com/watch/2"}]}}}',
        200,
      );
    });
    final offers = await WorkAvailability(
      client,
    ).load(MediaEntry(id: 'mal:42', title: 'Anime', kind: MediaKind.anime));
    expect(offers.single.name, 'Crunchyroll');
  });

  test('Steam links use the exact app ID without network requests', () async {
    final client = MockClient(
      (_) async => throw StateError('Unexpected request'),
    );
    final offers = await WorkAvailability(client).load(
      MediaEntry(
        id: 'steam:42',
        title: 'Game',
        kind: MediaKind.game,
        steamAppId: 42,
      ),
    );
    expect(offers.single.url, 'https://store.steampowered.com/app/42/');
  });
  testWidgets(
    'logo tiles show offer types and expand without losing providers',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: CompactAvailabilityOffers(
                offers: [
                  AvailabilityOffer('Netflix', 'Assinatura', ''),
                  AvailabilityOffer('Amazon Prime Video', 'Assinatura', ''),
                  AvailabilityOffer('Globoplay', 'Assinatura', ''),
                  AvailabilityOffer('Claro tv+', 'Assinatura', ''),
                  AvailabilityOffer('Disney+', 'Assinatura', ''),
                  AvailabilityOffer('YouTube', 'Grátis', ''),
                  AvailabilityOffer('Amazon Video', 'Compra', ''),
                  AvailabilityOffer('Apple TV', 'Aluguel', ''),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('Por assinatura'), findsOneWidget);
      expect(find.text('Assinatura'), findsNothing);
      expect(find.byTooltip('Disney+ · Assinatura'), findsOneWidget);
      expect(find.byTooltip('Claro tv+ · Assinatura'), findsOneWidget);
      expect(find.text('Grátis'), findsOneWidget);
      expect(find.text('Aluguel'), findsNothing);
      expect(find.text('Prime Video'), findsNothing);
      expect(find.byTooltip('Amazon Prime Video · Assinatura'), findsOneWidget);
      expect(find.text('Compra'), findsNothing);
      await tester.tap(find.text('Compra e aluguel (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Aluguel'), findsOneWidget);
      expect(find.text('Compra'), findsOneWidget);
      expect(find.text('Amazon Video'), findsNothing);
      expect(find.byTooltip('Amazon Video · Compra'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Ver menos'));
      await tester.pumpAndSettle();
      expect(find.text('Compra'), findsNothing);
    },
  );
  testWidgets('all subscriptions are visible with preferred services first', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CompactAvailabilityOffers(
            subscriptions: {'Netflix'},
            offers: [
              AvailabilityOffer('Prime Video', 'Assinatura', ''),
              AvailabilityOffer('Netflix', 'Assinatura', ''),
              AvailabilityOffer('Netflix', 'Compra', ''),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Meus streamings'), findsNothing);
    expect(find.text('Por assinatura'), findsOneWidget);
    expect(find.text('Assinatura'), findsNothing);
    expect(find.byTooltip('Netflix · Assinatura'), findsOneWidget);
    expect(find.byTooltip('Prime Video · Assinatura'), findsOneWidget);
    expect(
      tester.getCenter(find.byTooltip('Netflix · Assinatura')).dx,
      lessThan(tester.getCenter(find.byTooltip('Prime Video · Assinatura')).dx),
    );
    expect(find.text('Compra'), findsNothing);
    await tester.tap(find.text('Compra (1)'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Prime Video · Assinatura'), findsOneWidget);
    expect(find.text('Compra'), findsOneWidget);
  });
  test(
    'direct link is preferred, with regional watch page as fallback',
    () async {
      const direct = 'https://www.crunchyroll.com/series/ABC';
      const fallback = 'https://www.themoviedb.org/tv/42/watch';
      const offer = AvailabilityOffer(
        'Crunchyroll',
        'Assinatura',
        direct,
        fallbackUrl: fallback,
      );
      final attempts = <String>[];
      expect(
        await openAvailabilityOffer(
          offer,
          open: (uri) async {
            attempts.add(uri.toString());
            return true;
          },
        ),
        isTrue,
      );
      expect(attempts, [direct]);
      attempts.clear();
      expect(
        await openAvailabilityOffer(
          offer,
          open: (uri) async {
            attempts.add(uri.toString());
            return uri.toString() == fallback;
          },
        ),
        isTrue,
      );
      expect(attempts, [direct, fallback]);
    },
  );

  test('anime enriches only matching confirmed regional providers', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'graphql.anilist.co') {
        return http.Response(
          '{"data":{"Media":{"externalLinks":[{"site":"Crunchyroll","type":"STREAMING","url":"https://www.crunchyroll.com/series/ABC"},{"site":"Other","type":"STREAMING","url":"https://example.org/show"}],"streamingEpisodes":[]}}}',
          200,
        );
      }
      expect(request.url.path, '/3/tv/42/watch/providers');
      return http.Response(
        '{"results":{"BR":{"link":"https://www.themoviedb.org/tv/42/watch","flatrate":[{"provider_name":"Crunchyroll"},{"provider_name":"Netflix"}]}}}',
        200,
      );
    });
    final offers = await WorkAvailability(client).load(
      MediaEntry(
        id: 'mal:42',
        title: 'Anime',
        kind: MediaKind.anime,
        externalIds: ['tmdb:tv:42'],
      ),
      tmdb: 'key',
    );
    expect(offers.map((o) => o.name), ['Crunchyroll', 'Netflix']);
    expect(offers.first.url, 'https://www.crunchyroll.com/series/ABC');
    expect(offers.first.fallbackUrl, 'https://www.themoviedb.org/tv/42/watch');
    expect(offers.last.url, 'https://www.themoviedb.org/tv/42/watch');
  });
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/api_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/work_availability.dart';
import 'package:miauboxd/game_prices.dart';

void main() {
  test('wishlist filter uses only fresh regional subscription cache', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var requests = 0;
    final inner = MockClient((request) async {
      requests++;
      return http.Response(
        '{"results":{"BR":{"flatrate":[{"provider_name":"Netflix"}],"rent":[{"provider_name":"Apple TV+"}]},"US":{"flatrate":[{"provider_name":"Other"}]}}}',
        200,
      );
    });
    final client = ApiCacheClient(inner, prefs);
    final film = MediaEntry(
      id: 'tmdb:movie:731',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.planned,
    );
    final unknown = MediaEntry(
      id: 'tmdb:movie:732',
      title: 'Unknown',
      kind: MediaKind.film,
      status: MediaStatus.planned,
    );
    await WorkAvailability(client).load(film, tmdb: 'personal');
    expect(requests, 1);
    final hits = await cachedWishlistSubscriptions(
      [film, unknown],
      prefs,
      {'Netflix'},
      country: 'BR',
    );
    expect(hits.keys, [film.id]);
    expect(hits[film.id]!.isAfter(DateTime.now()), isTrue);
    expect(
      await cachedWishlistSubscriptions(
        [film],
        prefs,
        {'Netflix'},
        country: 'US',
      ),
      isEmpty,
    );
    expect(
      await cachedWishlistSubscriptions(
        [film],
        prefs,
        {'Apple TV+'},
        country: 'BR',
      ),
      isEmpty,
    );
    expect(requests, 1);
    final strict = ApiCacheClient(
      inner,
      prefs,
      cacheOnly: true,
      closeInner: false,
      clock: () => DateTime.now().add(const Duration(days: 2)),
    );
    await expectLater(
      strict.get(
        Uri.https('api.themoviedb.org', '/3/movie/731/watch/providers', {
          'api_key': 'other',
        }),
      ),
      throwsA(isA<http.ClientException>()),
    );
    await expectLater(
      strict.get(
        Uri.https('example.org', '/private'),
        headers: {'Authorization': 'Bearer test'},
      ),
      throwsA(isA<http.ClientException>()),
    );
    expect(requests, 1);
    strict.close();
    client.close();
  });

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

  test(
    'Discover RAWG store links prefer exact app IDs over generic links',
    () async {
      final entry = MediaEntry(
        id: 'rawg:7',
        title: 'Game',
        kind: MediaKind.game,
        source: 'RAWG',
      );
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.path, '/api/games/7/stores');
        expect(request.url.queryParameters['page_size'], '20');
        return http.Response(
          '{"results":[{"url":"https://store.steampowered.com/search/?term=Game"},{"url":"http://store.steampowered.com/app/42/Game/"},{"url":"https://store.steampowered.com/agecheck/app/42/"}]}',
          200,
        );
      });
      final offers = await WorkAvailability(client).load(entry, rawg: 'key');
      expect(calls, 1);
      expect(offers.single.url, 'https://store.steampowered.com/app/42/');
      expect(steamPriceAppIdForOffers(entry, offers.map((o) => o.url)), 42);
    },
  );

  test(
    'different editions returned by RAWG are not silently conflated',
    () async {
      final entry = MediaEntry(
        id: 'rawg:7',
        title: 'Game',
        kind: MediaKind.game,
        source: 'RAWG',
      );
      final client = MockClient(
        (_) async => http.Response(
          '{"results":[{"url":"https://store.steampowered.com/app/42/"},{"url":"https://store.steampowered.com/app/43/"}]}',
          200,
        ),
      );
      final offers = await WorkAvailability(client).load(entry, rawg: 'key');
      expect(offers.length, 2);
      expect(steamPriceAppIdForOffers(entry, offers.map((o) => o.url)), isNull);
    },
  );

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

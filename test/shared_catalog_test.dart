import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/shared_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'fallback replaces personal key only for supported public catalog hosts',
    () {
      final uri = Uri.https('www.omdbapi.com', '/', {
        'apikey': 'personal',
        'i': 'tt1234567',
      });
      final fallback = personalCatalogFallback(uri, enabled: true)!;
      expect(sharedCatalogRequest(fallback), {
        'provider': 'omdb',
        'path': '/',
        'params': {'i': 'tt1234567'},
      });
      expect(personalCatalogFallback(fallback, enabled: true), isNull);
      expect(personalCatalogFallback(uri, enabled: false), isNull);
      expect(
        personalCatalogFallback(
          Uri.https('other.example', '/', {'key': 'personal'}),
          enabled: true,
        ),
        isNull,
      );
    },
  );

  test(
    'guest quota is smaller, independent and resets on next UTC day',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.utc(2040, 1, 1);
      expect(sharedDailyLimit(signedIn: false), 35);
      expect(sharedDailyLimit(signedIn: true), 150);
      final results = await Future.wait(
        List.generate(
          40,
          (_) => reserveSharedLocal(prefs, signedIn: false, now: now),
        ),
      );
      expect(results.where((value) => value).length, 35);
      expect(await reserveSharedLocal(prefs, signedIn: true, now: now), isTrue);
      expect(
        await reserveSharedLocal(
          prefs,
          signedIn: false,
          now: now.add(const Duration(days: 1)),
        ),
        isTrue,
      );
    },
  );

  test('pilot is optional and personal API keys retain priority', () {
    expect(catalogAccessKey('', enabled: false), '');
    expect(catalogAccessKey('personal', enabled: true), 'personal');
    expect(
      sharedCatalogRequest(
        Uri.https('api.themoviedb.org', '/3/movie/42', {'api_key': 'personal'}),
      ),
      isNull,
    );
  });

  test('only public metadata parameters reach the proxy', () {
    final marker = catalogAccessKey('', enabled: true);
    final req = sharedCatalogRequest(
      Uri.https('api.themoviedb.org', '/3/movie/42', {
        'api_key': marker,
        'language': 'pt-BR',
      }),
    );
    expect(req, {
      'provider': 'tmdb',
      'path': '/3/movie/42',
      'params': {'language': 'pt-BR'},
    });
    expect(
      sharedCatalogRequest(
        Uri.https('example.org', '/3/movie/42', {'api_key': marker}),
      ),
      isNull,
    );
    expect(
      sharedCatalogRequest(
        Uri.parse(
          'https://api.themoviedb.org/3/movie/42?api_key=$marker&api_key=personal',
        ),
      ),
      isNull,
    );
  });
}

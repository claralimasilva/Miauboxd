import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('OMDb film search preserves stable ID', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['type'], 'movie');
      return http.Response(
        '{"Response":"True","Search":[{"imdbID":"tt123","Title":"Film","Poster":"N/A"}]}',
        200,
      );
    });
    final result = await Catalog(
      client,
    ).search(MediaKind.film, 'Film', omdb: 'test');
    expect(result.single.id, 'imdb:tt123');
    expect(result.single.poster, '');
  });

  test('rate limit is handled', () async {
    final client = MockClient((_) async => http.Response('', 429));
    await expectLater(
      Catalog(client).search(MediaKind.anime, 'Anime'),
      throwsA(isA<CatalogException>()),
    );
  });

  test('missing keys fail without requests', () async {
    final client = MockClient(
      (_) async => throw StateError('Unexpected network'),
    );
    await expectLater(
      Catalog(client).search(MediaKind.game, 'Game'),
      throwsA(isA<CatalogException>()),
    );
  });

  test('missing score remains absent', () {
    expect(score(null, 'Metacritic', 100), '');
    expect(score(90, 'Metacritic', 100), 'Metacritic 90/100');
  });
}

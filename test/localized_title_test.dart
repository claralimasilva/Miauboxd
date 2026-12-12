import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('Portuguese search prefers TMDB and keeps original fallback', () async {
    final catalog = Catalog(
      MockClient((request) async {
        expect(request.url.host, 'api.themoviedb.org');
        expect(request.url.queryParameters['language'], 'pt-BR');
        expect(request.url.queryParameters['query'], 'Matrix');
        return http.Response(
          jsonEncode({
            'results': [
              {'id': 1, 'title': 'A Matrix', 'original_title': 'The Matrix'},
              {'id': 2, 'title': '', 'original_title': 'Original'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final results = await catalog.search(
      MediaKind.film,
      'Matrix',
      tmdb: 'test',
    );
    expect(results.map((entry) => entry.title), ['A Matrix', 'Original']);
  });

  test('unavailable translation falls back to original title', () {
    expect(preferredTitle(null, 'Original'), 'Original');
    expect(preferredTitle('  ', 'Original'), 'Original');
    expect(preferredTitle('Português', 'Original'), 'Português');
  });
}

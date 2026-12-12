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

  test('Portuguese alias resolves an international film by IMDb ID', () async {
    final catalog = Catalog(
      MockClient((request) async {
        final uri = request.url;
        Object data;
        if (uri.path == '/3/search/movie') {
          data = {'results': []};
        } else if (uri.queryParameters['action'] == 'wbsearchentities') {
          expect(uri.queryParameters['search'], 'Anatomia de uma Queda');
          data = {
            'search': [
              {
                'id': 'Q123',
                'match': {'text': 'Anatomia de uma Queda'},
              },
            ],
          };
        } else if (uri.queryParameters['action'] == 'wbgetentities') {
          data = {
            'entities': {
              'Q123': {
                'claims': {
                  'P345': [
                    {
                      'mainsnak': {
                        'datavalue': {'value': 'tt17009710'},
                      },
                    },
                  ],
                },
              },
            },
          };
        } else {
          expect(uri.path, '/3/find/tt17009710');
          expect(uri.queryParameters['external_source'], 'imdb_id');
          data = {
            'movie_results': [
              {'id': 915935, 'title': 'Anatomy of a Fall'},
            ],
          };
        }
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final results = await catalog.search(
      MediaKind.film,
      'Anatomia de uma Queda',
      tmdb: 'test',
    );
    expect(results.single.title, 'Anatomy of a Fall');
    expect(results.single.id, 'tmdb:movie:915935');
  });
}

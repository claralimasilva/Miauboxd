import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/shared_catalog.dart';

void main() {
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

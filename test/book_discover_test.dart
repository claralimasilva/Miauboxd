import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('discovers Portuguese books without a search and caches the page', () async {
    final uris = <Uri>[];
    final client = MockClient((request) async {
      uris.add(request.url);
      return http.Response(
        jsonEncode({
          'docs': [
            {'key': 'OL123W', 'title': 'Livro em destaque', 'author_name': ['Autora']},
            {'key': '/works/OL123W', 'title': 'Livro repetido'},
            {'key': '/invalid', 'title': 'Registro inválido'},
          ],
        }),
        200,
      );
    });
    final catalog = Catalog(client, books: BookCatalog(client));
    final results = await Future.wait([
      catalog.popular(MediaKind.book, page: 2),
      catalog.popular(MediaKind.book, page: 2),
    ]);
    expect(uris, hasLength(1));
    expect(uris.single.host, 'openlibrary.org');
    expect(uris.single.queryParameters['q'], 'language:por');
    expect(uris.single.queryParameters['sort'], 'readinglog');
    expect(uris.single.queryParameters['page'], '2');
    expect(results[0].single.kind, MediaKind.book);
    expect(results[0].single.sourceUrl, 'https://openlibrary.org/works/OL123W');
    expect(results[0].single.bookIsbn, isEmpty);
    expect(results[1].single.id, results[0].single.id);
    await catalog.popular(MediaKind.book, page: 2);
    expect(uris, hasLength(1));
  });

  test('trending is distinct from recent, and dates are not invented', () async {
    final uris = <Uri>[];
    final client = MockClient((request) async {
      uris.add(request.url);
      return http.Response('{"docs":[{"key":"/works/OL31W","title":"Livro"}]}', 200);
    });
    final books = BookCatalog(client);
    final entries = await Future.wait([
      books.discover(BookDiscovery.trending),
      books.discover(BookDiscovery.recent),
    ]);
    expect(uris.map((uri) => uri.queryParameters['sort']), ['trending', 'new']);
    expect(uris.last.queryParameters['q'], contains('first_publish_year:'));
    expect(entries.last.single.publicationDate, isEmpty);
  });

  test('provider failure offers retry instead of pretending the list is empty', () async {
    final client = MockClient((_) async => http.Response('', 503));
    final catalog = Catalog(client, books: BookCatalog(client));
    await expectLater(catalog.trending(MediaKind.book), throwsA(isA<CatalogException>()));
  });

  test('resolves the verified Brazilian edition by its title without Google', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'brasilapi.com.br');
      expect(request.url.path, '/api/isbn/v1/9786555657630');
      return http.Response.bytes(
        utf8.encode(jsonEncode({
          'isbn': '9786555657630',
          'title': 'Sete anos entre nós',
          'publisher': 'Editora Arqueiro',
          'authors': ['Ashley Poston'],
        })),
        200,
      );
    });
    final books = BookCatalog(client);
    final byTitle = (await books.search('Sete Anos entre Nós')).single;
    expect(byTitle.title, 'Sete anos entre nós');
    expect(byTitle.isbn, '9786555657630');
    expect((await books.search('sete anos entre nos')).single.id, byTitle.id);
  });
}

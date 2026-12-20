import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/library.dart';

void main() {
  test(
    'discovers Portuguese books without a search and caches the page',
    () async {
      final uris = <Uri>[];
      final client = MockClient((request) async {
        uris.add(request.url);
        return http.Response(
          jsonEncode({
            'docs': [
              {
                'key': 'OL123W',
                'title': 'Original title',
                'author_name': ['Autora'],
                'editions': {
                  'docs': [
                    {
                      'title': 'Livro em destaque',
                      'language': ['por'],
                    },
                  ],
                },
              },
              {'key': '/works/OL123W', 'title': 'Livro repetido'},
              {'key': '/invalid', 'title': 'Registro inválido'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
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
      expect(results[0].single.title, 'Livro em destaque');
      expect(
        results[0].single.sourceUrl,
        'https://openlibrary.org/works/OL123W',
      );
      expect(results[0].single.bookIsbn, isEmpty);
      expect(results[1].single.id, results[0].single.id);
      await catalog.popular(MediaKind.book, page: 2);
      expect(uris, hasLength(1));
    },
  );

  test(
    'trending is distinct from recent, and dates are not invented',
    () async {
      final uris = <Uri>[];
      final client = MockClient((request) async {
        uris.add(request.url);
        return http.Response(
          '{"docs":[{"key":"/works/OL31W","title":"Livro"}]}',
          200,
        );
      });
      final books = BookCatalog(client);
      final entries = await Future.wait([
        books.discover(BookDiscovery.trending),
        books.discover(BookDiscovery.recent),
      ]);
      expect(uris.map((uri) => uri.queryParameters['sort']), [
        'trending',
        'new',
      ]);
      expect(uris.last.queryParameters['q'], contains('first_publish_year:'));
      expect(entries.last.single.publicationDate, isEmpty);
    },
  );

  test(
    'provider failure offers retry instead of pretending the list is empty',
    () async {
      final client = MockClient((_) async => http.Response('', 503));
      final catalog = Catalog(client, books: BookCatalog(client));
      await expectLater(
        catalog.trending(MediaKind.book),
        throwsA(isA<CatalogException>()),
      );
    },
  );

  test('finds other translated titles as well as the reported one', () async {
    final titles = ['Sete anos entre nós', 'O amor não morreu'];
    final client = MockClient((request) async {
      if (request.url.host == 'www.googleapis.com') {
        return http.Response('', 429);
      }
      if (request.url.host == 'openlibrary.org') {
        return http.Response(
          '{"docs":[{"key":"/works/OL31W","title":"Outro livro"}]}',
          200,
        );
      }
      expect(request.url.host, 'itunes.apple.com');
      expect(request.url.queryParameters['country'], 'br');
      expect(request.url.queryParameters['entity'], 'ebook');
      final title = request.url.queryParameters['term']!;
      expect(titles, contains(title));
      final id = 6741155087 + titles.indexOf(title);
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'results': [
              {
                'kind': 'ebook',
                'trackId': id,
                'trackName': title,
                'artistName': 'Ashley Poston',
                'trackViewUrl': 'https://books.apple.com/br/book/id$id?uo=4',
              },
            ],
          }),
        ),
        200,
      );
    });
    final books = BookCatalog(client);
    for (final title in titles) {
      final match = (await books.search(title)).first;
      expect(match.title, title);
      expect(match.author, 'Ashley Poston');
      expect(match.isbn, isEmpty);
      expect(Uri.parse(match.sourceUrl).host, 'books.apple.com');
      expect(match.coverUrl, isEmpty);
    }
  });
}

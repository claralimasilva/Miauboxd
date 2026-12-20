import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';

void main() {
  http.Response json(Object value, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(value)), status);

  test(
    'ranks Portuguese without merging separate editions and caches',
    () async {
      var requests = 0;
      final catalog = BookCatalog(
        MockClient((r) async {
          requests++;
          expect(r.url.host, 'www.googleapis.com');
          expect(r.url.queryParameters['q'], 'Jane Austen');
          expect(r.headers.containsKey('Authorization'), isFalse);
          return json({
            'items': [
              _item('en', 'en', '9780141439518'),
              _item('pt', 'pt', '9788545702870'),
              _item('dupe', 'pt', '9788545702870'),
            ],
          });
        }),
      );
      final results = await Future.wait([
        catalog.search('Jane   Austen'),
        catalog.search('Jane Austen'),
      ]);
      expect(results.first.map((b) => b.id), [
        'isbn:9788545702870',
        'isbn:9780141439518',
      ]);
      expect(results.last, same(results.first));
      await catalog.search('jane austen');
      expect(requests, 1);
    },
  );

  test(
    'looks up Brazilian ISBN directly and requires an exact match',
    () async {
      final catalog = BookCatalog(
        MockClient((r) async {
          expect(r.url.host, 'brasilapi.com.br');
          expect(r.url.path, '/api/isbn/v1/9788545702870');
          return json({
            'title': 'Akira',
            'isbn': '9788545702870',
            'page_count': 368,
          });
        }),
      );
      final result = (await catalog.search('ISBN: 978-85-457-0287-0')).single;
      expect(result.title, 'Akira');
      expect(result.pageCount, 368);
    },
  );

  test(
    'falls back to Open Library, keeping work and edition distinct',
    () async {
      final calls = <String>[];
      final catalog = BookCatalog(
        MockClient((r) async {
          calls.add(r.url.host);
          if (r.url.host == 'www.googleapis.com') return json({}, 429);
          return json({
            'docs': [
              {
                'key': '/works/OL1W',
                'title': 'O livro',
                'author_name': ['Autora'],
                'page_count': 200,
                'isbn': ['9788545702870'],
              },
            ],
          });
        }),
      );
      final result = (await catalog.search('O livro')).single;
      expect(result.id, 'openlibrary:/works/OL1W');
      expect(result.isbn, isEmpty);
      expect(result.pageCount, isNull);
      expect(calls, ['www.googleapis.com', 'openlibrary.org']);
    },
  );
}

Map<String, Object> _item(String id, String lang, String isbn) => {
  'id': id,
  'volumeInfo': {
    'title': 'Obra',
    'authors': ['Jane Austen'],
    'language': lang,
    'industryIdentifiers': [
      {'type': 'ISBN_13', 'identifier': isbn},
    ],
  },
};

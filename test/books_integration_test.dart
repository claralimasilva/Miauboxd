import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/diary_insights.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/share_card.dart';
import 'package:miauboxd/social_search_results.dart';

void main() {
  test(
    'books use their own search category without shifting people or artists',
    () {
      expect(workSearchCategory(MediaKind.book), booksSearchCategory);
      expect(searchCategoryWork(usersSearchCategory), isNull);
      expect(searchCategoryWork(artistsSearchCategory), isNull);
      expect(searchCategoryWork(booksSearchCategory), MediaKind.book);
    },
  );

  test(
    'search adds edition metadata and reading activity reaches the diary',
    () async {
      var requests = 0;
      final api = MockClient((request) async {
        requests++;
        if (request.url.host == 'openlibrary.org') {
          expect(request.url.queryParameters['sort'], 'readinglog');
          return http.Response(
            '{"docs":[{"key":"/works/OL42W","title":"Livro em destaque"}]}',
            200,
          );
        }
        expect(request.url.host, 'www.googleapis.com');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'items': [
                {
                  'id': 'test',
                  'volumeInfo': {
                    'title': 'Um livro',
                    'authors': ['Uma autora'],
                    'publisher': 'Uma editora',
                    'language': 'pt',
                    'pageCount': 240,
                    'description': 'Sinopse conhecida',
                    'imageLinks': {
                      'thumbnail': 'https://example.invalid/capa.jpg',
                    },
                    'industryIdentifiers': [
                      {'type': 'ISBN_13', 'identifier': '9788545702870'},
                    ],
                  },
                },
              ],
            }),
          ),
          200,
        );
      });
      final catalog = Catalog(api, books: BookCatalog(api));
      final popular = await catalog.popular(MediaKind.book);
      expect(popular.single.title, 'Livro em destaque');
      expect(popular.single.id, 'openlibrary:/works/OL42W');
      final results = await catalog.search(MediaKind.book, 'Um livro');
      final book = results.single;
      expect(book.id, 'isbn:9788545702870');
      expect(book.bookAuthor, 'Uma autora');
      expect(book.total, 240);
      expect(await catalog.details(book), same(book));
      expect(requests, 2);

      final day = DateTime(2026, 12, 20);
      book.setBookProgress(60, at: day);
      expect(book.bookProgressPercent, 25);
      expect(DiaryInsights([book]).count(diaryDay(day)), 1);
      expect(shareCategory(book.kind), 'Livro');
      expect(shareActivityLabel(book, null), 'Lendo');
      expect(
        decodeLibrary(encodeLibrary([book])).single.bookIsbn,
        '9788545702870',
      );
    },
  );
}

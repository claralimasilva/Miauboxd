import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/external_reviews.dart';
import 'package:miauboxd/library.dart';

http.Response response(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test(
    'missing book metadata is filled by exact work ID for similarities only',
    () async {
      final calls = <Uri>[];
      final client = MockClient((request) async {
        calls.add(request.url);
        if (request.url.path == '/works/OL2468W.json') {
          return response({
            'key': '/works/OL2468W',
            'title': 'Source book',
            'subjects': ['Detective fiction'],
          });
        }
        expect(request.url.path, '/search.json');
        expect(request.url.queryParameters['q'], 'subject:"Detective fiction"');
        return response({
          'docs': [
            {
              'key': '/works/OL2468W',
              'title': 'Other language of the same book',
              'subject': ['Detective fiction'],
            },
            {
              'key': '/works/OL2469W',
              'title': 'Another detective story',
              'subject': ['Detective fiction'],
            },
            {
              'key': '/works/OL2470W',
              'title': 'Unrelated',
              'subject': ['History'],
            },
          ],
        });
      });
      addTearDown(client.close);
      final current = MediaEntry(
        id: 'openlibrary:/works/OL2468W',
        title: 'Source book',
        kind: MediaKind.book,
      );
      MediaEntry? comparison;
      final catalog = Catalog(client);
      final results = await catalog.similarWorks(
        current,
        onComparisonSource: (source) => comparison = source,
      );
      expect(results.single.id, 'openlibrary:/works/OL2469W');
      expect(sharedSimilarGenres(comparison!, results.single), [
        'Detective fiction',
      ]);
      expect(current.genres, isEmpty);
      expect(calls, hasLength(2));
      await catalog.similarWorks(current);
      expect(calls, hasLength(2));
    },
  );

  test(
    'exact Open Library work and Google volume keep audience scores separate',
    () async {
      final calls = <Uri>[];
      final client = MockClient((request) async {
        calls.add(request.url);
        if (request.url.host == 'openlibrary.org') {
          expect(request.url.path, '/works/OL97531W/ratings.json');
          return response({
            'summary': {'average': 4.2, 'count': 12},
          });
        }
        expect(request.url.path, '/books/v1/volumes/fixtureGoogle');
        return response({
          'id': 'fixtureGoogle',
          'volumeInfo': {'averageRating': 3.8, 'ratingsCount': 5},
        });
      });
      addTearDown(client.close);
      final work = MediaEntry(
        id: 'openlibrary:/works/OL97531W',
        title: 'Sample',
        kind: MediaKind.book,
        externalIds: ['google:fixtureGoogle'],
      );
      final service = ExternalReviews(client);
      final data = await service.read(work);
      expect(data.ratings.map((r) => r.value), [4.2, 3.8]);
      expect(data.ratings.map((r) => r.count), [12, 5]);
      expect(data.ratings.every((r) => !r.critics && r.maximum == 5), isTrue);
      expect(data.links.every((r) => !r.critics && !r.individual), isTrue);
      expect(calls, hasLength(2));
      expect(await service.read(work), same(data));
      expect(calls, hasLength(2));
    },
  );

  test('ambiguous exact ISBN cannot seed book similarity metadata', () async {
    final calls = <Uri>[];
    final client = MockClient((request) async {
      calls.add(request.url);
      expect(request.url.host, 'www.googleapis.com');
      expect(request.url.queryParameters['q'], 'isbn:9780140328721');
      Map<String, Object> volume(String id, String author) => {
        'id': id,
        'volumeInfo': {
          'title': 'Book',
          'authors': [author],
          'categories': ['Detective fiction'],
          'industryIdentifiers': [
            {'type': 'ISBN_13', 'identifier': '9780140328721'},
          ],
        },
      };
      return response({
        'totalItems': 2,
        'items': [volume('first', 'A. Author'), volume('second', 'B. Author')],
      });
    });
    addTearDown(client.close);
    final book = MediaEntry(
      id: 'isbn:9780140328721',
      title: 'Book',
      kind: MediaKind.book,
    );
    MediaEntry? comparison;
    final result = await Catalog(
      client,
    ).similarWorks(book, onComparisonSource: (source) => comparison = source);
    expect(result, isEmpty);
    expect(comparison?.bookAuthor, isEmpty);
    expect(comparison?.genres, isEmpty);
    expect(calls, hasLength(1));
  });

  test(
    'ambiguous ISBN, conflicting IDs, manga and fanfic never invent ratings',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.queryParameters['q'], 'isbn:9780140328721');
        Map<String, Object> volume(String id) => {
          'id': id,
          'volumeInfo': {
            'industryIdentifiers': [
              {'type': 'ISBN_13', 'identifier': '9780140328721'},
            ],
            'averageRating': 4.5,
            'ratingsCount': 100,
          },
        };
        return response({
          'totalItems': 2,
          'items': [volume('first'), volume('second')],
        });
      });
      addTearDown(client.close);
      final service = ExternalReviews(client);
      final data = await service.read(
        MediaEntry(
          id: 'isbn:9780140328721',
          title: 'Ambiguous',
          kind: MediaKind.book,
        ),
      );
      expect(data.ratings, isEmpty);
      expect(data.hasContent, isFalse);
      for (final work in [
        MediaEntry(id: 'local:private', title: 'Private', kind: MediaKind.book),
        MediaEntry(
          id: 'openlibrary:/works/OL237W',
          title: 'Conflict',
          kind: MediaKind.book,
          externalIds: ['openlibrary:/works/OL238W'],
        ),
        MediaEntry(id: 'mal:manga:93', title: 'Comic', kind: MediaKind.book),
        MediaEntry(
          id: 'google:fanficTest',
          title: 'Fanfic',
          kind: MediaKind.book,
          bookFanfic: true,
        ),
      ]) {
        expect((await service.read(work)).ratings, isEmpty);
        expect(await Catalog(client).similarWorks(work), isEmpty);
      }
      expect(calls, 1);
    },
  );
}

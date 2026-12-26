import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_catalog.dart';

void main() {
  http.Response json(Object value, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(value)), status);

  test(
    'near titles require matching authors and explicit cover review',
    () async {
      final catalog = BookCatalog(
        MockClient((r) async {
          if (r.url.host != 'www.googleapis.com') return json({'docs': []});
          return json({
            'items': [
              for (final (id, title, author) in [
                ('near', 'O segredo do jardim', 'Silva, Ana'),
                ('wrong-author', 'O segredo do jardim', 'Outra Silva'),
                ('wrong-title', 'O segredo da porta', 'Ana Silva'),
              ])
                {
                  'id': id,
                  'volumeInfo': {
                    'title': title,
                    'authors': [author],
                    'language': 'pt',
                    'imageLinks': {
                      'thumbnail':
                          'https://books.google.com/books/content?id=$id',
                    },
                  },
                },
            ],
          });
        }),
      );
      List<BookEdition> candidates = [];
      final cover = await catalog.recoverCoverWithStatus(
        title: 'O segredo de jardim',
        author: 'Ana Silva',
        isbn: '',
        language: 'pt',
        onCandidates: (rows) => candidates = rows,
      );
      expect(cover, isEmpty);
      expect(candidates.map((row) => row.id), ['google:near']);
    },
  );

  test(
    'cover repair accepts the equivalent ISBN-10 and rejects other editions',
    () async {
      final catalog = BookCatalog(
        MockClient((r) async {
          expect(r.url.queryParameters['q'], 'isbn:9780140328721');
          return json({
            'items': [
              for (final isbn in ['9780142410370', '0140328726'])
                {
                  'id': isbn,
                  'volumeInfo': {
                    'title': 'Livro de exemplo',
                    'industryIdentifiers': [
                      {
                        'identifier': isbn,
                        'type': isbn.length == 10 ? 'ISBN_10' : 'ISBN_13',
                      },
                    ],
                    'imageLinks': {
                      'thumbnail':
                          'https://books.google.com/books/content?id=$isbn',
                    },
                  },
                },
            ],
          });
        }),
      );
      expect(
        await catalog.recoverCover(
          title: 'Livro',
          author: '',
          isbn: '0-14-032872-6',
        ),
        'https://books.google.com/books/content?id=0140328726',
      );
    },
  );

  test(
    'cover repair keeps an exact ISBN when falling back to Open Library',
    () async {
      final catalog = BookCatalog(
        MockClient((r) async {
          if (r.url.host == 'www.googleapis.com') {
            return json({
              'items': [
                {
                  'id': 'matching',
                  'volumeInfo': {
                    'title': 'Livro de exemplo',
                    'industryIdentifiers': [
                      {'identifier': '9780140328721', 'type': 'ISBN_13'},
                    ],
                  },
                },
              ],
            });
          }
          expect(r.url.queryParameters['bibkeys'], 'ISBN:9780140328721');
          return json({
            'ISBN:9780140328721': {
              'title': 'Livro de exemplo',
              'cover': {
                'medium': 'https://covers.openlibrary.org/b/id/771-M.jpg',
              },
            },
          });
        }),
      );
      expect(
        await catalog.recoverCover(
          title: 'Livro',
          author: '',
          isbn: '9780140328721',
        ),
        'https://covers.openlibrary.org/b/id/771-M.jpg',
      );
    },
  );

  test('cover repair refuses an arbitrary URL from a catalog result', () async {
    final catalog = BookCatalog(
      MockClient((r) async {
        if (r.url.host != 'www.googleapis.com') return json({});
        return json({
          'items': [
            {
              'id': 'matching',
              'volumeInfo': {
                'title': 'Livro de exemplo',
                'authors': ['Ana Silva'],
                'imageLinks': {'thumbnail': 'https://127.0.0.1/private'},
              },
            },
          ],
        });
      }),
    );
    expect(
      await catalog.recoverCover(
        title: 'Livro de exemplo',
        author: 'Ana Silva',
        isbn: '',
      ),
      isEmpty,
    );
  });

  test(
    'cover repair does not guess when exact title and author give two covers',
    () async {
      final catalog = BookCatalog(
        MockClient((r) async {
          expect(r.url.toString(), isNot(contains('9780140328722')));
          if (r.url.host == 'www.googleapis.com') return json({}, 429);
          return json({
            'docs': [
              {
                'key': '/works/OL11W',
                'title': 'A Maré',
                'author_name': ['Ana Silva'],
                'cover_i': 10,
              },
              {
                'key': '/works/OL12W',
                'title': 'A Maré',
                'author_name': ['Ana Silva'],
                'cover_i': 20,
              },
              {
                'key': '/works/OL13W',
                'title': 'A Maré',
                'author_name': ['João Silva'],
                'cover_i': 30,
              },
            ],
          });
        }),
      );
      expect(
        await catalog.recoverCover(
          title: 'A Mare',
          author: 'Ana Silva',
          isbn: '9780140328722',
        ),
        isEmpty,
      );
      expect(
        await catalog.recoverCover(
          title: 'A Mare',
          author: 'Joao Silva',
          isbn: '',
        ),
        contains('/30-M.jpg'),
      );
    },
  );

  test(
    'cover lookup failure kind separates timeout, 429, 5xx and no match',
    () async {
      final reports = <Set<BookCoverFailureKind>>[];
      Future<Object?> kindFor(MockClient client) async {
        try {
          await BookCatalog(
            client,
            timeout: const Duration(milliseconds: 20),
          ).recoverCoverWithStatus(
            title: 'A Maré',
            author: 'Ana',
            isbn: '',
            onFailureKinds: reports.add,
          );
          return null;
        } on BookCoverLookupUnavailable catch (e) {
          return e.kind;
        }
      }

      expect(
        await kindFor(MockClient((_) async => json({}, 429))),
        BookCoverFailureKind.rateLimited,
      );
      expect(
        await kindFor(MockClient((_) async => json({}, 503))),
        BookCoverFailureKind.serverError,
      );
      expect(
        await kindFor(MockClient((_) => Completer<http.Response>().future)),
        BookCoverFailureKind.timeout,
      );
      expect(reports, [
        {BookCoverFailureKind.rateLimited},
        {BookCoverFailureKind.serverError},
        {BookCoverFailureKind.timeout},
      ]);
      expect(await kindFor(MockClient((_) async => json({}, 404))), isNull);
      expect(await kindFor(MockClient((_) async => json({}))), isNull);
      expect(reports, hasLength(3));
      expect(
        classifyCoverHttpFailure(
          503,
          headers: const {'x-miau-circuit-paused': '1'},
        ),
        BookCoverFailureKind.other,
      );
      expect(classifyCoverHttpFailure(400), BookCoverFailureKind.other);
      expect(
        classifyCoverHttpFailure(429),
        BookCoverFailureKind.rateLimited,
      );
      expect(
        classifyCoverHttpFailure(
          429,
          headers: const {'x-miau-local-quota': '1'},
        ),
        BookCoverFailureKind.localQuota,
      );
      expect(
        classifyCoverStaleReason('local_quota'),
        BookCoverFailureKind.localQuota,
      );
      expect(
        classifyCoverStaleReason('quota_limited'),
        BookCoverFailureKind.quotaLimited,
      );
    },
  );

  test(
    'cover lookup distinguishes provider outage from an empty result',
    () async {
      final failed = BookCatalog(MockClient((_) async => json({}, 503)));
      final empty = BookCatalog(MockClient((_) async => json({})));
      Future<String> lookup(BookCatalog catalog) =>
          catalog.recoverCoverWithStatus(
            title: 'A Maré',
            author: 'Ana Silva',
            isbn: '',
          );
      await expectLater(
        lookup(failed),
        throwsA(isA<BookCoverLookupUnavailable>()),
      );
      expect(await lookup(empty), isEmpty);
    },
  );

  test(
    'a timeout and an available empty catalog are partial success',
    () async {
      var partial = 0;
      Set<BookCoverFailureKind>? reasons;
      Set<BookCoverProviderFailure>? providerFailures;
      final catalog = BookCatalog(
        MockClient((request) async {
          if (request.url.host == 'www.googleapis.com') {
            return Future<http.Response>.delayed(
              const Duration(milliseconds: 40),
              () => json({}),
            );
          }
          return json({'docs': []});
        }),
        timeout: const Duration(milliseconds: 10),
      );
      expect(
        await catalog.recoverCoverWithStatus(
          title: 'A Maré',
          author: 'Ana Silva',
          isbn: '',
          language: 'pt',
          onPartialAvailability: () => partial++,
          onFailureKinds: (value) => reasons = value,
          onProviderFailures: (value) => providerFailures = value,
        ),
        isEmpty,
      );
      expect(partial, 1);
      expect(reasons, {BookCoverFailureKind.timeout});
      expect(providerFailures, {
        const BookCoverProviderFailure(
          provider: 'Google Books',
          kind: BookCoverFailureKind.timeout,
        ),
      });
    },
  );

  test('mixed partial reports all sources and reasons once', () async {
    Set<BookCoverFailureKind>? reasons;
    Set<BookCoverProviderFailure>? providerFailures;
    var partial = 0, reports = 0;
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') return json({}, 429);
        if (request.url.host == 'openlibrary.org') return json({}, 503);
        return json({'resultCount': 0, 'results': []});
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'A Maré',
        author: 'Ana Silva',
        isbn: '',
        language: 'pt',
        onPartialAvailability: () => partial++,
        onFailureKinds: (value) {
          reasons = value;
          reports++;
        },
        onProviderFailures: (value) => providerFailures = value,
      ),
      isEmpty,
    );
    expect(partial, 1);
    expect(reports, 1);
    expect(reasons, {
      BookCoverFailureKind.rateLimited,
      BookCoverFailureKind.serverError,
    });
    expect(providerFailures, {
      const BookCoverProviderFailure(
        provider: 'Google Books',
        kind: BookCoverFailureKind.rateLimited,
      ),
      const BookCoverProviderFailure(
        provider: 'Open Library',
        kind: BookCoverFailureKind.serverError,
      ),
    });
  });

  test('stale response without proven cause stays generic without guessing HTTP status', () async {
    Set<BookCoverFailureKind>? reasons;
    Set<BookCoverProviderFailure>? providerFailures;
    final catalog = BookCatalog(
      MockClient(
        (_) async =>
            http.Response('{}', 200, headers: {'x-miau-stale': 'true'}),
      ),
    );
    await expectLater(
      catalog.recoverCoverWithStatus(
        title: 'A Maré',
        author: 'Ana Silva',
        isbn: '',
        onFailureKinds: (value) => reasons = value,
        onProviderFailures: (value) => providerFailures = value,
      ),
      throwsA(
        isA<BookCoverLookupUnavailable>()
            .having((error) => error.kind, 'kind', BookCoverFailureKind.other)
            .having(
              (error) => error.failures,
              'failures',
              contains(
                const BookCoverProviderFailure(
                  provider: 'Google Books',
                  kind: BookCoverFailureKind.other,
                ),
              ),
            ),
      ),
    );
    expect(reasons, {BookCoverFailureKind.other});
    expect(
      providerFailures,
      contains(
        const BookCoverProviderFailure(
          provider: 'Google Books',
          kind: BookCoverFailureKind.other,
        ),
      ),
    );
  });

  test('stale cache preserves covers and suggestions while reporting proven cause when empty', () async {
    var googleCalls = 0;
    final withStaleCover = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          googleCalls++;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'items': [
                  {
                    'id': 'stale-1',
                    'volumeInfo': {
                      'title': 'A Maré',
                      'authors': ['Ana Silva'],
                      'language': 'pt',
                      'imageLinks': {
                        'thumbnail':
                            'https://books.google.com/books/content?id=stale-1',
                      },
                    },
                  },
                ],
              }),
            ),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'x-miau-stale': 'true',
              'x-miau-stale-reason': 'rate_limited',
            },
          );
        }
        return json({'docs': []});
      }),
    );
    expect(
      await withStaleCover.recoverCoverWithStatus(
        title: 'A Maré',
        author: 'Ana Silva',
        isbn: '',
        onProviderFailures: (_) =>
            fail('Resolved stale cover must not report failure'),
      ),
      'https://books.google.com/books/content?id=stale-1',
    );
    // No extra pt-restricted call against the rate-limited host.
    expect(googleCalls, 1);

    List<BookEdition>? suggestions;
    final withStaleSuggestions = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'items': [
                  {
                    'id': 'stale-a',
                    'volumeInfo': {
                      'title': 'A Maré',
                      'authors': ['Ana Silva'],
                      'language': 'pt',
                      'industryIdentifiers': [
                        {'type': 'ISBN_13', 'identifier': '9780000000001'},
                      ],
                      'imageLinks': {
                        'thumbnail':
                            'https://books.google.com/books/content?id=stale-a',
                      },
                    },
                  },
                  {
                    'id': 'stale-b',
                    'volumeInfo': {
                      'title': 'A Maré',
                      'authors': ['Ana Silva'],
                      'language': 'pt',
                      'industryIdentifiers': [
                        {'type': 'ISBN_13', 'identifier': '9780000000002'},
                      ],
                      'imageLinks': {
                        'thumbnail':
                            'https://books.google.com/books/content?id=stale-b',
                      },
                    },
                  },
                ],
              }),
            ),
            200,
            headers: {
              'content-type': 'application/json; charset=utf-8',
              'x-miau-stale': 'true',
              'x-miau-stale-reason': 'server_error',
            },
          );
        }
        return json({}, 503);
      }),
    );
    expect(
      await withStaleSuggestions.recoverCoverWithStatus(
        title: 'A Maré',
        author: 'Ana Silva',
        isbn: '',
        language: 'pt',
        onCandidates: (rows) => suggestions = rows,
        onPartialAvailability: () =>
            fail('Preserved suggestions go to review, not partial failure'),
        onProviderFailures: (_) =>
            fail('Preserved suggestions must not be discarded as failures'),
      ),
      isEmpty,
    );
    expect(suggestions, hasLength(2));

    Set<BookCoverProviderFailure>? emptyStaleFailures;
    final withEmptyStale = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          return http.Response(
            '{"items":[]}',
            200,
            headers: {
              'x-miau-stale': 'true',
              'x-miau-stale-reason': 'rate_limited',
            },
          );
        }
        return json({'docs': []});
      }),
    );
    expect(
      await withEmptyStale.recoverCoverWithStatus(
        title: 'A Maré',
        author: 'Ana Silva',
        isbn: '',
        language: 'pt',
        onProviderFailures: (value) => emptyStaleFailures = value,
      ),
      isEmpty,
    );
    expect(emptyStaleFailures, {
      const BookCoverProviderFailure(
        provider: 'Google Books',
        kind: BookCoverFailureKind.rateLimited,
      ),
    });
  });

  test('an exact Apple Books match can recover after Google 429', () async {
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') return json({}, 429);
        if (request.url.host == 'openlibrary.org') return json({'docs': []});
        expect(request.url.host, 'itunes.apple.com');
        return json({
          'results': [
            {
              'kind': 'ebook',
              'trackId': 123,
              'trackName': 'A Maré',
              'artistName': 'Ana Silva',
              'trackViewUrl': 'https://books.apple.com/br/book/a/id123',
              'artworkUrl100': 'https://is1-ssl.mzstatic.com/image/thumb/a.jpg',
            },
          ],
        });
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'A Maré',
        author: 'Ana Silva',
        isbn: '',
        onFailureKinds: (_) => fail('A cover resolved despite provider error'),
        onProviderFailures: (_) =>
            fail('A cover resolved despite provider error'),
      ),
      'https://is1-ssl.mzstatic.com/image/thumb/a.jpg',
    );
  });

  test('cover lookup respects a known language', () async {
    final catalog = BookCatalog(
      MockClient((r) async {
        if (r.url.host != 'www.googleapis.com') return json({});
        return json({
          'items': [
            {
              'id': 'wrong-language',
              'volumeInfo': {
                'title': 'A Maré',
                'authors': ['Ana Silva'],
                'language': 'en',
                'imageLinks': {
                  'thumbnail': 'https://books.google.com/books/content?id=no',
                },
              },
            },
          ],
        });
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'A Maré',
        author: 'Ana Silva',
        isbn: '',
        language: 'por',
      ),
      isEmpty,
    );
  });

  // Public edition identifiers are from Open Library; the cover IDs below
  // are synthetic fixtures so tests never fetch the actual images.
  test('English recovery expands a truncated Open Library work', () async {
    final requests = <Uri>[];
    final catalog = BookCatalog(
      MockClient((request) async {
        requests.add(request.url);
        if (request.url.host == 'www.googleapis.com') {
          expect(request.url.queryParameters['langRestrict'], 'en');
          return json({'items': []});
        }
        if (request.url.path == '/search.json') {
          expect(request.url.queryParameters['lang'], 'en');
          return json({
            'docs': [
              {
                'key': '/works/OL38405068W',
                'title': 'The Sunshine Court',
                'author_name': ['Nora Sakavic'],
                'cover_i': 999,
                'editions': {
                  'numFound': 3,
                  'docs': [
                    {
                      'key': '/books/OL52245867M',
                      'title': 'The Sunshine Court',
                      'language': ['eng'],
                      'publisher': ['Independently published'],
                      'isbn': ['9798323194506'],
                      'cover_i': 42,
                    },
                  ],
                },
              },
            ],
          });
        }
        expect(request.url.path, '/works/OL38405068W/editions.json');
        expect(request.url.queryParameters['limit'], '20');
        return json({
          'size': 3,
          'entries': [
            {
              'key': '/books/OL52245867M',
              'title': 'The Sunshine Court',
              'languages': [
                {'key': '/languages/eng'},
              ],
              'publishers': ['Independently published'],
              'isbn_13': ['9798323194506'],
              'covers': [42],
            },
            {
              'key': '/books/OL2M',
              'title': 'La cancha del sol',
              'languages': [
                {'key': '/languages/spa'},
              ],
              'publishers': ['Kakao Books'],
              'covers': [43],
            },
            {
              'key': '/books/OL3M',
              'title': 'The Sunshine Court',
              'languages': [
                {'key': '/languages/eng'},
              ],
              'publishers': ['Another publisher'],
              'covers': [44],
            },
          ],
        });
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'The Sunshine Court',
        author: 'Nora Sakavic',
        isbn: '',
        language: 'Inglês',
        publisher: 'Independently published',
      ),
      'https://covers.openlibrary.org/b/id/42-M.jpg',
    );
    expect(requests.length, 3);
  });

  test('English editions are considered without a stored language', () async {
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          expect(request.url.queryParameters['langRestrict'], isNull);
          return json({'items': []});
        }
        expect(request.url.path, '/search.json');
        expect(request.url.queryParameters['lang'], isNull);
        return json({
          'docs': [
            {
              'key': '/works/OL38405068W',
              'title': 'The Sunshine Court',
              'author_name': ['Nora Sakavic'],
              'cover_i': 999,
              'editions': {
                'numFound': 1,
                'docs': [
                  {
                    'key': '/books/OL52245867M',
                    'title': 'The Sunshine Court',
                    'language': ['eng'],
                    'publisher': ['Independently published'],
                    'cover_i': 42,
                  },
                ],
              },
            },
          ],
        });
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'The Sunshine Court',
        author: 'Nora Sakavic',
        isbn: '',
        publisher: 'Independently published',
      ),
      'https://covers.openlibrary.org/b/id/42-M.jpg',
    );
  });

  test('multiple exact English covers stay in review', () async {
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          return json({'items': []});
        }
        expect(request.url.path, '/search.json');
        return json({
          'docs': [
            {
              'key': '/works/OL38405068W',
              'title': 'The Sunshine Court',
              'author_name': ['Nora Sakavic'],
              'cover_i': 999,
              'editions': {
                'numFound': 2,
                'docs': [
                  for (final id in [42, 43])
                    {
                      'key': '/books/OL${id}M',
                      'title': 'The Sunshine Court',
                      'language': ['eng'],
                      'publisher': ['Independently published'],
                      'cover_i': id,
                    },
                ],
              },
            },
          ],
        });
      }),
    );
    var choices = <BookEdition>[];
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'The Sunshine Court',
        author: 'Nora Sakavic',
        isbn: '',
        language: 'eng',
        publisher: 'Independently published',
        onCandidates: (rows) => choices = rows,
      ),
      isEmpty,
    );
    expect(choices.map((row) => row.coverUrl), [
      'https://covers.openlibrary.org/b/id/42-M.jpg',
      'https://covers.openlibrary.org/b/id/43-M.jpg',
    ]);
  });

  test(
    'incomplete Open Library edition list remains a manual choice',
    () async {
      final requests = <Uri>[];
      final catalog = BookCatalog(
        MockClient((request) async {
          requests.add(request.url);
          if (request.url.host == 'www.googleapis.com') {
            return json({'items': []});
          }
          if (request.url.path.endsWith('/editions.json')) {
            return json({'size': 300, 'entries': []});
          }
          return json({
            'docs': [
              {
                'key': '/works/OL38405068W',
                'title': 'The Sunshine Court',
                'author_name': ['Nora Sakavic'],
                'cover_i': 999,
                'editions': {
                  'numFound': 300,
                  'docs': [
                    {
                      'key': '/books/OL52245867M',
                      'title': 'The Sunshine Court',
                      'language': ['eng'],
                      'publisher': ['Independently published'],
                      'cover_i': 42,
                    },
                  ],
                },
              },
            ],
          });
        }),
      );
      var choices = <BookEdition>[];
      expect(
        await catalog.recoverCoverWithStatus(
          title: 'The Sunshine Court',
          author: 'Nora Sakavic',
          isbn: '',
          language: 'en',
          publisher: 'Independently published',
          onCandidates: (rows) => choices = rows,
        ),
        isEmpty,
      );
      expect(
        choices.single.coverUrl,
        'https://covers.openlibrary.org/b/id/42-M.jpg',
      );
      expect(requests.length, 3);
    },
  );

  test('Brazilian language uses Portuguese Google Books results', () async {
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          expect(request.url.queryParameters['langRestrict'], 'pt');
          return json({
            'items': [
              {
                'id': 'br-cover',
                'volumeInfo': {
                  'title': 'O jardim secreto',
                  'authors': ['Ana Silva'],
                  'language': 'pt',
                  'imageLinks': {
                    'thumbnail': 'https://books.google.com/books/content?id=br',
                  },
                },
              },
            ],
          });
        }
        expect(request.url.host, 'openlibrary.org');
        return json({'docs': []});
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'O jardim secreto',
        author: 'Ana Silva',
        isbn: '',
        language: 'Português (Brasil)',
      ),
      'https://books.google.com/books/content?id=br',
    );
  });

  test('Portuguese edition never inherits an unrelated work cover', () async {
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          return json({'items': []});
        }
        expect(request.url.host, 'openlibrary.org');
        expect(
          request.url.queryParameters['fields'],
          contains('editions.cover_i'),
        );
        return json({
          'docs': [
            {
              'key': '/works/OL10W',
              'title': 'The Secret Garden',
              'author_name': ['Ana Silva'],
              'cover_i': 99,
              'editions': {
                'docs': [
                  {
                    'key': '/books/OL10M',
                    'title': 'O jardim secreto',
                    'language': ['por'],
                    'cover_i': 42,
                    'publisher': ['Editora Brasileira'],
                  },
                ],
              },
            },
          ],
        });
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'O jardim secreto',
        author: 'Ana Silva',
        isbn: '',
        language: 'pt',
        publisher: 'Editora Brasileira',
      ),
      'https://covers.openlibrary.org/b/id/42-M.jpg',
    );
  });

  test('unverified Brazilian storefront editions go to review', () async {
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          return json({'items': []});
        }
        if (request.url.host == 'openlibrary.org') {
          return json({
            'docs': [
              {
                'key': '/works/OL10W',
                'title': 'The Secret Garden',
                'author_name': ['Ana Silva'],
                'cover_i': 99,
                'editions': {
                  'docs': [
                    {
                      'key': '/books/OL10M',
                      'title': 'O jardim secreto',
                      'language': ['por'],
                    },
                  ],
                },
              },
            ],
          });
        }
        expect(request.url.host, 'itunes.apple.com');
        expect(request.url.queryParameters['country'], 'br');
        return json({
          'results': [
            for (final id in [101, 102])
              {
                'kind': 'ebook',
                'trackId': id,
                'trackName': 'O jardim secreto',
                'artistName': 'Ana Silva',
                'trackViewUrl': 'https://books.apple.com/br/book/a/id$id',
                'artworkUrl100':
                    'https://is1-ssl.mzstatic.com/image/thumb/$id.jpg',
              },
          ],
        });
      }),
    );
    var choices = <BookEdition>[];
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'O jardim secreto',
        author: 'Ana Silva',
        isbn: '',
        language: 'pt',
        onCandidates: (rows) => choices = rows,
      ),
      isEmpty,
    );
    expect(choices.map((row) => row.id), ['applebooks:101', 'applebooks:102']);
    expect(choices.every((row) => row.provider == 'Apple Books'), isTrue);
  });

  test('import without language tries Portuguese only after a miss', () async {
    final languages = <String?>[];
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'openlibrary.org') return json({'docs': []});
        expect(request.url.host, 'www.googleapis.com');
        final language = request.url.queryParameters['langRestrict'];
        languages.add(language);
        return json({
          'items': [
            if (language == 'pt')
              {
                'id': 'local',
                'volumeInfo': {
                  'title': 'O jardim secreto',
                  'authors': ['Ana Silva'],
                  'language': 'pt',
                  'imageLinks': {
                    'thumbnail':
                        'https://books.google.com/books/content?id=local',
                  },
                },
              },
          ],
        });
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'O jardim secreto',
        author: 'Ana Silva',
        isbn: '',
      ),
      'https://books.google.com/books/content?id=local',
    );
    expect(languages, [null, 'pt']);
  });

  test(
    'direct search falls back to BAU when title with volume is absent',
    () async {
      final hosts = <String>[];
      final catalog = BookCatalog(
        MockClient((request) async {
          hosts.add(request.url.host);
          switch (request.url.host) {
            case 'www.googleapis.com':
              return json({'items': []});
            case 'openlibrary.org':
              return json({'docs': []});
            case 'itunes.apple.com':
              return json({'results': []});
            case 'meta.kafka.com.br':
              expect(
                request.url.queryParameters['q'],
                'Coração de Aço Brandon Sanderson',
              );
              return json({
                'results': [
                  {
                    'work': {
                      'credits': [
                        {'role': 'A01', 'name': 'Brandon Sanderson'},
                      ],
                    },
                    'editions': [
                      {
                        'title': 'Coração de Aço',
                        'isbn': '9788576573463',
                        'language': 'por',
                        'images': [
                          {
                            'url': 'https://public.kafka.com.br/covers/9788576573463.jpg',
                          },
                        ],
                      },
                    ],
                  },
                ],
              });
            default:
              throw StateError('unexpected provider');
          }
        }),
        specializedSources: true,
      );
      final rows = await catalog.search(
        'Coração de Aço livro 1 do Brandon Sanderson',
      );
      expect(rows.single.isbn, '9788576573463');
      expect(hosts.last, 'meta.kafka.com.br');
      await catalog.search('Coração de Aço livro 1 do Brandon Sanderson');
      expect(hosts.where((host) => host == 'meta.kafka.com.br').length, 1);
    },
  );

  test('BAU finds Brazilian edition from a volume-suffixed title', () async {
    final hosts = <String>[];
    final catalog = BookCatalog(
      MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'www.googleapis.com') {
          expect(
            request.url.queryParameters['q'],
            'Coração de Aço Brandon Sanderson',
          );
          return json({'items': []});
        }
        if (request.url.host == 'openlibrary.org') return json({'docs': []});
        if (request.url.host == 'itunes.apple.com') {
          return json({'results': []});
        }
        expect(request.url.host, 'meta.kafka.com.br');
        expect(
          request.url.queryParameters['q'],
          'Coração de Aço Brandon Sanderson',
        );
        return json({
          'results': [
            {
              'work': {
                'credits': [
                  {'role': 'A01', 'name': 'Brandon Sanderson'},
                ],
              },
              'editions': [
                {
                  'title': 'Coração de Aço',
                  'isbn': '9788576573500',
                  'language': 'por',
                  'images': [
                    {
                      'url': 'https://public.kafka.com.br/covers/9788576573463.jpg',
                    },
                  ],
                },
                {
                  'title': 'Coração de Aço',
                  'isbn': '9788576573463',
                  'language': 'por',
                  'publisher': {'name': 'Editora Aleph'},
                  'images': [
                    {
                      'url': 'https://public.kafka.com.br/covers/9788576573463.jpg',
                    },
                  ],
                },
              ],
            },
          ],
        });
      }),
      specializedSources: true,
    );
    var choices = <BookEdition>[];
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'Coração de Aço livro 1',
        author: 'Brandon Sanderson',
        isbn: '',
        language: 'pt',
        onCandidates: (rows) => choices = rows,
      ),
      isEmpty,
    );
    expect(choices.single.isbn, '9788576573463');
    expect(choices.single.provider, 'BAU');
    expect(hosts, [
      'www.googleapis.com',
      'openlibrary.org',
      'itunes.apple.com',
      'meta.kafka.com.br',
    ]);
  });

  test(
    'MangaDex matches exact title alias and author, picks correct PT volume',
    () async {
      const id = '32d76d19-8a05-4db0-9fc2-e0b0648fe9d0';
      const wrong = 'e90bdc47-c8b9-4df7-b2c0-17641b645ee1.jpg';
      const right = '1272e8b9-74b7-425c-aaf2-b481800113a0.jpg';
      final hosts = <String>[];
      final catalog = BookCatalog(
        MockClient((request) async {
          hosts.add(request.url.host);
          if (request.url.host == 'www.googleapis.com') {
            return json({'items': []});
          }
          if (request.url.host == 'openlibrary.org') return json({'docs': []});
          if (request.url.host == 'itunes.apple.com' ||
              request.url.host == 'meta.kafka.com.br') {
            return json({'results': []});
          }
          expect(request.url.host, 'api.mangadex.org');
          if (request.url.path == '/manga') {
            expect(request.url.queryParameters['title'], 'Solo Leveling');
            return json({
              'data': [
                {
                  'id': id,
                  'type': 'manga',
                  'attributes': {
                    'title': {'ko-ro': 'Na Honjaman Level-Up'},
                    'altTitles': [
                      {'en': 'Solo Leveling'},
                    ],
                  },
                  'relationships': [
                    {
                      'type': 'author',
                      'attributes': {'name': 'Chugong (추공)'},
                    },
                    {
                      'type': 'cover_art',
                      'attributes': {
                        'fileName': wrong,
                        'locale': 'ko',
                        'volume': '4',
                      },
                    },
                  ],
                },
              ],
            });
          }
          expect(request.url.path, '/cover');
          expect(request.url.queryParameters['volume'], '1');
          return json({
            'data': [
              {
                'attributes': {
                  'fileName': wrong,
                  'locale': 'ko',
                  'volume': '4',
                },
              },
              {
                'attributes': {
                  'fileName': right,
                  'locale': 'pt-br',
                  'volume': '1',
                },
              },
            ],
          });
        }),
        specializedSources: true,
      );
      var choices = <BookEdition>[];
      expect(
        await catalog.recoverCoverWithStatus(
          title: 'Solo Leveling vol. 1',
          author: 'Chugong',
          isbn: '',
          language: 'pt',
          onCandidates: (rows) => choices = rows,
        ),
        isEmpty,
      );
      expect(
        choices.single.coverUrl,
        'https://uploads.mangadex.org/covers/$id/$right.256.jpg',
      );
      expect(choices.single.language, 'pt-br');
      expect(hosts.where((host) => host == 'api.mangadex.org').length, 2);
      expect(hosts, isNot(contains('api.mangaupdates.com')));
    },
  );

  test(
    'MangaUpdates verifies title and creator before offering series art',
    () async {
      final catalog = BookCatalog(
        MockClient((request) async {
          if (request.url.host == 'www.googleapis.com') {
            return json({'items': []});
          }
          if (request.url.host == 'openlibrary.org') return json({'docs': []});
          if (request.url.host == 'itunes.apple.com' ||
              request.url.host == 'meta.kafka.com.br') {
            return json({'results': []});
          }
          if (request.url.host == 'api.mangadex.org') return json({'data': []});
          expect(request.url.host, 'api.mangaupdates.com');
          if (request.url.path == '/v1/series/search') {
            expect(request.method, 'POST');
            expect(jsonDecode(request.body)['search'], 'Solo Leveling');
            return json({
              'results': [
                {
                  'record': {
                    'series_id': 15180124327,
                    'title': 'Solo Leveling',
                  },
                },
              ],
            });
          }
          expect(request.url.path, '/v1/series/15180124327');
          return json({
            'series_id': 15180124327,
            'title': 'Solo Leveling',
            'authors': [
              {'name': 'Chugong', 'type': 'Author'},
            ],
            'image': {
              'url': {
                'thumb': 'https://cdn.mangaupdates.com/image/thumb/i515366.jpg',
              },
            },
          });
        }),
        specializedSources: true,
      );
      var choices = <BookEdition>[];
      expect(
        await catalog.recoverCoverWithStatus(
          title: 'Solo Leveling',
          author: 'Chugong',
          isbn: '',
          language: 'pt',
          onCandidates: (rows) => choices = rows,
        ),
        isEmpty,
      );
      expect(choices.single.provider, 'MangaUpdates');
      expect(choices.single.coverUrl, endsWith('/i515366.jpg'));
    },
  );

  test('series suffix searches the main title and requires cover review', () async {
    final hosts = <String>[];
    final catalog = BookCatalog(
      MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'www.googleapis.com') {
          expect(request.url.queryParameters['q'], 'O Timbre Neal Shusterman');
          return json({
            'items': [
              for (final row in [
                ('match', 'O Timbre', 'Neal Shusterman'),
                (
                  'subtitle',
                  'O Timbre: O Ceifador, livro 3',
                  'Neal Shusterman',
                ),
                ('wrong-volume', 'O Timbre (O Ceifador #2)', 'Neal Shusterman'),
                ('wrong-author', 'O Timbre', 'Outra pessoa'),
                ('wrong-title', 'O Timbre perdido', 'Neal Shusterman'),
              ])
                {
                  'id': row.$1,
                  'volumeInfo': {
                    'title': row.$2,
                    'authors': [row.$3],
                    'language': 'pt',
                    'imageLinks': {
                      'thumbnail':
                          'https://books.google.com/books/content?id=${row.$1}',
                    },
                  },
                },
            ],
          });
        }
        if (request.url.host == 'openlibrary.org') {
          expect(request.url.queryParameters['q'], 'O Timbre Neal Shusterman');
          return json({'docs': []});
        }
        expect(request.url.host, 'itunes.apple.com');
        expect(request.url.queryParameters['term'], 'O Timbre Neal Shusterman');
        return json({'results': []});
      }),
    );
    var choices = <BookEdition>[];
    expect(
      await catalog.recoverCoverWithStatus(
        title: 'O Timbre (Scythe #3)',
        author: 'Neal Shusterman',
        isbn: '',
        language: 'pt',
        onCandidates: (rows) => choices = rows,
      ),
      isEmpty,
    );
    expect(choices.map((row) => row.title), [
      'O Timbre',
      'O Timbre: O Ceifador, livro 3',
    ]);
    expect(hosts, [
      'www.googleapis.com',
      'openlibrary.org',
      'itunes.apple.com',
    ]);
  });

  test('parentheses in the middle remain part of the searched title', () async {
    const title = 'O (grande) livro';
    final catalog = BookCatalog(
      MockClient((request) async {
        if (request.url.host == 'www.googleapis.com') {
          expect(
            request.url.queryParameters['q'],
            'O (grande) livro Ana Silva',
          );
          return json({
            'items': [
              {
                'id': 'matching',
                'volumeInfo': {
                  'title': title,
                  'authors': ['Ana Silva'],
                  'imageLinks': {
                    'thumbnail':
                        'https://books.google.com/books/content?id=matching',
                  },
                },
              },
            ],
          });
        }
        expect(request.url.host, 'openlibrary.org');
        expect(request.url.queryParameters['q'], 'O (grande) livro Ana Silva');
        return json({'docs': []});
      }),
    );
    expect(
      await catalog.recoverCoverWithStatus(
        title: title,
        author: 'Ana Silva',
        isbn: '',
      ),
      'https://books.google.com/books/content?id=matching',
    );
  });

  test(
    'a parenthesized series name need not match the edition title',
    () async {
      final catalog = BookCatalog(
        MockClient((request) async {
          if (request.url.host == 'www.googleapis.com') {
            expect(
              request.url.queryParameters['q'],
              'The Murder of Roger Ackroyd Agatha Christie',
            );
            return json({
              'items': [
                {
                  'id': 'poirot',
                  'volumeInfo': {
                    'title': 'The Murder of Roger Ackroyd',
                    'authors': ['Agatha Christie'],
                    'imageLinks': {
                      'thumbnail':
                          'https://books.google.com/books/content?id=poirot',
                    },
                  },
                },
              ],
            });
          }
          if (request.url.host == 'openlibrary.org') return json({'docs': []});
          return json({'results': []});
        }),
      );
      var choices = <BookEdition>[];
      expect(
        await catalog.recoverCoverWithStatus(
          title: 'The Murder of Roger Ackroyd (Poirot)',
          author: 'Agatha Christie',
          isbn: '',
          onCandidates: (rows) => choices = rows,
        ),
        isEmpty,
      );
      expect(choices.single.title, 'The Murder of Roger Ackroyd');
    },
  );

  test('finds The Extra with a natural-language author connector', () async {
    final calls = <String>[];
    final catalog = BookCatalog(
      MockClient((r) async {
        calls.add(r.url.host);
        if (r.url.host == 'www.googleapis.com') return json({}, 429);
        expect(r.url.host, 'openlibrary.org');
        expect(r.url.queryParameters['q'], 'The Extra Annie Neugebauer');
        return json({
          'docs': [
            {
              'key': '/works/OL12W',
              'title': 'The Other',
              'author_name': ['Annie Neugebauer'],
            },
            {
              'key': '/works/OL45706261W',
              'title': 'The Extra',
              'author_name': ['Annie Neugebauer'],
            },
          ],
        });
      }),
    );
    final results = await catalog.search('The Extra da Annie Neugebauer');
    expect(results.first.title, 'The Extra');
    expect(results.first.author, 'Annie Neugebauer');
    expect(calls, ['www.googleapis.com', 'openlibrary.org']);
  });

  test('a short title keeps other editions from hiding the Apple match', () async {
    final catalog = BookCatalog(
      MockClient((r) async {
        switch (r.url.host) {
          case 'www.googleapis.com':
            return json({}, 429);
          case 'openlibrary.org':
            return json({
              'docs': [
                {
                  'key': '/works/OL50W',
                  'title': 'The Extra',
                  'author_name': ['Outra pessoa'],
                },
              ],
            });
          case 'itunes.apple.com':
            expect(r.url.queryParameters['term'], 'The Extra');
            if (r.url.queryParameters['country'] == 'us') {
              return json({'results': []});
            }
            expect(r.url.queryParameters['country'], 'br');
            return json({
              'results': [
                {
                  'kind': 'ebook',
                  'trackId': 6758211019,
                  'trackName': 'The Extra',
                  'artistName': 'Annie Neugebauer',
                  'trackViewUrl':
                      'https://books.apple.com/br/book/the-extra/id6758211019',
                },
              ],
            });
          default:
            throw StateError('Unexpected request');
        }
      }),
    );
    final results = await catalog.search('The Extra');
    expect(results.map((book) => book.author), [
      'Annie Neugebauer',
      'Outra pessoa',
    ]);
  });

  test(
    'Open Wide by title finds Jessica Gross in another storefront',
    () async {
      final countries = <String>{};
      final catalog = BookCatalog(
        MockClient((r) async {
          switch (r.url.host) {
            case 'www.googleapis.com':
              return json({}, 429);
            case 'openlibrary.org':
              return json({'docs': []});
            case 'itunes.apple.com':
              expect(r.url.queryParameters['term'], 'Open Wide');
              final country = r.url.queryParameters['country']!;
              countries.add(country);
              return json({
                'results': [
                  {
                    'kind': 'ebook',
                    'trackId': country == 'us' ? 6741887492 : 1111,
                    'trackName': 'Open Wide',
                    'artistName': country == 'us'
                        ? 'Jessica Gross'
                        : 'Outra pessoa',
                    'trackViewUrl':
                        'https://books.apple.com/$country/book/open-wide/'
                        'id${country == 'us' ? 6741887492 : 1111}',
                  },
                ],
              });
            default:
              throw StateError('Unexpected request');
          }
        }),
      );
      final results = await catalog.search('Open Wide');
      expect(countries, {'br', 'us'});
      expect(results.map((book) => book.author), [
        'Outra pessoa',
        'Jessica Gross',
      ]);
    },
  );

  test(
    'Apple results collapse regional IDs, keeping the covered edition',
    () async {
      Map<String, Object> apple(
        int id,
        String title,
        String author, [
        String artwork = '',
      ]) => {
        'kind': 'ebook',
        'trackId': id,
        'trackName': title,
        'artistName': author,
        'trackViewUrl': 'https://books.apple.com/br/book/sample/id$id',
        'artworkUrl100': artwork,
        'description': '<p>Sinopse&#xa0;de teste.</p>',
      };
      const title = 'Find Me Where It Ends';
      final api = BookCatalog(
        MockClient((r) async {
          switch (r.url.host) {
            case 'www.googleapis.com':
              return json({}, 429);
            case 'openlibrary.org':
              return json({'docs': []});
            case 'itunes.apple.com':
              return json({
                'results': [
                  apple(
                    6758952748,
                    title,
                    'Cassandra Khaw',
                    'https://mzstatic.invalid/image/thumb/wrong.jpg',
                  ),
                  apple(
                    6762310150,
                    title,
                    'Cassandra Khaw',
                    'https://is1-ssl.mzstatic.com/image/thumb/cover.jpg',
                  ),
                  apple(303, title, 'Outra autora'),
                ],
              });
            default:
              throw StateError('Unexpected request');
          }
        }),
      );
      final results = await api.search(title);
      expect(results.map((book) => book.id), [
        'applebooks:6762310150',
        'applebooks:303',
      ]);
      expect(results.first.coverUrl, endsWith('/cover.jpg'));
      expect(results.first.description, 'Sinopse de teste.');
    },
  );

  test('exact ISBN uses edition cover and linked work synopsis', () async {
    var calls = 0;
    final api = BookCatalog(
      MockClient((r) async {
        calls++;
        return switch (r.url.path) {
          '/books/v1/volumes' => json({
            'items': [_item('wrong', 'pt', '9780141439518')],
          }),
          '/api/books' => json({
            'ISBN:9788545702870': {
              'title': 'Edição',
              'key': '/books/OL42M',
              'number_of_pages': 240,
              'cover': {
                'medium': 'https://covers.openlibrary.org/b/id/5-M.jpg',
              },
            },
          }),
          '/books/OL42M.json' => json({
            'key': '/books/OL42M',
            'isbn_13': ['9788545702870'],
            'works': [
              {'key': '/works/OL42W'},
            ],
          }),
          '/works/OL42W.json' => json({
            'key': '/works/OL42W',
            'description': {'value': 'Sinopse'},
            'covers': [99],
          }),
          _ => throw StateError('Unexpected request'),
        };
      }),
    );
    final results = await Future.wait(
      List.generate(2, (_) => api.details('isbn:9788545702870', '')),
    );
    expect(results.first!.description, 'Sinopse');
    expect(results.first!.coverUrl, endsWith('/5-M.jpg'));
    expect(results.first!.workKey, '/works/OL42W');
    expect(results.first!.pageCount, 240);
    expect(results.last, same(results.first));
    expect(calls, 4);
  });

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
          if (r.url.host == 'itunes.apple.com') return json({'results': []});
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
      expect(calls, [
        'www.googleapis.com',
        'openlibrary.org',
        'itunes.apple.com',
        'itunes.apple.com',
      ]);
    },
  );
  test(
    'stale metadata cannot confirm that a book has no matching cover',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          '{"docs":[]}',
          200,
          headers: {'x-miau-stale': 'true'},
        ),
      );
      addTearDown(client.close);
      final catalog = BookCatalog(client);
      await expectLater(
        catalog.recoverCoverWithStatus(
          title: 'Livro de teste',
          author: 'Autora',
          isbn: '',
        ),
        throwsA(isA<BookCoverLookupUnavailable>()),
      );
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

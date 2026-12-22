import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/archive_epub.dart';

void main() {
  const id = 'example-edition';
  const license = 'https://creativecommons.org/publicdomain/zero/1.0/';
  final payload = [0x50, 0x4b, 0x03, 0x04, 0x0a];

  http.Response record({
    Map<String, Object> extra = const {},
    Map<String, Object> file = const {},
  }) => http.Response.bytes(
    utf8.encode(
      jsonEncode({
        'd1': 'ia800001.us.archive.org',
        'metadata': {
          'identifier': id,
          'mediatype': 'texts',
          'title': 'Livro de teste',
          'creator': 'Autora Fictícia',
          'licenseurl': license,
          ...extra,
        },
        'files': [
          {'name': 'book.epub', 'format': 'EPUB', 'size': '5', ...file},
        ],
      }),
    ),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  test(
    'official catalog search returns only exact title and author matches',
    () async {
      var calls = 0;
      final archive = ArchiveEpub(
        MockClient((request) async {
          calls++;
          expect(request.url.host, 'archive.org');
          expect(request.url.path, '/advancedsearch.php');
          expect(request.url.queryParameters['rows'], '8');
          expect(request.url.queryParametersAll['fl[]'], [
            'identifier',
            'title',
            'creator',
          ]);
          expect(request.url.queryParameters['q'], contains('mediatype:texts'));
          expect(request.followRedirects, isFalse);
          return http.Response(
            jsonEncode({
              'response': {
                'docs': [
                  {
                    'identifier': 'correct',
                    'title': 'Livro de teste',
                    'creator': ['Fictícia, Autora'],
                  },
                  {
                    'identifier': 'incorrect-title',
                    'title': 'Livro de teste 2',
                    'creator': 'Autora Fictícia',
                  },
                  {
                    'identifier': 'incorrect-author',
                    'title': 'Livro de teste',
                    'creator': 'Outra Autora',
                  },
                  {
                    'identifier': '../invalid',
                    'title': 'Livro de teste',
                    'creator': 'Autora Fictícia',
                  },
                  {
                    'identifier': 'correct',
                    'title': 'Livro de teste',
                    'creator': 'Autora Fictícia',
                  },
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
        maxBytes: 128,
      );
      final matches = await archive.search('Livro de teste', 'Autora Fictícia');
      expect(matches.map((match) => match.identifier), ['correct']);
      expect(calls, 1);
      expect(await archive.search('Livro de teste', ''), isEmpty);
      expect(calls, 1);
    },
  );

  test('Archive source is hidden without affecting other book sources', () {
    expect(ArchiveEpub.isArchiveSource('Internet Archive', ''), isTrue);
    expect(
      ArchiveEpub.isArchiveSource('Other', 'https://archive.org/details/book'),
      isTrue,
    );
    expect(
      ArchiveEpub.isArchiveSource(
        'Open Library',
        'https://openlibrary.org/books/OL1M',
      ),
      isFalse,
    );
    expect(
      ArchiveEpub.isArchiveSource(
        'Project Gutenberg',
        'https://gutenberg.org/ebooks/1',
      ),
      isFalse,
    );
  });

  test('checks exact attributed links without sending a request', () {
    expect(
      ArchiveEpub.identifierFromSource('https://archive.org/details/$id'),
      id,
    );
    expect(
      ArchiveEpub.identifierFromSource(
        'https://archive.org.evil.test/details/$id',
      ),
      isNull,
    );
    expect(
      ArchiveEpub.identifierFromSource('https://archive.org/details/a%2Fb'),
      isNull,
    );
    expect(
      ArchiveEpub.identifierFromSource(
        'https://archive.org/details/$id?token=secret',
      ),
      isNull,
    );
  });

  test(
    'public edition only downloads after lookup, through exact IA mirror',
    () async {
      final visited = <Uri>[];
      final service = ArchiveEpub(
        MockClient((request) async {
          visited.add(request.url);
          expect(request.followRedirects, isFalse);
          expect(request.headers.keys, isNot(contains('authorization')));
          expect(request.headers.keys, isNot(contains('cookie')));
          if (request.url.path.startsWith('/metadata/')) return record();
          if (request.url.host == 'archive.org') {
            return http.Response(
              '',
              302,
              headers: {
                'location':
                    'https://ia800001.us.archive.org/24/items/$id/book.epub',
              },
            );
          }
          return http.Response.bytes(
            payload,
            200,
            headers: {'content-type': 'application/epub+zip'},
          );
        }),
        maxBytes: 128,
      );
      final offer = (await service.lookup(id))!;
      expect(offer.title, 'Livro de teste');
      expect(offer.author, 'Autora Fictícia');
      expect(offer.license, license);
      expect(visited.single.path, '/metadata/$id');
      expect(await service.download(offer), payload);
      expect(visited.length, 3);
    },
  );

  test('lending, unknown licenses, private files and mismatched editions never download', () async {
    for (final response in [
      record(extra: {'access-restricted-item': 'true'}),
      record(
        extra: {
          'collection': ['inlibrary'],
        },
      ),
      record(extra: {'licenseurl': 'https://example.com/public-domain'}),
      record(extra: {'identifier': 'another-edition'}),
      record(file: {'private': 'true'}),
      record(file: {'format': 'ACS Encrypted EPUB'}),
    ]) {
      final service = ArchiveEpub(
        MockClient((request) async {
          expect(request.url.path, '/metadata/$id');
          return response;
        }),
        maxBytes: 128,
      );
      expect(await service.lookup(id), isNull);
    }
  });

  test('oversize rejected in metadata before any file request', () async {
    final service = ArchiveEpub(
      MockClient((request) async {
        expect(request.url.path, '/metadata/$id');
        return record(file: {'size': '1024'});
      }),
      maxBytes: 128,
    );
    await expectLater(service.lookup(id), throwsFormatException);
  });

  test('invalid file payload and cross-domain redirect rejected', () async {
    var malicious = false;
    final service = ArchiveEpub(
      MockClient((request) async {
        if (request.url.path.startsWith('/metadata/')) return record();
        expect(request.url.host, 'archive.org');
        return malicious
            ? http.Response(
                '',
                302,
                headers: {
                  'location': 'https://evil.test/24/items/$id/book.epub',
                },
              )
            : http.Response('abcde', 200);
      }),
      maxBytes: 128,
    );
    final offer = (await service.lookup(id))!;
    await expectLater(service.download(offer), throwsFormatException);
    malicious = true;
    expect(await service.download(offer), isNull);
  });
}

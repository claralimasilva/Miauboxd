import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/book_credits_panel.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('book characters survive backup but old books default to empty', () {
    final item = MediaEntry(
      id: 'local-book',
      title: 'Livro fictício',
      kind: MediaKind.book,
      bookCharacters: normalizeBookCharacters([' Ana ', 'ana', 'Bia', '']),
    );
    expect(MediaEntry.fromJson(item.toJson()).bookCharacters, ['Ana', 'Bia']);
    final old = item.toJson()..remove('bookCharacters');
    expect(MediaEntry.fromJson(old).bookCharacters, isEmpty);
  });

  test(
    'author lookups use exact Open Library keys and reuse the result',
    () async {
      final requested = <Uri>[];
      final catalog = BookAuthorCatalog(
        MockClient((request) async {
          requested.add(request.url);
          if (request.url.path == '/works/OL123W.json') {
            return http.Response(
              '{"key":"/works/OL123W","authors":[{"author":{"key":"/authors/OL456A"}}]}',
              200,
            );
          }
          expect(request.url.path, '/authors/OL456A.json');
          return http.Response.bytes(
            utf8.encode(
              '{"key":"/authors/OL456A","name":"Autora Fictícia","bio":{"value":"<b>Biografia</b>."}}',
            ),
            200,
          );
        }),
      );
      final item = MediaEntry(
        id: 'isbn:9786555657630',
        title: 'Livro fictício',
        kind: MediaKind.book,
        externalIds: ['openlibrary:/works/OL123W'],
      );
      final result = await catalog.load(item);
      expect(result?.name, 'Autora Fictícia');
      expect(result?.bio, 'Biografia.');
      expect(await catalog.load(item), same(result));
      expect(requested.length, 2);
      expect(requested.every((uri) => uri.host == 'openlibrary.org'), isTrue);
      expect(
        await catalog.load(
          MediaEntry(id: 'manual', title: 'Sem ISBN', kind: MediaKind.book),
        ),
        isNull,
      );
      expect(requested.length, 2);
    },
  );
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/miau_estante_delivery.dart';

const item = '21b45403-a8db-4598-88d6-a9ce5aa36139';
void main() {
  for (final mode in [
    'ok',
    'other-origin',
    'stale',
    'legacy',
    'wrong-key',
    'precondition',
  ]) {
    test('Miau Estante upload: $mode', () async {
      final stages = <String>[];
      var current = true;
      final client = MockClient((request) async {
        if (request.url.host == 'private-bucket.s3.amazonaws.com') {
          expect(
            request.headers.keys.map((h) => h.toLowerCase()),
            isNot(contains('authorization')),
          );
          expect(request.method, 'PUT');
          expect(request.headers['Content-Type'], 'application/epub+zip');
          expect(request.headers['If-None-Match'], '*');
          expect(request.followRedirects, isFalse);
          expect(request.contentLength, 7);
          expect(request.bodyBytes, [80, 75, 3, 4, 0, 0, 0]);
          stages.add('upload');
          if (mode == 'stale') current = false;
          return http.Response('', mode == 'precondition' ? 412 : 204);
        }
        expect(request.url.host, 'miau.example');
        expect(request.headers['Authorization'], 'Bearer fixture-session');
        final data = jsonDecode(request.body) as Map;
        final action = data['action'] as String;
        stages.add(action);
        if (action == 'begin') {
          return http.Response(
            jsonEncode({
              'id': item,
              'upload': {
                'method': mode == 'legacy' ? 'POST' : 'PUT',
                'url': Uri.https(
                  mode == 'other-origin'
                      ? 'other.example'
                      : 'private-bucket.s3.amazonaws.com',
                  mode == 'wrong-key' ? '/staging/other' : '/staging/$item',
                  {
                    'X-Amz-SignedHeaders':
                        'content-length;content-type;host;if-none-match',
                  },
                ).toString(),
              },
            }),
            201,
          );
        }
        expect(data.keys, unorderedEquals(['action', 'id']));
        return http.Response(jsonEncode({'id': item, 'bytes': 7}), 200);
      });
      final delivery = MiauEstanteHttpsDelivery(
        endpoint: Uri.parse('https://miau.example/estante'),
        uploadOrigin: Uri.parse('https://private-bucket.s3.amazonaws.com'),
        httpClient: client,
        account: () async => (owner: 'fixture-user', bearer: 'fixture-session'),
      );
      final future = delivery.send((
        workId: 'fixture-work',
        title: 'Livro sintético',
        author: null,
        bytes: Uint8List.fromList([80, 75, 3, 4, 0, 0, 0]),
      ), () => current);
      if (mode == 'ok') {
        expect(await future, item);
        expect(stages, ['begin', 'upload', 'finalize']);
      } else {
        await expectLater(future, throwsA(anything));
        expect(
          stages,
          mode == 'stale' || mode == 'precondition'
              ? ['begin', 'upload']
              : ['begin'],
        );
      }
    });
  }
}

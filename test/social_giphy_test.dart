import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/social_giphy.dart';

Map<String, Object> _gif(String url, {String rating = 'pg'}) => {
  'id': 'MiauExample',
  'type': 'gif',
  'title': 'Gatinho fictício',
  'username': 'artista_teste',
  'rating': rating,
  'images': {
    'fixed_width_small_still': {'url': url},
    'fixed_width': {'url': url},
  },
};

void main() {
  test(
    'explicit search reaches GIPHY directly and leaves its URL untouched',
    () async {
      const url = 'https://media4.giphy.com/media/fiction/giphy.gif?cid=test';
      final client = MockClient((request) async {
        expect(request.url.host, 'api.giphy.com');
        expect(request.url.path, '/v1/gifs/search');
        expect(request.url.queryParameters['q'], ' gatinho ');
        expect(request.url.queryParameters['rating'], 'pg');
        expect(request.headers['authorization'], isNull);
        return http.Response(
          jsonEncode({
            'data': [_gif(url)],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });
      addTearDown(client.close);
      final results = await SocialGiphy(
        client,
        'fictional',
      ).search(' gatinho ');
      expect(results.single.id, 'MiauExample');
      expect(results.single.url, url);
      expect(results.single.credit, '@artista_teste');
    },
  );

  test('load resolves animation without rewriting provider URL', () async {
    const still = 'https://media.giphy.com/media/seed/still.gif';
    const animated = 'https://media.giphy.com/media/seed/animated.gif?cid=seed';
    final client = MockClient((request) async {
      expect(request.url.path, '/v1/gifs/MiauExample');
      expect(request.headers['authorization'], isNull);
      final data = _gif(still);
      data['images'] = {
        'fixed_width_small_still': {'url': still},
        'fixed_width': {'url': animated},
      };
      return http.Response(
        jsonEncode({'data': data}),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );
    });
    addTearDown(client.close);
    final picked = await SocialGiphy(client, 'fictional').load('MiauExample');
    expect(picked?.url, animated);
    expect(picked?.credit, '@artista_teste');
  });

  test(
    'rejects empty and overlong searches without sending requests',
    () async {
      final client = MockClient(
        (_) async => throw StateError('unexpected call'),
      );
      addTearDown(client.close);
      final api = SocialGiphy(client, 'fictional');
      expect(await api.search('   '), isEmpty);
      expect(await api.search(List.filled(51, 'x').join()), isEmpty);
    },
  );

  test('an untrusted media host is not rendered', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'data': [_gif('https://giphy.com.other.test/bad.gif')],
        }),
        200,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      ),
    );
    addTearDown(client.close);
    await expectLater(
      SocialGiphy(client, 'fictional').search('gato'),
      throwsFormatException,
    );
  });
}

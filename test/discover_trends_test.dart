import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/discover_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'series premieres are bounded by first air date and popularity',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/3/discover/tv');
        expect(request.url.queryParameters['first_air_date.gte'], '2026-09-17');
        expect(request.url.queryParameters['first_air_date.lte'], '2026-12-16');
        expect(request.url.queryParameters['sort_by'], 'popularity.desc');
        return http.Response(
          '{"results":[{"id":1,"name":"New","first_air_date":"2026-10-01"},'
          '{"id":2,"name":"Old","first_air_date":"2010-01-01"}]}',
          200,
        );
      });
      final rows = await Catalog(
        client,
      ).seriesPremieres(tmdb: 'key', today: DateTime(2026, 12, 16));
      expect(rows.single.title, 'New');
      expect(rows.single.releaseYear, '2026');
      client.close();
    },
  );

  test(
    'returning series require a recent season premiere, not just an episode',
    () async {
      final client = MockClient((request) async {
        if (request.url.path == '/3/discover/tv') {
          expect(request.url.queryParameters['air_date.gte'], '2026-09-17');
          return http.Response(
            '{"results":[{"id":1,"name":"Returning","first_air_date":"2010-01-01"},'
            '{"id":2,"name":"Long running","first_air_date":"2010-01-01"}]}',
            200,
          );
        }
        return http.Response(
          request.url.path == '/3/tv/1'
              ? '{"seasons":[{"season_number":2,"air_date":"2026-11-01"}]}'
              : '{"seasons":[{"season_number":2,"air_date":"2025-01-01"}]}',
          200,
        );
      });
      final rows = await Catalog(client).seriesPremieres(
        tmdb: 'key',
        returning: true,
        today: DateTime(2026, 12, 16),
      );
      expect(rows.single.title, 'Returning');
      client.close();
    },
  );

  test('weekly film trends use the dedicated endpoint', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/3/trending/movie/week');
      return http.Response(
        '{"results":[{"id":1,"title":"Film","genre_ids":[28]}]}',
        200,
      );
    });
    final rows = await Catalog(client).trending(MediaKind.film, tmdb: 'key');
    expect(rows.single.genres, ['Ação']);
    client.close();
  });
  test('special format aliases are recognized', () {
    expect(
      isAnimeSpecial(
        MediaEntry(
          id: 'a',
          title: 'Special',
          kind: MediaKind.anime,
          platforms: ['TV Special'],
        ),
      ),
      isTrue,
    );
  });
}

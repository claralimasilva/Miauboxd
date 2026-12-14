import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog.dart';
import 'package:miauboxd/discover_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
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

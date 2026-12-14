import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/work_availability.dart';

void main() {
  test('anime regional matching requires title, animation and year', () {
    final anime = MediaEntry(
      id: 'mal:1',
      title: 'Example',
      kind: MediaKind.anime,
      releaseYear: '2020',
    );
    expect(
      animeAvailabilityMatch(anime, {
        'name': 'Example',
        'genre_ids': [16],
        'first_air_date': '2020-01-01',
      }),
      isTrue,
    );
    expect(
      animeAvailabilityMatch(anime, {
        'name': 'Example',
        'genre_ids': [18],
        'first_air_date': '2020-01-01',
      }),
      isFalse,
    );
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:miauboxd/external_reviews.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('OMDb separates critic percentage from audience average', () {
    final rows = omdbReviewRatings({
      'Metascore': '82',
      'Ratings': [
        {'Source': 'Rotten Tomatoes', 'Value': '91%'},
      ],
      'imdbRating': '7.3',
      'imdbVotes': '1,234',
    });
    expect(rows.where((r) => r.critics), hasLength(2));
    expect(rows.singleWhere((r) => r.percentage).label, '91% positivas');
    expect(rows.singleWhere((r) => !r.critics).count, 1234);
    expect(rows.singleWhere((r) => !r.critics).label, '7,3/10');
  });

  test('IGDB does not combine critics and members', () {
    final rows = igdbReviewRatings({
      'aggregated_rating': 80,
      'aggregated_rating_count': 8,
      'rating': 92,
      'rating_count': 100,
      'url': 'https://www.igdb.com/games/example',
    });
    expect(rows.singleWhere((r) => r.critics).value, 80);
    expect(rows.singleWhere((r) => !r.critics).value, 92);
    expect(rows.singleWhere((r) => r.critics).count, 8);
  });

  test('untrusted source links and missing or invalid scores rejected', () {
    expect(
      externalSourceUrl('https://www.themoviedb.org@other.test/review', {
        'www.themoviedb.org',
      }),
      isNull,
    );
    expect(
      externalSourceUrl('http://www.themoviedb.org/review', {
        'www.themoviedb.org',
      }),
      isNull,
    );
    expect(externalScore('N/A', 100), isNull);
    expect(externalScore(101, 100), isNull);
    expect(externalScore(double.nan, 100), isNull);
  });

  test('episode ratings do not query or reuse work ratings', () async {
    final client = MockClient(
      (_) async => throw StateError('unexpected request'),
    );
    final service = ExternalReviews(client);
    final result = await service.read(
      MediaEntry(id: 'tmdb:tv:123', title: 'Series', kind: MediaKind.series),
      episode: 3,
    );
    expect(result.ratings, isEmpty);
    expect(result.links, isEmpty);
    expect(result.failed, isFalse);
  });
}

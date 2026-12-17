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

  test('only actual external ratings or individual reviews enable the tab', () {
    const generic = ExternalReviewLink(
      'Steam',
      'Avaliações',
      'https://steamcommunity.com/app/42/reviews/',
    );
    const individual = ExternalReviewLink(
      'OpenCritic',
      'Critic',
      'https://opencritic.com/game/42',
      individual: true,
      critics: true,
    );
    expect(const ExternalReviewData([], [], false).hasContent, isFalse);
    expect(const ExternalReviewData([], [generic], false).hasContent, isFalse);
    expect(const ExternalReviewData([], [generic], true).hasContent, isFalse);
    expect(
      const ExternalReviewData([], [individual], false).hasContent,
      isTrue,
    );
    expect(
      const ExternalReviewData(
        [ExternalRating('IGDB', 85, 100, critics: true)],
        [],
        false,
      ).hasContent,
      isTrue,
    );
  });

  test(
    'OpenCritic match requires title, release year and recognized platform',
    () {
      final game = MediaEntry(
        id: 'rawg:42',
        title: 'Hades',
        kind: MediaKind.game,
        releaseYear: '2020',
        platforms: ['Steam'],
      );
      final exact = {
        'name': 'Hades',
        'firstReleaseDate': '2020-09-17T00:00:00Z',
        'platforms': ['PC'],
      };
      expect(openCriticMatch(game, exact), isTrue);
      expect(openCriticMatch(game, {...exact, 'name': 'Hades II'}), isFalse);
      expect(
        openCriticMatch(game, {...exact, 'firstReleaseDate': '2025-01-01'}),
        isFalse,
      );
      expect(
        openCriticMatch(game, {
          ...exact,
          'platforms': ['PlayStation 5'],
        }),
        isFalse,
      );
      expect(openCriticMatch(game, {...exact, 'platforms': []}), isFalse);
    },
  );
}

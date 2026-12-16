import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_hidden_works.dart';
import 'package:miauboxd/social_review_projection.dart';

void main() {
  test(
    'half stars, absent notes and episode feedback preserve original data',
    () {
      final e = MediaEntry(
        id: 'mal:1',
        title: 'Anime',
        kind: MediaKind.anime,
        rating: 4.5,
        review: 'work',
        subReviews: {'episode:1': 'comment', 'season:1': 'not an episode'},
        subEmotions: {'episode:1': 'love'},
      );
      final rows = socialReviewProjection([e], {});
      expect(rows, hasLength(2));
      expect(rows.first['rating'], 9);
      expect(rows.last['rating'], isNull);
      expect(rows.last['emotion'], 1);
      expect(socialReviewProjection([e], {socialWorkKey(e)}), isEmpty);
    },
  );
  test('platform instances with same verified catalog count once', () {
    final a = MediaEntry(
      id: 'steam:12',
      title: 'Game',
      kind: MediaKind.game,
      externalIds: ['rawg:1'],
      rating: 4,
    );
    final b = MediaEntry(
      id: 'psn:12',
      title: 'Game',
      kind: MediaKind.game,
      externalIds: ['rawg:1'],
      rating: 5,
    );
    expect(socialReviewProjection([a, b], {}), hasLength(1));
    expect(socialReviewProjection([a, b], {}).single['catalog_id'], 'rawg:1');
  });
}

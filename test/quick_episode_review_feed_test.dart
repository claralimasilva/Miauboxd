import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_mutations.dart';
import 'package:miauboxd/social_library.dart';

void main() {
  for (final kind in [MediaKind.series, MediaKind.anime]) {
    test(
      'quick rating belongs to the newly watched episode of ${kind.name}',
      () {
        final entry = MediaEntry(
          id: 'entry',
          title: 'Work',
          kind: kind,
          total: 3,
          status: MediaStatus.active,
          progress: 1,
          rating: 3,
          subRatings: {'episode:1': 4},
          privateEpisodeReviews: {2},
          subReviews: {'episode:2': 'Private note'},
        );
        final next = LibraryMutations.recordActivity(
          entry,
          DateTime.utc(2026),
          quickRating: 4.5,
          minutes: 25,
        );
        expect(next.watchedEpisodes, {1, 2});
        expect(next.subRatings, {'episode:1': 4, 'episode:2': 4.5});
        expect(next.rating, 3);
        expect(next.history.last.minutes, 25);
        expect(next.privateEpisodeReviews, {2});
        expect(next.subReviews['episode:2'], 'Private note');
        expect(entry.watchedEpisodes, {1});
        final last = LibraryMutations.recordActivity(
          next,
          DateTime.utc(2026, 2),
          quickRating: 0,
        );
        expect(last.status, MediaStatus.completed);
        expect(last.subRatings.containsKey('episode:3'), isFalse);
      },
    );
  }
  test('review spoiler checks exact catalog identity and watched episode', () {
    final entry = MediaEntry(
      id: 'tmdb:tv:42',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
      total: 10,
      progress: 2,
    );
    SocialActivity event(int? episode, {bool reported = false}) =>
        SocialActivity(
          'owner',
          'friend',
          SharedWork.fromEntry(entry),
          DateTime.utc(2026),
          id: 'post',
          eventType: 'post',
          episode: episode,
          spoilerReported: reported,
        );
    expect(feedReviewNeedsSpoiler(event(2), [entry]), isFalse);
    expect(feedReviewNeedsSpoiler(event(3), [entry]), isTrue);
    expect(feedReviewNeedsSpoiler(event(null), [entry]), isTrue);
    expect(feedReviewNeedsSpoiler(event(2, reported: true), [entry]), isTrue);
    expect(feedReviewNeedsSpoiler(event(2), []), isTrue);
    entry.status = MediaStatus.completed;
    expect(feedReviewNeedsSpoiler(event(null), [entry]), isFalse);
  });
}

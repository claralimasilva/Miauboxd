import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_mutations.dart';
import 'package:miauboxd/library_repository.dart';
import 'package:miauboxd/library_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('metadata refresh preserves personal data and known episode count', () {
    final entry = MediaEntry(
      id: 'series:1',
      title: 'Series',
      kind: MediaKind.series,
      total: 12,
      rating: 4.5,
      review: 'Review',
      favorite: true,
    )..setEpisodeWatched(1, true, at: DateTime.utc(2026));
    final details = MediaEntry(
      id: entry.id,
      title: entry.title,
      kind: entry.kind,
      total: 8,
      synopsis: 'New synopsis',
    );
    final result = LibraryMutations.mergeMetadata(entry, details);
    expect(result.synopsis, 'New synopsis');
    expect(result.total, 12);
    expect(result.rating, 4.5);
    expect(result.review, 'Review');
    expect(result.favorite, isTrue);
    expect(result.watchedEpisodes, {1});
    expect(result.history.single.at, entry.history.single.at);
    expect(entry.synopsis, isEmpty);
  });

  test('timed activity and episode reactions do not mutate original entry', () {
    final original = MediaEntry(
      id: 'anime:1',
      title: 'Anime',
      kind: MediaKind.anime,
      total: 1,
    );
    expect(LibraryMutations.episodeReaction(original, 1, 4, '', ''), isNull);
    final completed = LibraryMutations.recordActivity(
      original,
      DateTime.utc(2026),
      minutes: 24,
    );
    expect(completed.status, MediaStatus.completed);
    expect(completed.progress, 1);
    expect(completed.history.single.minutes, 24);
    final reacted = LibraryMutations.episodeReaction(
      completed,
      1,
      4.5,
      'Review',
      'happy',
    )!;
    expect(reacted.subRatings['episode:1'], 4.5);
    expect(reacted.subReviews['episode:1'], 'Review');
    expect(reacted.subEmotions['episode:1'], 'happy');
    expect(completed.subRatings, isEmpty);
    expect(original.history, isEmpty);
    expect(original.status, MediaStatus.planned);
  });

  test(
    'repository preserves unrelated works and rejects mismatched IDs',
    () async {
      final a = MediaEntry(id: 'a', title: 'A', kind: MediaKind.film)
        ..ensureIncarnationId();
      final b = MediaEntry(id: 'b', title: 'B', kind: MediaKind.game);
      SharedPreferences.setMockInitialValues({
        LibraryStore.legacyKey: encodeLibrary([a, b]),
      });
      final repository = LibraryRepository(
        await SharedPreferences.getInstance(),
      );
      final entries = repository.initialEntries(null);
      final next = MediaEntry.fromJson(a.toJson()..remove(incarnationIdKey))
        ..favorite = true;
      expect(await repository.saveEntry(entries, 1, next), isFalse);
      expect(await repository.saveEntry(entries, 0, next), isTrue);
      final saved = repository.initialEntries(null);
      expect(saved.first.favorite, isTrue);
      expect(saved.first.incarnationId, a.incarnationId);
      final replacement = MediaEntry.fromJson(
        a.toJson()..remove(incarnationIdKey),
      )..ensureIncarnationId();
      expect(await repository.saveEntry(saved, 0, replacement), isFalse);
      expect(
        repository.initialEntries(null).first.incarnationId,
        a.incarnationId,
      );
      expect(saved.last.toJson(), b.toJson());
      expect(entries.first.favorite, isFalse);
    },
  );
}

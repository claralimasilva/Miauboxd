import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_hidden_works.dart';
import 'package:miauboxd/social_library.dart';

void main() {
  test('projection omits private metadata and excludes hidden instances', () {
    final entry = MediaEntry(
      id: 'imdb:tt123',
      title: 'Film',
      kind: MediaKind.film,
      status: MediaStatus.completed,
      favorite: true,
      rating: 5,
      review: 'private',
      synopsis: 'not sent',
      poster: 'https://example.com/poster',
      progress: 4,
    );
    final rows = socialProjection([entry, entry], {});
    expect(rows, hasLength(1));
    expect(rows.single.keys.toSet(), {
      'work_key',
      'kind',
      'status',
      'favorite',
      'title',
      'catalog_id',
      'platform',
    });
    expect(socialProjection([entry], {socialWorkKey(entry)}), isEmpty);
    final imported = SharedWork.fromEntry(entry).newEntry();
    expect(imported.status, MediaStatus.planned);
    expect(imported.rating, 0);
    expect(imported.favorite, isFalse);
    expect(imported.progress, 0);
    expect(imported.review, isEmpty);
  });
  test('progress includes only counts and a recent still-watched episode', () {
    final now = DateTime.utc(2026, 12, 15);
    final entry = MediaEntry(
      id: 'mal:1',
      title: 'Anime',
      kind: MediaKind.anime,
      total: 12,
      watchedEpisodes: {1, 2},
      history: [
        ActivityRecord(now.subtract(const Duration(days: 90)), 1, 'Old'),
        ActivityRecord(now.subtract(const Duration(hours: 1)), 2, 'Recent'),
        ActivityRecord(now, 3, 'Undone'),
      ],
      review: 'private',
    );
    final rows = socialProgressProjection(
      [entry],
      {},
      includeActivity: true,
      now: now,
    );
    expect(rows.single['watched'], 2);
    expect(rows.single['episode'], 2);
    expect(rows.single.keys.toSet(), {
      'work_key',
      'watched',
      'total',
      'episode',
      'event_at',
    });
    expect(
      socialProgressProjection(
        [entry],
        {},
        includeActivity: false,
        now: now,
      ).single.containsKey('episode'),
      isFalse,
    );
    expect(
      socialProgressProjection(
        [entry],
        {socialWorkKey(entry)},
        includeActivity: true,
        now: now,
      ),
      isEmpty,
    );
  });

  test('book activity projects only the latest explicit save time', () {
    final now = DateTime.utc(2026, 12, 20);
    final saved = now.subtract(const Duration(minutes: 1));
    final book = MediaEntry(
      id: 'isbn:9780140449136',
      title: 'Synthetic book',
      kind: MediaKind.book,
      status: MediaStatus.active,
      history: [
        ActivityRecord(saved, null, 'Progresso de leitura atualizado'),
        ActivityRecord(now, null, 'Progresso de leitura'),
      ],
    );
    expect(
      socialProgressProjection([book], {}, includeActivity: true, now: now),
      [
        {
          'work_key': socialWorkKey(book),
          'book_update': true,
          'event_at': saved.toIso8601String(),
        },
      ],
    );
    expect(
      socialProgressProjection([book], {}, includeActivity: false, now: now),
      isEmpty,
    );
    expect(
      socialProgressProjection(
        [book],
        {socialWorkKey(book)},
        includeActivity: true,
        now: now,
      ),
      isEmpty,
    );
  });

  test('sync cursor survives restart and acknowledges a lost response', () {
    final initial = const SocialSyncCursor().prepare(
      SocialSyncCursor.zero,
      'digest-a',
    );
    final restored = SocialSyncCursor.decode(initial.encode());
    expect(restored.pendingId, initial.pendingId);
    expect(
      restored.prepare(SocialSyncCursor.zero, 'digest-a').pendingId,
      initial.pendingId,
    );
    final acknowledged = restored.acknowledge(initial.pendingId!);
    expect(acknowledged.revision, initial.pendingId);
    expect(acknowledged.digest, 'digest-a');
    expect(acknowledged.pendingId, isNull);
  });

  test('changed offline snapshot uses a new request, not stale pending ID', () {
    final first = const SocialSyncCursor().prepare(
      SocialSyncCursor.zero,
      'digest-a',
    );
    final next = first.prepare(SocialSyncCursor.zero, 'digest-b');
    expect(next.pendingId, isNot(first.pendingId));
    expect(next.pendingDigest, 'digest-b');
    expect(next.acknowledge('unrelated').revision, SocialSyncCursor.zero);
    expect(SocialSyncCursor.decode('bad json').revision, SocialSyncCursor.zero);
  });
  test('local modification time changes only when library contents change', () {
    final first = MediaEntry(
      id: 'mal:1',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    final old = SocialLocalVersion.initial([first]);
    final now = DateTime.utc(2026, 12, 15, 10);
    expect(old.changed([first], now: now).modifiedAt, old.modifiedAt);
    final second = MediaEntry(
      id: 'mal:2',
      title: 'Other',
      kind: MediaKind.anime,
    );
    final newer = old.changed([first, second], now: now);
    expect(newer.modifiedAt, now);
    expect(
      newer.changed([
        first,
        second,
      ], now: now.add(const Duration(hours: 2))).modifiedAt,
      now,
    );
    expect(
      newer.changed([first], now: now.add(const Duration(hours: 1))).modifiedAt,
      now.add(const Duration(hours: 1)),
    );
  });
}

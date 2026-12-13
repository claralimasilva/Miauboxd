import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';
import 'package:miauboxd/releases.dart';
import 'package:miauboxd/main.dart';

void main() {
  test('catalog credentials require successful provider payload', () async {
    final client = MockClient((request) async {
      if (request.url.host == 'www.omdbapi.com') {
        return http.Response('{"Response":"False"}', 200);
      }
      if (request.url.host == 'api.rawg.io') {
        return http.Response('{"results":[]}', 200);
      }
      return http.Response('{"images":{}}', 200);
    });
    addTearDown(client.close);
    expect(await testCatalogKey(client, 'omdb', 'test'), isFalse);
    expect(await testCatalogKey(client, 'rawg', 'test'), isTrue);
    expect(await testCatalogKey(client, 'tmdb', 'test'), isTrue);
    expect(await testCatalogKey(client, 'tmdb', ''), isFalse);
  });

  test(
    'backup summary preserves episode feedback and optional credentials',
    () {
      final entry = MediaEntry(
        id: 'a',
        title: 'Anime',
        kind: MediaKind.anime,
        total: 12,
        progress: 1,
        rating: 4,
        review: 'Review',
        history: [ActivityRecord(DateTime(2026), 1, 'Assistido')],
        subRatings: {'episode:1': 5},
        subReviews: {'episode:1': 'Comment'},
        subEmotions: {'episode:1': 'happy'},
      );
      final raw = LibraryBackup.encode(
        [entry],
        credentials: {
          'igdb_client_id': 'test',
          'igdb_client_secret': 'secret',
          'igdb_access_token': 'temporary',
        },
      );
      final restored = LibraryBackup.decode(raw);
      final summary = LibraryBackup.summary(restored);
      expect(summary, (
        works: 1,
        activities: 1,
        ratings: 2,
        reviews: 2,
        reactions: 1,
      ));
      expect(LibraryBackup.decodeCredentials(raw), {
        'igdb_client_id': 'test',
        'igdb_client_secret': 'secret',
      });
      expect(
        LibraryBackup.decodeCredentials(LibraryBackup.encode([entry])),
        isEmpty,
      );
    },
  );

  test(
    'release scheduling ignores duplicates, muted, inactive and past episodes',
    () {
      final now = DateTime.utc(2026, 12, 13);
      final active = MediaEntry(
        id: 'a',
        title: 'Anime',
        kind: MediaKind.anime,
        status: MediaStatus.active,
      );
      final paused = MediaEntry(
        id: 'b',
        title: 'Series',
        kind: MediaKind.series,
        status: MediaStatus.paused,
      );
      EpisodeRelease release(String id, String episode, int hours) =>
          EpisodeRelease(
            entryId: id,
            title: id,
            episode: episode,
            at: now.add(Duration(hours: hours)),
            exactTime: true,
          );
      final rows = [
        release('a', 'E1', 1),
        release('a', 'E1', 2),
        release('a', 'E0', -1),
        release('b', 'E1', 3),
      ];
      final next = eligibleReleases(
        rows,
        [active, paused],
        now: now,
        enabled: true,
        muted: {},
      );
      expect(next.length, 1);
      expect(next.single.at, now.add(const Duration(hours: 2)));
      expect(
        eligibleReleases(rows, [active], now: now, enabled: true, muted: {'a'}),
        isEmpty,
      );
      expect(
        eligibleReleases(rows, [active], now: now, enabled: false, muted: {}),
        isEmpty,
      );
    },
  );

  test('sync date distinguishes never synchronized', () {
    expect(lastSyncLabel(null), 'Ainda não sincronizado');
    expect(
      lastSyncLabel(DateTime(2026, 12, 13, 9, 5).millisecondsSinceEpoch),
      'Última sincronização: 13/12/2026 09:05',
    );
  });
}

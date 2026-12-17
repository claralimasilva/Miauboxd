import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/artist_credit_fill.dart';
import 'package:miauboxd/artist_statistics.dart';
import 'package:miauboxd/library.dart';

const actor = ArtistCredit(
  id: 'tmdb:person:91',
  name: 'Actor',
  role: ArtistRole.actor,
);
MediaEntry film(int id, {MediaStatus status = MediaStatus.completed}) =>
    MediaEntry(
      id: 'tmdb:movie:$id',
      title: 'Film $id',
      kind: MediaKind.film,
      status: status,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'fills missing completed works in bounded batches without revisiting cached works',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final entries = [
        for (var i = 1; i <= 25; i++) film(i),
        film(99, status: MediaStatus.planned),
      ];
      await ArtistCreditIndex.remember(prefs, [
        (entries.first, [actor]),
      ]);
      var now = DateTime(2026, 12, 17, 12);
      final calls = <String>[];
      Future<int> run() => ArtistCreditFill.run(
        prefs: prefs,
        entries: entries,
        tmdb: 'key',
        active: () => true,
        clock: () => now,
        fetch: (e) async {
          calls.add(e.id);
          return [actor];
        },
      );
      expect(await run(), 5);
      expect(await run(), 0);
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(minutes: 2));
        expect(await run(), 5);
      }
      now = now.add(const Duration(minutes: 2));
      expect(await run(), 0);
      expect(calls.length, 20);
      expect(calls.toSet().length, 20);
      expect(calls, isNot(contains(entries.first.id)));
      expect(calls, isNot(contains(entries.last.id)));
      expect(
        ArtistStatistics.build(
          entries,
          await ArtistCreditIndex.read(prefs),
        ).covered,
        21,
      );
      now = DateTime(2026, 12, 18, 12);
      expect(await run(), 4);
      expect(
        ArtistStatistics.build(
          entries,
          await ArtistCreditIndex.read(prefs),
        ).covered,
        25,
      );
    },
  );

  test(
    'empty credits are not requested again immediately and failures pause the queue',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final entries = [film(1), film(2), film(3)];
      var now = DateTime(2026, 12, 17, 12);
      final calls = <String>[];
      expect(
        await ArtistCreditFill.run(
          prefs: prefs,
          entries: entries,
          tmdb: 'key',
          active: () => true,
          clock: () => now,
          fetch: (e) async {
            calls.add(e.id);
            if (e.id == entries.first.id) return [];
            throw StateError('offline');
          },
        ),
        2,
      );
      expect(
        ArtistCreditFill.nextAllowed(prefs, now: now),
        now.add(ArtistCreditFill.failurePause),
      );
      now = now.add(const Duration(minutes: 16));
      expect(
        await ArtistCreditFill.run(
          prefs: prefs,
          entries: entries,
          tmdb: 'key',
          active: () => true,
          clock: () => now,
          fetch: (e) async {
            calls.add(e.id);
            return [actor];
          },
        ),
        2,
      );
      expect(calls.where((id) => id == entries.first.id).length, 1);
      expect(calls.where((id) => id == entries[1].id).length, 2);
    },
  );

  test('leaving screen stops further lookups', () async {
    final prefs = await SharedPreferences.getInstance();
    var visible = true;
    var calls = 0;
    expect(
      await ArtistCreditFill.run(
        prefs: prefs,
        entries: [film(1), film(2)],
        tmdb: 'key',
        active: () => visible,
        fetch: (_) async {
          calls++;
          visible = false;
          return [actor];
        },
      ),
      1,
    );
    expect(calls, 1);
    expect(
      await ArtistCreditFill.run(
        prefs: prefs,
        entries: [film(2)],
        tmdb: 'key',
        active: () => false,
        fetch: (_) async {
          fail('should not call');
        },
      ),
      0,
    );
  });
}

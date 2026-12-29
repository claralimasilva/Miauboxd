import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/discover_hidden.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('three way merge preserves deletion and independent changes', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    MediaEntry e(String id, double rating) =>
        MediaEntry(id: id, title: id, kind: MediaKind.film, rating: rating);
    final base = cloudPayload([e('a', 1), e('b', 1)], prefs);
    final local = cloudPayload([e('b', 1)], prefs);
    final remote = cloudPayload([e('a', 1), e('b', 5)], prefs);
    final plan = CloudMergePlan(local, remote, base: base);
    expect(plan.conflicts, isEmpty);
    final result = validateCloudPayload(
      plan.resolve({}, remotePreferences: false),
    );
    expect(result.single.id, 'b');
    expect(result.single.rating, 5);
  });
  test('merge keeps distinct works and chooses conflicting version', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    MediaEntry entry(String id, double rating) =>
        MediaEntry(id: id, title: id, kind: MediaKind.film, rating: rating);
    final local = cloudPayload([entry('a', 1), entry('b', 2)], prefs);
    final remote = cloudPayload([entry('a', 5), entry('c', 3)], prefs);
    final plan = CloudMergePlan(local, remote);
    expect(plan.conflicts, ['a']);
    final result = validateCloudPayload(
      plan.resolve({'a'}, remotePreferences: false),
    );
    expect(result.length, 3);
    expect(result.firstWhere((e) => e.id == 'a').rating, 5);
  });

  test('a reward earned on two devices keeps the earliest date', () async {
    const key = 'miau_rewards_unlocked_v1';
    SharedPreferences.setMockInitialValues({key: '{"old":"2026-01-01"}'});
    final prefs = await SharedPreferences.getInstance();
    final base = cloudPayload([], prefs);
    Map<String, dynamic> earned(String at, [String other = '']) => {
      ...base,
      'preferences': {key: '{"old":"2026-01-01","first":"$at"$other}'},
    };
    final early = earned('2026-12-20T10:00:00.000Z');
    // Sorts first as text, but it is 11:30 UTC.
    final late = earned(
      '2026-12-20T08:30:00.000-03:00',
      ',"second":"2026-12-21"',
    );
    for (final (local, remote, common) in [
      (early, late, base),
      (late, early, base),
      (early, late, null),
    ]) {
      final plan = CloudMergePlan(local, remote, base: common);
      expect(plan.conflicts, isEmpty);
      final merged = plan.resolve({}, remotePreferences: false);
      expect(jsonDecode((merged['preferences'] as Map)[key] as String), {
        'old': '2026-01-01',
        'first': '2026-12-20T10:00:00.000Z',
        'second': '2026-12-21',
      });
    }
  });

  group('fields of the same work', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    Map<String, dynamic> payload(
      MediaEntry work, [
      void Function(Map<String, dynamic> row)? change,
    ]) {
      final result = jsonDecode(
        jsonEncode(cloudPayload([work], prefs)),
      ) as Map<String, dynamic>;
      change?.call(((result['library'] as Map)['entries'] as List).single);
      return result;
    }

    MediaEntry copy(MediaEntry work, void Function(MediaEntry) change) {
      final next = MediaEntry.fromJson(work.toJson());
      change(next);
      return next;
    }

    MediaEntry merged(CloudMergePlan plan, [Set<String> remote = const {}]) =>
        validateCloudPayload(plan.resolve(remote, remotePreferences: false))
            .single;

    CloudMergePlan merge(
      MediaEntry base,
      MediaEntry local,
      MediaEntry remote,
    ) => CloudMergePlan(payload(local), payload(remote), base: payload(base));

    final series = MediaEntry(
      id: 's',
      title: 'Série',
      kind: MediaKind.series,
      total: 10,
      progress: 2,
      status: MediaStatus.active,
      review: 'texto',
      subRatings: {'episode:1': 3},
      history: [
        ActivityRecord(DateTime.utc(2026, 1, 1, 12), 1, 'Episódio 1 assistido'),
      ],
    );

    test('a legacy replica cannot inherit an incarnation by catalog ID', () {
      final original = MediaEntry(
        id: 'comic:1',
        title: 'Synthetic comic',
        kind: MediaKind.book,
      )..ensureIncarnationId();
      final local = copy(original, (e) => e.rating = 4);
      final remote = MediaEntry.fromJson(
        original.toJson()..remove(incarnationIdKey),
      )..favorite = true;

      final result = merged(merge(original, local, remote));
      expect(result.incarnationId, isNull);
      expect(result.rating, 4);
      expect(result.favorite, isTrue);

      final sameRecord = copy(original, (e) => e.favorite = true);
      expect(
        merged(merge(original, local, sameRecord)).incarnationId,
        original.incarnationId,
      );
    });

    test('independent edits become one work', () {
      final result = merge(
        series,
        copy(series, (e) {
          e.rating = 4;
          e.subRatings['episode:1'] = 5;
        }),
        copy(series, (e) {
          e.favorite = true;
          e.subRatings['episode:2'] = 2;
          e.setEpisodeWatched(3, true, at: DateTime.utc(2026, 1, 2));
        }),
      );
      expect(result.conflicts, isEmpty);
      final work = merged(result);
      expect(work.rating, 4);
      expect(work.favorite, isTrue);
      expect(work.subRatings, {'episode:1': 5, 'episode:2': 2});
      expect(work.progress, 3);
      expect(work.history, hasLength(2));
    });

    test('progress stays whole and the choice is readable', () {
      final plan = merge(
        series,
        copy(series, (e) {
          e.setEpisodeWatched(3, true);
          e.rating = 4;
        }),
        copy(series, (e) {
          e.setEpisodeWatched(5, true);
          e.favorite = true;
        }),
      );
      expect(plan.conflicts, ['s']);
      expect(plan.label('s'), 'Obra: Série (progresso)');
      for (final remote in [false, true]) {
        final work = merged(plan, {if (remote) 's'});
        expect(work.watchedEpisodes, {1, 2, remote ? 5 : 3});
        expect(work.progress, 3);
        // What nobody disputed comes from both sides.
        expect(work.rating, 4);
        expect(work.favorite, isTrue);
      }
    });

    test('deleting a work edited elsewhere is still a choice', () {
      final gone = payload(series);
      ((gone['library'] as Map)['entries'] as List).clear();
      final plan = CloudMergePlan(
        payload(copy(series, (e) => e.rating = 4)),
        gone,
        base: payload(series),
      );
      expect(plan.conflicts, ['s']);
      expect(plan.label('s'), 'Obra: Série (excluído na nuvem)');
      expect(merged(plan).rating, 4);
      expect(
        validateCloudPayload(plan.resolve({'s'}, remotePreferences: false)),
        isEmpty,
      );
    });

    test('correcting the date of a record does not duplicate it', () {
      ActivityRecord at(int day, {int? minutes}) => ActivityRecord(
        DateTime.utc(2026, 1, day, 12),
        1,
        'Episódio 1 assistido',
        minutes: minutes,
      );
      final work = merged(
        merge(
          series,
          copy(series, (e) => e.history[0] = at(5)),
          copy(series, (e) => e.history.add(at(3))),
        ),
      );
      expect(work.history.map((e) => e.at.day), [3, 5]);
      expect(
        merged(
          merge(
            series,
            copy(series, (e) => e.history[0] = at(5)),
            copy(series, (e) => e.rating = 2),
          ),
        ).history.single.at.day,
        5,
      );
    });

    test('a record cut to milliseconds by a browser is the same record', () {
      final precise = copy(series, (e) {
        e.history[0] = ActivityRecord(
          DateTime.utc(2026, 1, 1, 12, 0, 0, 5, 77),
          1,
          'Episódio 1 assistido',
        );
      });
      final plan = merge(
        precise,
        copy(precise, (e) {
          final old = e.history[0];
          e.history[0] = ActivityRecord(
            old.at,
            old.episode,
            old.label,
            minutes: 40,
          );
        }),
        copy(precise, (e) {
          final old = e.history[0];
          e.history[0] = ActivityRecord(
            DateTime.fromMillisecondsSinceEpoch(
              old.at.millisecondsSinceEpoch,
              isUtc: true,
            ),
            old.episode,
            old.label,
          );
        }),
      );
      expect(plan.conflicts, isEmpty);
      expect(merged(plan).history.single.minutes, 40);
    });

    test('platform readings use the newer one without a conflict', () {
      final game = MediaEntry(
        id: 'g',
        title: 'Jogo',
        kind: MediaKind.game,
        steamAppId: 10,
        steamMinutes: 100,
        steamUnlocked: 1,
        steamAchievements: 10,
      );
      MediaEntry at(int minutes, int unlocked) => copy(game, (e) {
        e.steamMinutes = minutes;
        e.steamUnlocked = unlocked;
      });
      for (final swap in [false, true]) {
        final a = at(130, 2), b = at(160, 4);
        final plan = swap ? merge(game, b, a) : merge(game, a, b);
        expect(plan.conflicts, isEmpty);
        expect(merged(plan).steamMinutes, 160);
        expect(merged(plan).steamUnlocked, 4);
      }
    });

    test('a combination that is not valid asks for a choice', () {
      final game = MediaEntry(id: 'g', title: 'Jogo', kind: MediaKind.game);
      final plan = CloudMergePlan(
        payload(copy(game, (e) => e.steamAppId = 10)),
        payload(game, (row) => row['kind'] = 'film'),
        base: payload(game),
      );
      expect(plan.conflicts, ['g']);
      expect(merged(plan).steamAppId, 10);
      expect(merged(plan, {'g'}).kind, MediaKind.film);
    });

    group('fields left out when empty', () {
      final work = MediaEntry(
        id: 'g',
        title: 'Jogo',
        kind: MediaKind.game,
        review: 'texto',
        privateReview: true,
        gameStoryPercent: 40,
        reminder: WorkReminder(hour: 9, minute: 0, weekdays: [1]),
      );
      const fields = ['privateReview', 'gameStoryPercent', 'reminder'];

      test('an app that does not know them does not clear them', () {
        final plan = CloudMergePlan(
          payload(work),
          payload(work, (row) {
            fields.forEach(row.remove);
            row['rating'] = 3;
          }),
          base: payload(work),
        );
        final result = merged(plan);
        expect(result.rating, 3);
        expect(result.privateReview, isTrue);
        expect(result.gameStoryPercent, 40);
        expect(result.reminder, isNotNull);
      });

      test('an app that names them clears them', () {
        final plan = CloudMergePlan(
          payload(work),
          cloudSnapshot(payload(work, (row) => fields.forEach(row.remove))),
          base: payload(work),
        );
        final result = merged(plan);
        expect(result.privateReview, isFalse);
        expect(result.gameStoryPercent, isNull);
        expect(result.reminder, isNull);
      });

      test('clearing them here wins over an older app', () {
        final plan = CloudMergePlan(
          payload(copy(work, (e) => e.gameStoryPercent = null)),
          payload(work, fields.forEachRemove),
          base: payload(work),
        );
        expect(merged(plan).gameStoryPercent, isNull);
        expect(merged(plan).privateReview, isTrue);
      });
    });

    test('what a device put back after an older app is not a removal', () {
      final public = copy(series, (e) => e.privateReview = false);
      final mine = copy(series, (e) => e.privateReview = true);
      // Revision 7 came from an app that does not know the private mark. Another device
      // that never saw it then wrote revision 8.
      final stripped = CloudSnapshot(7, payload(public));
      final next = payload(copy(public, (e) => e.rating = 3));
      final sent = cloudSnapshot({
        ...next,
        cloudRebuiltKey: cloudRebuilt(next, stripped),
      });
      MediaEntry at(int revision) => merged(
        CloudMergePlan(
          payload(mine),
          sent,
          base: payload(mine),
          baseRevision: revision,
        ),
      );
      expect(at(6).privateReview, isTrue);
      expect(at(6).rating, 3);
      // Synced after that, the missing mark is a real change.
      expect(at(8).privateReview, isFalse);
      // Later uploads keep the information.
      expect(cloudRebuilt(next, CloudSnapshot(9, sent))['privateReview'], 7);
    });

    test('a hidden work is not lost when the list is put back', () {
      Map<String, dynamic> hidden(List<int>? ids) => {
        ...payload(series),
        'preferences': {
          if (ids != null)
            discoverHiddenKey: jsonEncode([
              for (final id in ids)
                HiddenDiscoverWork.fromEntry(
                  MediaEntry(
                    id: 'tmdb:movie:$id',
                    title: 'Filme $id',
                    kind: MediaKind.film,
                  ),
                ).toJson(),
            ]),
        },
      };
      // An older app dropped the list in revision 7; a device that had only
      // the first work put it back.
      final next = hidden([1]);
      final sent = {
        ...next,
        cloudRebuiltKey: cloudRebuilt(next, CloudSnapshot(7, hidden(null))),
      };
      int left(int revision) {
        final merged = CloudMergePlan(
          hidden([1, 2]),
          sent,
          base: hidden([1, 2]),
          baseRevision: revision,
        ).resolve({}, remotePreferences: false);
        final raw = (merged['preferences'] as Map)[discoverHiddenKey];
        return (jsonDecode(raw as String) as List).length;
      }

      expect(left(6), 2);
      expect(left(8), 1);
    });

    test('a text written as private is never published by the other side', () {
      final hidden = copy(series, (e) {
        e.privateReview = true;
        e.subReviews['episode:1'] = 'original';
        e.privateEpisodeReviews.add(1);
      });
      final published = copy(hidden, (e) {
        e.privateReview = false;
        e.privateEpisodeReviews.remove(1);
      });
      final rewritten = copy(hidden, (e) {
        e.review = 'segredo';
        e.subReviews['episode:1'] = 'segredo';
      });
      for (final (local, remote) in [
        (published, rewritten),
        (rewritten, published),
      ]) {
        final work = merged(
          CloudMergePlan(
            payload(local),
            cloudSnapshot(payload(remote)),
            base: payload(hidden),
          ),
        );
        expect(work.review, 'segredo');
        expect(work.privateReview, isTrue);
        expect(work.privateEpisodeReviews, {1});
      }
      // Publishing the same text still works.
      final rated = copy(hidden, (e) => e.rating = 5);
      final work = merged(
        CloudMergePlan(
          payload(rated),
          cloudSnapshot(payload(published)),
          base: payload(hidden),
        ),
      );
      expect(work.privateReview, isFalse);
      expect(work.privateEpisodeReviews, isEmpty);
    });
  });
}

extension on List<String> {
  void forEachRemove(Map<String, dynamic> row) => forEach(row.remove);
}

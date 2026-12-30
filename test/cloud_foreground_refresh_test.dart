import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_foreground_refresh.dart';

void main() {
  test(
    'ordinary writes cannot postpone a pending foreground revision check',
    () {
      final priority = CloudBackupSchedulePriority();
      expect(
        priority.shouldSchedule(
          revisionCheckFirst: true,
          timerActive: true,
          delay: Duration.zero,
        ),
        isTrue,
      );
      expect(priority.revisionFirst, isTrue);
      expect(
        priority.shouldSchedule(
          revisionCheckFirst: false,
          timerActive: true,
          delay: const Duration(seconds: 3),
        ),
        isFalse,
      );
      // Existing busy/modal retry retains the revision-first intent.
      expect(
        priority.shouldSchedule(
          revisionCheckFirst: priority.revisionFirst,
          timerActive: false,
          delay: const Duration(seconds: 5),
        ),
        isTrue,
      );
      // Closing a route can accelerate the pending check.
      expect(
        priority.shouldSchedule(
          revisionCheckFirst: false,
          timerActive: true,
          delay: Duration.zero,
        ),
        isTrue,
      );
      expect(priority.consume(), isTrue);
      expect(priority.revisionFirst, isFalse);
      expect(priority.consume(), isFalse);
    },
  );

  test(
    'save during a foreground read preserves a revision-first follow-up',
    () {
      final priority = CloudBackupSchedulePriority();
      priority.preferRevision();
      expect(
        priority.shouldSchedule(
          revisionCheckFirst: false,
          timerActive: false,
          delay: const Duration(seconds: 3),
        ),
        isTrue,
      );
      expect(priority.consume(), isTrue);
    },
  );

  test(
    'one foreground request precedes game writes and coalesces duplicates',
    () async {
      final foreground = ForegroundCloudRefresh();
      final check = Completer<void>();
      final calls = <String>[];
      Future<void> request() => foreground.request(
        key: (1, 1),
        current: () => true,
        canCheck: () => true,
        check: () async {
          calls.add('revision');
          await check.future;
        },
        defer: () => calls.add('defer'),
        startIntegrations: () => calls.add('games'),
      );

      final first = request();
      final duplicate = request();
      expect(calls, ['revision']);
      check.complete();
      await Future.wait([first, duplicate]);
      await request();
      expect(calls, ['revision', 'games']);
    },
  );

  test(
    'blocked editor and backoff defer without adding a network check',
    () async {
      final foreground = ForegroundCloudRefresh();
      final calls = <String>[];
      var eligible = false;
      Future<void> request(int epoch) => foreground.request(
        key: (epoch, 1),
        current: () => true,
        canCheck: () => eligible,
        check: () async => calls.add('revision'),
        defer: () => calls.add('defer-to-existing-scheduler'),
        startIntegrations: () => calls.add('games'),
      );

      await request(1);
      await request(1);
      expect(calls, ['defer-to-existing-scheduler', 'games']);
      eligible = true;
      await request(2);
      expect(calls, [
        'defer-to-existing-scheduler',
        'games',
        'revision',
        'games',
      ]);
    },
  );

  test(
    'new lifecycle/account generation replaces stale pending refresh',
    () async {
      final foreground = ForegroundCloudRefresh();
      final firstCheck = Completer<void>();
      final calls = <String>[];
      var owner = 1;
      var epoch = 1;
      Future<void> request(int expectedEpoch, int expectedOwner) =>
          foreground.request(
            key: (expectedEpoch, expectedOwner),
            current: () => owner == expectedOwner && epoch == expectedEpoch,
            canCheck: () => true,
            check: () async {
              calls.add('revision:$expectedEpoch/$expectedOwner');
              if (expectedEpoch == 1) await firstCheck.future;
            },
            defer: () => calls.add('defer'),
            startIntegrations: () =>
                calls.add('games:$expectedEpoch/$expectedOwner'),
          );

      final first = request(1, 1);
      epoch = 2;
      final obsolete = request(2, 1);
      epoch = 3;
      owner = 2;
      final latest = request(3, 2);
      expect(calls, ['revision:1/1']);
      firstCheck.complete();
      await Future.wait([first, obsolete, latest]);
      expect(calls, ['revision:1/1', 'revision:3/2', 'games:3/2']);
    },
  );

  test(
    'failure allows games but never retries within the same generation',
    () async {
      final foreground = ForegroundCloudRefresh();
      final calls = <String>[];
      Future<void> request() => foreground.request(
        key: (1, 1),
        current: () => true,
        canCheck: () => true,
        check: () async {
          calls.add('revision');
          throw StateError('offline fixture');
        },
        defer: () => calls.add('defer'),
        startIntegrations: () => calls.add('games'),
      );
      await request();
      await request();
      expect(calls, ['revision', 'games']);
    },
  );
}

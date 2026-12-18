// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/release_inbox.dart';
import 'package:miauboxd/releases.dart';
import 'package:miauboxd/social_notifications_page.dart';

void main() {
  final now = DateTime(2026, 12, 17, 12);
  final entry = MediaEntry(
    id: 'mal:1',
    title: 'Anime',
    kind: MediaKind.anime,
    status: MediaStatus.active,
  );
  final next = EpisodeRelease(
    entryId: entry.id,
    title: entry.title,
    episode: 'Episódio 2',
    at: now.add(const Duration(hours: 1)),
    exactTime: true,
  );
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    entry.status = MediaStatus.active;
  });

  test(
    'known future release survives restart and appears once when due',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final first = ReleaseInbox(prefs);
      await first.reconcile(
        [next],
        [entry],
        now: now,
        enabled: true,
        muted: {},
      );
      expect(first.notices, isEmpty);
      first.dispose();

      final second = ReleaseInbox(prefs);
      final later = now.add(const Duration(days: 3));
      // Calendar provider can already have advanced to another episode.
      await second.reconcile([], [entry], now: later, enabled: true, muted: {});
      expect(second.notices.single.release.key, next.key);
      expect(second.unread, isTrue);
      await second.mark(second.notices.single.id, expectedScope: second.scope);
      await second.reconcile(
        [next],
        [entry],
        now: later,
        enabled: true,
        muted: {},
      );
      expect(second.notices, hasLength(1));
      expect(second.unread, isFalse);
      second.dispose();

      final third = ReleaseInbox(prefs);
      expect(third.notices.single.seen, isTrue);
      await third.reconcile(
        [],
        [entry],
        now: later.add(const Duration(days: 31)),
        enabled: true,
        muted: {},
      );
      expect(third.notices, isEmpty);
      third.dispose();
    },
  );

  test(
    'history is not replayed and mute or status cancels pending notices',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final inbox = ReleaseInbox(prefs);
      final later = now.add(const Duration(hours: 2));
      await inbox.reconcile(
        [next],
        [entry],
        now: later,
        enabled: true,
        muted: {},
      );
      expect(inbox.notices, isEmpty);
      await inbox.reconcile(
        [next],
        [entry],
        now: now,
        enabled: true,
        muted: {},
      );
      await inbox.reconcile(
        [next],
        [entry],
        now: now,
        enabled: true,
        muted: {entry.id},
      );
      await inbox.reconcile(
        [next],
        [entry],
        now: later,
        enabled: true,
        muted: {},
      );
      expect(inbox.notices, isEmpty);
      await inbox.reconcile(
        [next],
        [entry],
        now: now,
        enabled: true,
        muted: {},
      );
      entry.status = MediaStatus.completed;
      await inbox.reconcile(
        [next],
        [entry],
        now: later,
        enabled: true,
        muted: {},
      );
      expect(inbox.notices, isEmpty);
      inbox.dispose();
    },
  );

  test(
    'rescheduling, disabled notifications and account switch do not replay data',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final inbox = ReleaseInbox(prefs);
      final postponed = EpisodeRelease(
        entryId: entry.id,
        title: entry.title,
        episode: next.episode,
        at: next.at.add(const Duration(days: 1)),
        exactTime: true,
      );
      await inbox.reconcile(
        [next],
        [entry],
        now: now,
        enabled: true,
        muted: {},
      );
      await inbox.reconcile(
        [postponed],
        [entry],
        now: now.add(const Duration(hours: 2)),
        enabled: true,
        muted: {},
      );
      expect(inbox.notices, isEmpty);
      await inbox.reconcile(
        [postponed],
        [entry],
        now: postponed.at,
        enabled: true,
        muted: {},
      );
      expect(inbox.unread, isTrue);
      await prefs.setString(cloudLocalOwnerKey, 'other-account');
      expect(inbox.notices, isEmpty);
      await inbox.reconcile(
        [postponed],
        [entry],
        now: postponed.at,
        enabled: true,
        muted: {},
      );
      expect(inbox.notices, isEmpty);
      await inbox.reconcile(
        [postponed],
        [entry],
        now: now,
        enabled: true,
        muted: {},
      );
      await inbox.reconcile(
        [postponed],
        [entry],
        now: postponed.at,
        enabled: false,
        muted: {},
      );
      expect(inbox.notices, isEmpty);
      await inbox.clear();
      expect(prefs.containsKey(ReleaseInbox.storageKey), isFalse);
      inbox.dispose();
    },
  );

  testWidgets('future premieres appear without creating unread notices', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final inbox = ReleaseInbox(prefs);
    final today = DateTime.now();
    final future = EpisodeRelease(
      entryId: entry.id,
      title: entry.title,
      episode: 'Episódio 100',
      at: today.add(const Duration(days: 16)),
      exactTime: false,
    );
    await inbox.reconcile(
      [future],
      [entry],
      now: today,
      enabled: false,
      muted: {entry.id},
    );
    expect(inbox.upcoming(now: today), [future]);
    expect(inbox.notices, isEmpty);
    expect(inbox.unread, isFalse);
    String? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: SocialNotificationsPage(
          user: null,
          releaseInbox: inbox,
          onOpenRelease: (id) async {
            opened = id;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Próximos lançamentos'), findsOneWidget);
    expect(find.text(entry.title), findsOneWidget);
    await tester.tap(find.text(entry.title));
    await tester.pumpAndSettle();
    expect(opened, entry.id);
    expect(inbox.unread, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await prefs.setString(cloudLocalOwnerKey, 'another-user');
    expect(inbox.upcoming(now: today), isEmpty);
    inbox.dispose();
  });

  testWidgets(
    'offline bell opens releases, marks read and opens the local work',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final inbox = ReleaseInbox(prefs);
      await inbox.reconcile(
        [next],
        [entry],
        now: now,
        enabled: true,
        muted: {},
      );
      await inbox.reconcile(
        [next],
        [entry],
        now: next.at,
        enabled: true,
        muted: {},
      );
      String? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SocialInboxButton(
              user: null,
              releaseInbox: inbox,
              onOpenRelease: (id) async {
                opened = id;
              },
            ),
          ),
        ),
      );
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);
      await tester.tap(find.byTooltip('Notificações'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SegmentedButton<bool>),
          matching: find.text('Lançamentos'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
            .selected,
        {false},
      );
      expect(find.text(entry.title), findsOneWidget);
      expect(find.text('Comunidade'), findsOneWidget);
      await tester.tap(find.text(entry.title));
      await tester.pumpAndSettle();
      expect(opened, entry.id);
      expect(inbox.unread, isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      inbox.dispose();
    },
  );
}

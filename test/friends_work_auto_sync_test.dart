import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/friends_work.dart';
import 'package:miauboxd/friends_work_auto_sync.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';

MediaEntry book(int percent, {String id = 'local', bool fanfic = false}) =>
    MediaEntry(
      id: id,
      title: 'Matilda',
      kind: MediaKind.book,
      bookIsbn: '9780140328721',
      bookPercent: percent,
      bookFanfic: fanfic,
    );

const _key = 'book:isbn:9780140328721';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(
    () => SharedPreferences.setMockInitialValues({cloudLocalOwnerKey: 'me'}),
  );

  void enqueue(
    FriendsWorkAutoSync sync,
    MediaEntry before,
    MediaEntry after, {
    Iterable<MediaEntry>? library,
    String owner = 'me',
  }) => sync.enqueue(
    owner: owner,
    revision: MiauCloud.localAccountRevision.value,
    before: before,
    after: after,
    library: library ?? [after],
  );

  test(
    'opt-in is local to account and group, known updates coalesce',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final sent = <(String, int?)>[];
      final sync = FriendsWorkAutoSync(
        prefs,
        send: (owner, group, _, progress, allowed) async {
          expect(allowed(), isTrue);
          sent.add((group, progress.percent));
          return true;
        },
      );
      addTearDown(sync.dispose);
      enqueue(sync, book(1), book(2));
      await sync.flush();
      expect(sent, isEmpty);
      expect(
        await sync.setEnabled('other', 'group', _key, 'generation', true),
        isFalse,
      );
      expect(
        await sync.setEnabled('me', 'group', _key, 'generation', true),
        isTrue,
      );
      enqueue(sync, book(2), book(3));
      enqueue(sync, book(3), book(4));
      await sync.flush();
      enqueue(sync, book(4), book(4));
      await sync.flush();
      expect(sent, [('group', 4)]);
    },
  );

  test(
    'ambiguous aliases and a work made private drop the queued progress',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final sync = FriendsWorkAutoSync(
        prefs,
        send: (_, _, _, _, _) async {
          fail('Private or ambiguous progress must not be sent');
        },
      );
      addTearDown(sync.dispose);
      await sync.setEnabled('me', 'group', _key, 'generation', true);
      enqueue(sync, book(1), book(2));
      enqueue(
        sync,
        book(2),
        book(3),
        library: [
          book(3),
          book(1, id: 'duplicate'),
        ],
      );
      await sync.flush();
      enqueue(sync, book(2), book(3));
      enqueue(sync, book(3), book(3, fanfic: true));
      await sync.flush();
    },
  );

  test(
    'revoking during authentication and changing account cancel sends',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final waiting = Completer<bool Function()>();
      final resume = Completer<void>();
      var sent = 0;
      final sync = FriendsWorkAutoSync(
        prefs,
        send: (_, _, _, _, allowed) async {
          waiting.complete(allowed);
          await resume.future;
          if (!allowed()) return false;
          sent++;
          return true;
        },
      );
      addTearDown(sync.dispose);
      await sync.setEnabled('me', 'group', _key, 'generation', true);
      enqueue(sync, book(1), book(2));
      final flushing = sync.flush();
      final allowed = await waiting.future;
      await sync.setEnabled('me', 'group', _key, 'generation', false);
      expect(allowed(), isFalse);
      resume.complete();
      await flushing;
      await sync.setEnabled('me', 'group', _key, 'generation', true);
      enqueue(sync, book(2), book(3));
      MiauCloud.localAccountRevision.value++;
      await sync.flush();
      expect(sent, 0);
    },
  );

  test('old generation never authorizes a reinvited membership', () async {
    final prefs = await SharedPreferences.getInstance();
    const group = 'same-group';
    var newGeneration = 'first';
    final sent = <String>[];
    final sync = FriendsWorkAutoSync(
      prefs,
      send: (_, _, generation, _, allowed) async {
        if (generation != newGeneration || !allowed()) return false;
        sent.add(generation);
        return true;
      },
    );
    addTearDown(sync.dispose);
    await sync.setEnabled('me', group, _key, 'first', true);
    newGeneration = 'second';
    expect(sync.enabled('me', group, _key, newGeneration), isFalse);
    enqueue(sync, book(1), book(2));
    await sync.flush();
    expect(sent, isEmpty);
    await sync.setEnabled('me', group, _key, newGeneration, true);
    expect(sync.enabled('me', group, _key, 'first'), isFalse);
    enqueue(sync, book(2), book(3));
    await sync.flush();
    expect(sent, ['second']);
  });

  test('offline failure is retried in memory only when resumed', () async {
    final prefs = await SharedPreferences.getInstance();
    var attempts = 0;
    final sync = FriendsWorkAutoSync(
      prefs,
      send: (_, _, _, progress, _) async {
        if (++attempts == 1) throw TimeoutException('offline');
        expect(progress.percent, 2);
        return true;
      },
    );
    addTearDown(sync.dispose);
    await sync.setEnabled('me', 'group', _key, 'generation', true);
    enqueue(sync, book(1), book(2));
    await sync.flush();
    await sync.flush();
    expect(attempts, 1);
    sync.retryAfterResume();
    await sync.flush();
    expect(attempts, 2);
    expect(prefs.getKeys(), {
      cloudLocalOwnerKey,
      'miauboxd_friends_work_auto_v1:me',
    });
  });
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_connections.dart';
import 'package:miauboxd/social_notifications_page.dart';
import 'package:miauboxd/social_notifications.dart';
import 'package:miauboxd/social_remote_library.dart';

void main() {
  test('reuses unread state only for the same account', () {
    final cache = SocialInboxBadgeCache();
    expect(cache.read('alice'), isNull);
    cache.store('alice', SocialConnections.revision, true);
    expect(cache.read('alice'), isTrue);
    expect(cache.read('bob'), isNull);
    expect(cache.read('alice'), isNull);
  });

  test('invalidates on connection changes and explicit reset', () {
    final cache = SocialInboxBadgeCache();
    final revision = SocialConnections.revision;
    addTearDown(() => SocialConnections.revision = revision);
    cache.store('alice', revision, false);
    expect(cache.read('alice'), isFalse);
    SocialConnections.revision++;
    expect(cache.read('alice'), isNull);
    cache.store('alice', revision, true);
    expect(cache.read('alice'), isNull);
    cache.store('alice', SocialConnections.revision, true);
    cache.clear();
    expect(cache.read('alice'), isNull);
  });

  test(
    'concurrent badge reads share one request and reuse its result',
    () async {
      final cache = SocialInboxBadgeCache();
      final response = Completer<bool>();
      var calls = 0;
      Future<bool> load() {
        calls++;
        return response.future;
      }

      final first = cache.resolve('alice', load);
      final second = cache.resolve('alice', load);
      expect(calls, 1);
      response.complete(true);
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(await cache.resolve('alice', load), isTrue);
      expect(calls, 1);
      expect(
        await cache.resolve('alice', () async => false, force: true),
        isFalse,
      );
    },
  );

  test('account reset cannot repopulate a cache from an old request', () async {
    final cache = SocialInboxBadgeCache();
    final response = Completer<bool>();
    final pending = cache.resolve('alice', () => response.future);
    cache.clear();
    response.complete(true);
    await pending;
    expect(cache.read('alice'), isNull);
  });

  test('feed and inbox positions are account scoped and resettable', () {
    final feed = SocialFeedCache();
    final inbox = SocialInboxBadgeCache();
    feed.savePosition('alice', false, 100);
    inbox.savePosition('alice', 80);
    expect(feed.position('alice', false), 100);
    expect(feed.position('alice', true), 0);
    expect(inbox.position('alice'), 80);
    expect(feed.position('bob', false), 0);
    expect(inbox.position('bob'), 0);
    feed.store('alice', true, [], 0);
    expect(feed.read('alice', true)?.$2, 0);
    feed.clear();
    inbox.clear();
    expect(feed.read('alice', true), isNull);
    expect(inbox.position('alice'), 0);
  });

  test('marking a notice read preserves its other fields', () {
    final notice = SocialNotice(
      id: '1',
      actor: '2',
      username: 'miau',
      avatar: 0,
      kind: 4,
      seen: false,
      at: DateTime.utc(2026, 12, 17),
      review: '3',
      reply: '4',
    );
    final read = notice.asSeen();
    expect(notice.seen, isFalse);
    expect(read.seen, isTrue);
    expect(read.id, notice.id);
    expect(read.reply, notice.reply);
    expect(read.review, notice.review);
    expect(read.at, notice.at);
    expect(read.asSeen(), same(read));
  });
}

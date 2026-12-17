import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_connections.dart';
import 'package:miauboxd/social_notifications_page.dart';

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
}

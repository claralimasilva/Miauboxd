import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_connections.dart';
import 'package:miauboxd/social_notifications.dart';
import 'package:miauboxd/social_notifications_page.dart';
import 'package:miauboxd/android_social_push.dart';

void main() {
  test(
    'inbox snapshot is account scoped, copied and invalidated on mutation',
    () {
      final cache = SocialInboxBadgeCache();
      const status = SocialInboxStatus(socialEnabled: true, unread: true);
      final rows = [
        SocialNotice(
          id: 'n',
          actor: 'a',
          username: 'miau',
          avatar: 0,
          kind: 1,
          seen: false,
          at: DateTime(2026, 12, 17),
        ),
      ];
      cache.storeInbox('owner', SocialConnections.revision, status, rows, {
        'a': true,
      });
      final snapshot = cache.readInbox('owner')!;
      expect(snapshot.$2.single.id, 'n');
      snapshot.$2.clear();
      snapshot.$3.clear();
      expect(cache.readInbox('owner')!.$2.single.id, 'n');
      expect(cache.readInbox('owner')!.$3['a'], isTrue);
      cache.invalidateInbox();
      expect(cache.readInbox('owner'), isNull);
      cache.storeInbox('owner', SocialConnections.revision, status, rows, {});
      expect(cache.readInbox('other'), isNull);
      expect(cache.readInbox('owner'), isNull);
      cache.storeInbox('owner', SocialConnections.revision, status, rows, {});
      cache.clear();
      expect(cache.readInbox('owner'), isNull);
    },
  );

  test('notification prompt decisions are account-specific', () {
    expect(
      AndroidSocialPush.promptDecisionKey('a'),
      isNot(AndroidSocialPush.promptDecisionKey('b')),
    );
  });
}

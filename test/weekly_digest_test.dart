import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/social_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': 'owner'},
        'access_token': 'access',
        'refresh_token': 'refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
  });

  test(
    'one inbox request includes weekly unread without fetching feed',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.path, '/rest/v1/rpc/miauboxd_inbox_status');
        expect(request.method, 'POST');
        expect(jsonDecode(request.body)['p_offset'], isA<int>());
        return http.Response(
          jsonEncode({
            'social_enabled': false,
            'weekly_enabled': true,
            'unread': true,
            'digest': {
              'id': 'notice',
              'at': '2026-12-17T13:00:00Z',
              'seen': false,
            },
          }),
          200,
        );
      });
      addTearDown(client.close);
      final status = await SocialNotifications(MiauCloud(client))
          .inboxStatus('owner');
      expect(status.weeklyEnabled, isTrue);
      expect(status.socialEnabled, isFalse);
      expect(status.unread, isTrue);
      expect(status.digest?.id, 'notice');
      expect(status.digest?.seen, isFalse);
      expect(calls, 1);
    },
  );

  test(
    'legacy post unread does not create a badge or consume list pages',
    () async {
      var unreadCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('miauboxd_inbox_status')) {
          return http.Response(
            '{"social_enabled":true,"unread":true,"digest":null}',
            200,
          );
        }
        expect(request.url.queryParameters['post_id'], 'is.null');
        if (request.url.queryParameters['seen'] == 'eq.false') unreadCalls++;
        return http.Response('[]', 200);
      });
      addTearDown(client.close);
      final service = SocialNotifications(MiauCloud(client));
      expect((await service.inboxStatus('owner')).unread, isFalse);
      expect(unreadCalls, 1);
      expect(await service.list('owner', offset: 20), isEmpty);
      expect(
        await service.visiblePushEvent(
          'owner',
          'notice:00000000-0000-4000-8000-000000000001',
        ),
        isFalse,
      );
      expect(await service.visiblePushEvent('owner', 'like:123456'), isFalse);
    },
  );

  test('weekly opt-out and read use account scoped RPCs', () async {
    final calls = <String>[];
    final client = MockClient((request) async {
      calls.add(request.url.path.split('/').last);
      final body = jsonDecode(request.body) as Map;
      if (calls.length == 1) {
        expect(body['p_enabled'], isFalse);
        expect(body['p_offset'], isA<int>());
      } else {
        expect(body['p_id'], 'notice');
      }
      return http.Response('', 204);
    });
    addTearDown(client.close);
    final service = SocialNotifications(MiauCloud(client));
    await service.setWeekly('owner', false);
    await service.markDigest('owner', id: 'notice');
    expect(calls, [
      'miauboxd_weekly_digest_preference',
      'miauboxd_weekly_digest_read',
    ]);
  });
}

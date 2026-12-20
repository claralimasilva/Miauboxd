import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/social_connections_page.dart';
import 'package:miauboxd/social_notifications.dart';

void main() {
  testWidgets('only accepted friends are listed; requests use exact IDs', (
    tester,
  ) async {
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
    var pending = true;
    var friends = true;
    final requests = <String>[];
    final client = MockClient((request) async {
      final entry = request.url.pathSegments.last;
      requests.add(entry);
      switch (entry) {
        case 'miauboxd_my_friends':
          expect(jsonDecode(request.body), {'p_offset': 0});
          return http.Response(
            friends
                ? '[{"friend_id":"friend","username":"miau","display_name":"Miau","request_id":"pair-1"}]'
                : '[]',
            200,
          );
        case 'miauboxd_friendship_inbox':
          return http.Response(
            jsonEncode([
              if (pending)
                {
                  'request_id': 'request-1',
                  'sender_id': 'other',
                  'display_name': 'Nuvem',
                  'requested_at': '2026-12-20T00:00:00Z',
                },
            ]),
            200,
          );
        case 'miauboxd_friendship_change':
          final body = jsonDecode(request.body) as Map;
          if (body['p_action'] == 'remove') {
            expect(body, {
              'p_other': 'friend',
              'p_action': 'remove',
              'p_request': 'pair-1',
            });
            friends = false;
            return http.Response('"none"', 200);
          }
          expect(jsonDecode(request.body), {
            'p_other': 'other',
            'p_action': 'decline',
            'p_request': 'request-1',
          });
          pending = false;
          return http.Response('"none"', 200);
        default:
          throw StateError('Unexpected request: $entry');
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: SocialConnectionsPage(
          expectedUser: 'owner',
          clientFactory: () => client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Miau'), findsOneWidget);
    expect(find.text('Seguidores'), findsNothing);
    expect(find.text('Seguindo'), findsNothing);
    expect(find.textContaining('Nuvem'), findsNothing);
    await tester.tap(find.byTooltip('Opções de amizade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover amizade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(requests, ['miauboxd_my_friends']);
    await tester.tap(find.byTooltip('Opções de amizade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover amizade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remover'));
    await tester.pumpAndSettle();
    expect(find.text('Miau'), findsNothing);
    await tester.tap(find.text('Pedidos'));
    await tester.pumpAndSettle();
    expect(find.text('Nuvem quer ser seu amigo(a)'), findsOneWidget);
    expect(find.text('Miau'), findsNothing);
    await tester.tap(find.text('Recusar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nuvem'), findsNothing);
    expect(requests, [
      'miauboxd_my_friends',
      'miauboxd_friendship_change',
      'miauboxd_my_friends',
      'miauboxd_friendship_inbox',
      'miauboxd_friendship_change',
      'miauboxd_friendship_inbox',
    ]);
    expect(tester.takeException(), isNull);
  });

  test('push resolves only the exact current incoming request', () async {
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
    const requestId = '01234567-1234-4321-1234-0123456789ab';
    final actions = <Map>[];
    String? sender;
    final client = MockClient((request) async {
      if (request.url.pathSegments.last == 'miauboxd_friendships') {
        expect(request.url.queryParameters, {
          'select': 'requested_by',
          'request_id': 'eq.$requestId',
          'accepted_at': 'is.null',
          'limit': '1',
        });
        return http.Response(
          jsonEncode([
            if (sender != null) {'requested_by': sender},
          ]),
          200,
        );
      }
      expect(request.url.pathSegments.last, 'miauboxd_friendship_change');
      actions.add(jsonDecode(request.body) as Map);
      return http.Response('"friends"', 200);
    });
    final service = SocialNotifications(MiauCloud(client));
    await service.resolvePushFriendRequest('owner', 'invalid', accept: true);
    await service.resolvePushFriendRequest('owner', requestId, accept: true);
    sender = 'owner';
    await service.resolvePushFriendRequest('owner', requestId, accept: true);
    expect(actions, isEmpty);
    sender = 'other';
    await service.resolvePushFriendRequest('owner', requestId, accept: true);
    expect(actions, [
      {'p_other': 'other', 'p_action': 'accept', 'p_request': requestId},
    ]);
  });
}

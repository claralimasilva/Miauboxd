import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/home_friends_activity.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:miauboxd/social_avatar.dart';
import 'package:miauboxd/social_connections.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'home feed loads only on tap and shows stars and activity without spoiler gate',
    (tester) async {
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
      var requests = 0;
      var friendshipActive = true;
      final work = {
        'work_key': 'key',
        'kind': 1,
        'status': 2,
        'favorite': false,
        'title': 'Film',
        'catalog_id': 'tmdb:movie:1',
        'platform': 0,
      };
      Map<String, Object?> event(
        String type,
        String id,
        Map<String, Object?> fields,
      ) => {
        'id': id,
        'user_id': 'friend',
        'author': {'username': 'miau'},
        'happened_at': '2026-12-17T10:00:00Z',
        'episode': null,
        'event_type': type,
        'work': {...work, ...fields},
        'body': null,
        'spoiler_reported': false,
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeFriendsActivityButton(
              onOpen: (_) async {},
              clientFactory: () => MockClient((request) async {
                requests++;
                expect(
                  request.url.path,
                  '/rest/v1/rpc/miauboxd_friend_feed_v1',
                );
                if (!friendshipActive) return http.Response('[]', 200);
                return http.Response(
                  jsonEncode([
                    event('rating', 'rate', {'feed_rating': 4.5}),
                    event('activity', 'active', {}),
                    event('review', 'review', {'feed_rating': 3}),
                  ]),
                  200,
                );
              }),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, 0);
      await tester.tap(find.byTooltip('Atividades dos amigos'));
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.textContaining('Avaliou Film'), findsOneWidget);
      expect(find.byType(RatingStars), findsWidgets);
      expect(find.byType(SocialAvatar), findsWidgets);
      expect(find.text('Revelar'), findsNothing);
      expect(find.byType(ListView), findsOneWidget);
      await tester.tap(find.byTooltip('Fechar atividades'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(requests, 1);

      // A revoked friend cannot survive as a cached popup preview.
      friendshipActive = false;
      await tester.tap(find.byTooltip('Atividades dos amigos'));
      await tester.pumpAndSettle();
      expect(requests, 2);
      expect(find.text('Atividade dos amigos'), findsOneWidget);
      expect(find.textContaining('Avaliou Film'), findsNothing);

      // Pull-to-refresh deliberately makes a new request.
      final refresh = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator),
      );
      final pending = refresh.onRefresh();
      await tester.pumpAndSettle();
      await pending;
      expect(requests, 3);

      await tester.tap(find.byTooltip('Fechar atividades'));
      await tester.pumpAndSettle();
      final revision = SocialConnections.revision;
      addTearDown(() => SocialConnections.revision = revision);
      SocialConnections.revision++;
      await tester.tap(find.byTooltip('Atividades dos amigos'));
      await tester.pumpAndSettle();
      expect(requests, 4);
      expect(tester.takeException(), isNull);
    },
  );
}

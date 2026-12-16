import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_library.dart';
import 'package:miauboxd/social_reviews.dart';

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
  final work = {
    'work_key': 'key',
    'kind': 1,
    'status': 2,
    'favorite': false,
    'title': 'Film',
    'catalog_id': 'tmdb:movie:1',
    'platform': 0,
  };
  test(
    'feed uses one bounded request, embeds author and drops unavailable relations',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.url.path, '/rest/v1/miauboxd_social_activity');
        expect(request.url.queryParameters['limit'], '3');
        expect(
          request.url.queryParameters['select'],
          contains('author:miauboxd_social_profiles!inner(username)'),
        );
        return http.Response(
          jsonEncode([
            {
              'id': 'a',
              'user_id': 'friend',
              'happened_at': '2026-12-15T10:00:00Z',
              'episode': null,
              'work': {
                ...work,
                'author': {'username': 'miau'},
              },
            },
            {
              'id': 'b',
              'user_id': 'hidden',
              'happened_at': '2026-12-15T10:00:00Z',
              'episode': null,
              'work': {...work, 'author': null},
            },
          ]),
          200,
        );
      });
      addTearDown(client.close);
      final result = await SocialLibrary(
        MiauCloud(client),
      ).feed(expectedUser: 'owner', limit: 3);
      expect(result.single.username, 'miau');
      expect(calls, 1);
    },
  );
  test(
    'reviews use summary and one author-embedded page without extra lookup',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (request.url.path.endsWith('/miauboxd_social_review_summary')) {
          return http.Response(
            '[{"average_rating":4.5,"rating_count":1}]',
            200,
          );
        }
        expect(request.url.path, '/rest/v1/miauboxd_social_reviews');
        expect(
          request.url.queryParameters['select'],
          contains('author:miauboxd_social_profiles!inner'),
        );
        expect(request.url.queryParameters['limit'], '20');
        return http.Response(
          jsonEncode([
            {
              'id': 'review',
              'user_id': 'friend',
              'rating': 9,
              'review': 'Great',
              'emotion': null,
              'work': {
                'author': {
                  'username': 'miau',
                  'display_name': 'Miau',
                  'avatar': 1,
                },
              },
            },
            {
              'id': 'hidden',
              'user_id': 'hidden',
              'rating': null,
              'review': 'Unavailable',
              'emotion': null,
              'work': null,
            },
          ]),
          200,
        );
      });
      addTearDown(client.close);
      final data = await SocialReviews(
        MiauCloud(client),
      ).read(MediaKind.film, 'tmdb:movie:1', 0, expectedUser: 'owner');
      expect(data.average, 4.5);
      expect(data.reviews.single.rating, 4.5);
      expect(data.reviews.single.username, 'miau');
      expect(calls, 2);
    },
  );
}

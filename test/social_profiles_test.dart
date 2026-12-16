import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/social_profiles.dart';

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

  test('profile normalizes username and limits fields', () {
    final profile = SocialProfileDraft(
      username: ' Miau_01 ',
      displayName: ' Clara ',
    );
    expect(profile.username, 'miau_01');
    expect(profile.displayName, 'Clara');
    expect(
      () => SocialProfileDraft(username: 'a b', displayName: 'Nome'),
      throwsA(isA<CloudFailure>()),
    );
    expect(
      () => SocialProfileDraft(
        username: 'miau',
        displayName: 'Nome',
        biography: List.filled(281, 'a').join(),
      ),
      throwsA(isA<CloudFailure>()),
    );
  });

  test('profile creation sends no account or library fields', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/rest/v1/miauboxd_social_profiles');
      expect(request.headers['authorization'], 'Bearer access');
      final body = jsonDecode(request.body) as Map;
      expect(body.keys.toSet(), {
        'username',
        'display_name',
        'biography',
        'avatar',
      });
      return http.Response(
        jsonEncode([
          {
            ...body,
            'user_id': 'owner',
            'is_private': true,
            'discoverable': false,
            'share_activity': false,
            'share_reviews': false,
            'share_progress': false,
            'share_library': false,
          },
        ]),
        201,
      );
    });
    addTearDown(client.close);
    final profiles = SocialProfiles(MiauCloud(client));
    final saved = await profiles.save(
      SocialProfileDraft(username: 'miau', displayName: 'Nome'),
      expectedUser: 'owner',
      create: true,
    );
    expect(saved.username, 'miau');
  });

  test('wrong account is rejected before requests', () async {
    final client = MockClient((_) async => throw StateError('Unexpected'));
    addTearDown(client.close);
    final profiles = SocialProfiles(MiauCloud(client));
    await expectLater(
      profiles.read(expectedUser: 'other'),
      throwsA(isA<CloudFailure>()),
    );
  });

  test('rejects response after logout during request', () async {
    final client = MockClient((_) async {
      await const FlutterSecureStorage().delete(key: MiauCloud.sessionKey);
      return http.Response('[]', 200);
    });
    addTearDown(client.close);
    final profiles = SocialProfiles(MiauCloud(client));
    await expectLater(
      profiles.read(expectedUser: 'owner'),
      throwsA(isA<CloudFailure>()),
    );
  });
  test('sharing defaults off and explicit updates include only settings', () {
    final draft = SocialProfileDraft(username: 'miau', displayName: 'Miau');
    expect(draft.shareLibrary, isFalse);
    expect(draft.shareProgress, isFalse);
    expect(draft.shareReviews, isFalse);
    expect(draft.shareActivity, isFalse);
    expect(draft.toJson(create: true).containsKey('share_library'), isFalse);
    final selected = SocialProfileDraft(
      username: 'miau',
      displayName: 'Miau',
      shareLibrary: true,
      shareReviews: true,
    ).toJson(create: false);
    expect(selected['share_library'], isTrue);
    expect(selected['share_reviews'], isTrue);
    expect(selected['share_progress'], isFalse);
    expect(selected['share_activity'], isFalse);
    expect(selected.containsKey('user_id'), isFalse);
  });
}

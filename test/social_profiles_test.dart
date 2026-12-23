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
        'is_private',
        'discoverable',
        'share_activity',
        'share_reviews',
        'share_progress',
        'share_library',
        'share_milestones',
        'notify_social',
        'auto_sync_social',
      });
      expect(body['is_private'], isFalse);
      expect(body['share_milestones'], isFalse);
      for (final key in [
        'discoverable',
        'share_activity',
        'share_reviews',
        'share_progress',
        'share_library',
        'notify_social',
        'auto_sync_social',
      ]) {
        expect(body[key], isTrue);
      }
      return http.Response(
        jsonEncode([
          {...body, 'user_id': 'owner'},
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
    expect(saved.isPrivate, isFalse);
    expect(saved.shareLibrary, isTrue);
  });

  test('explicit photo removal changes only identity, not privacy', () async {
    final client = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(request.url.queryParameters['user_id'], 'eq.owner');
      final body = jsonDecode(request.body) as Map;
      expect(body.containsKey('photo_png'), isTrue);
      expect(body['photo_png'], isNull);
      expect(body.containsKey('is_private'), isFalse);
      return http.Response(
        jsonEncode([
          {
            ...SocialProfileDraft(
              username: 'miau',
              displayName: 'Nome',
            ).toJson(create: false),
            'user_id': 'owner',
            'photo_png': null,
          },
        ]),
        200,
      );
    });
    addTearDown(client.close);
    final result = await SocialProfiles(MiauCloud(client)).save(
      SocialProfileDraft(username: 'miau', displayName: 'Nome'),
      expectedUser: 'owner',
      create: false,
      identityOnly: true,
      photoChanged: true,
    );
    expect(result.photoPng, isNull);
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
  test('sharing defaults on and explicit privacy choices are preserved', () {
    final draft = SocialProfileDraft(username: 'miau', displayName: 'Miau');
    expect(draft.shareLibrary, isTrue);
    expect(draft.shareProgress, isTrue);
    expect(draft.shareReviews, isTrue);
    expect(draft.shareActivity, isTrue);
    expect(draft.isPrivate, isFalse);
    expect(draft.toJson(create: true)['notify_social'], isTrue);
    expect(draft.toJson(create: true)['auto_sync_social'], isTrue);
    expect(
      draft.toJson(create: false).containsKey('auto_sync_social'),
      isFalse,
    );
    final selected = SocialProfileDraft(
      username: 'miau',
      displayName: 'Miau',
      shareLibrary: true,
      shareReviews: true,
      isPrivate: true,
      shareProgress: false,
      shareActivity: false,
    ).toJson(create: false);
    expect(selected['share_library'], isTrue);
    expect(selected['share_reviews'], isTrue);
    expect(selected['share_progress'], isFalse);
    expect(selected['share_activity'], isFalse);
    expect(selected['is_private'], isTrue);
    expect(selected.containsKey('notify_social'), isFalse);
    expect(selected.containsKey('user_id'), isFalse);
  });
}

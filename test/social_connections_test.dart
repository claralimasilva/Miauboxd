import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/social_connections.dart';

const _owner = 'owner';
const _peer = 'peer';
const _profile = {
  'user_id': _peer,
  'username': 'miau',
  'display_name': 'Miau',
  'avatar': 2,
  'biography': '',
  'is_private': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': _owner},
        'access_token': 'access',
        'refresh_token': 'refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
  });

  test(
    'directory fetches one exact username and only profile fields',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/rest/v1/miauboxd_social_profiles');
        expect(request.url.queryParameters['username'], 'eq.miau');
        expect(request.url.queryParameters['limit'], '1');
        expect(request.url.queryParameters['user_id'], 'neq.owner');
        expect(request.url.queryParameters['select'], isNot(contains('email')));
        return http.Response(jsonEncode([_profile]), 200);
      });
      addTearDown(client.close);
      final connections = SocialConnections(MiauCloud(client));
      final result = await connections.find(' @MIAU ', expectedUser: _owner);
      expect(result?.id, _peer);
      expect(result?.avatar, 2);
    },
  );

  test('invalid search cannot enumerate directory', () async {
    final client = MockClient((_) async => throw StateError('Unexpected'));
    addTearDown(client.close);
    final connections = SocialConnections(MiauCloud(client));
    await expectLater(
      connections.find('*', expectedUser: _owner),
      throwsA(isA<CloudFailure>()),
    );
  });

  test('following list uses a bounded keyset page', () async {
    final client = MockClient((request) async {
      final query = request.url.queryParameters;
      expect(request.url.path, '/rest/v1/miauboxd_social_follows');
      expect(query['follower_id'], 'eq.owner');
      expect(query['accepted'], 'eq.true');
      expect(query['followed_id'], 'gt.previous');
      expect(query['order'], 'followed_id.asc');
      expect(query['limit'], '20');
      return http.Response(
        jsonEncode([
          {'followed_id': _peer, 'accepted': true, 'member': _profile},
        ]),
        200,
      );
    });
    addTearDown(client.close);
    final connections = SocialConnections(MiauCloud(client));
    final rows = await connections.list(
      SocialConnectionList.following,
      expectedUser: _owner,
      after: 'previous',
    );
    expect(rows.single.id, _peer);
    expect(rows.single.accepted, isTrue);
  });

  for (final entry in [
    (SocialConnectionList.followers, 'followed_id', 'follower_id', true),
    (SocialConnectionList.requests, 'followed_id', 'follower_id', false),
    (SocialConnectionList.sentRequests, 'follower_id', 'followed_id', false),
  ]) {
    test('${entry.$1.name} keeps direction and approval independent', () async {
      final client = MockClient((request) async {
        final query = request.url.queryParameters;
        expect(query[entry.$2], 'eq.owner');
        expect(query[entry.$3], isNull);
        expect(query['accepted'], 'eq.${entry.$4}');
        expect(query['select'], contains('${entry.$3}_fkey'));
        return http.Response(
          jsonEncode([
            {entry.$3: _peer, 'accepted': entry.$4, 'member': _profile},
          ]),
          200,
        );
      });
      addTearDown(client.close);
      final rows = await SocialConnections(
        MiauCloud(client),
      ).list(entry.$1, expectedUser: _owner);
      expect(rows.single.id, _peer);
      expect(rows.single.accepted, entry.$4);
    });
  }

  test('inbox status checks outgoing relationships only', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      final query = request.url.queryParameters;
      expect(query['follower_id'], 'eq.owner');
      expect(query['followed_id'], 'in.(peer,other,missing)');
      return http.Response(
        jsonEncode([
          {'followed_id': _peer, 'accepted': true},
          {'followed_id': 'other', 'accepted': false},
        ]),
        200,
      );
    });
    addTearDown(client.close);
    final status = await SocialConnections(MiauCloud(client))
        .followingStatusForIds([
          _peer,
          'other',
          'missing',
          _peer,
        ], expectedUser: _owner);
    expect(status, {_peer: true, 'other': false});
    expect(status.containsKey('missing'), isFalse);
  });

  test('follow cannot set owner or approve itself', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(jsonDecode(request.body), {'followed_id': _peer});
      return http.Response(
        jsonEncode([
          {'follower_id': _owner, 'followed_id': _peer, 'accepted': false},
        ]),
        201,
      );
    });
    addTearDown(client.close);
    final connections = SocialConnections(MiauCloud(client));
    await connections.follow(_peer, expectedUser: _owner);
  });

  test('accept is limited to the expected recipient', () async {
    final client = MockClient((request) async {
      expect(request.method, 'PATCH');
      expect(request.url.queryParameters['follower_id'], 'eq.peer');
      expect(request.url.queryParameters['followed_id'], 'eq.owner');
      expect(jsonDecode(request.body), {'accepted': true});
      return http.Response('[]', 200);
    });
    addTearDown(client.close);
    final connections = SocialConnections(MiauCloud(client));
    await expectLater(
      connections.accept(_peer, expectedUser: _owner),
      throwsA(isA<CloudFailure>()),
    );
  });

  test('logout during a query discards the response', () async {
    final client = MockClient((_) async {
      await const FlutterSecureStorage().delete(key: MiauCloud.sessionKey);
      return http.Response(jsonEncode([_profile]), 200);
    });
    addTearDown(client.close);
    final connections = SocialConnections(MiauCloud(client));
    await expectLater(
      connections.find('miau', expectedUser: _owner),
      throwsA(isA<CloudFailure>()),
    );
  });
}

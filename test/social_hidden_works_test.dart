import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_hidden_works.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final entry = MediaEntry(
    id: 'steam:123',
    title: 'Título privado',
    kind: MediaKind.game,
  );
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

  test('instance keys are stable and independent of titles', () {
    final key = socialWorkKey(entry);
    expect(key.length, 64);
    expect(
      socialWorkKey(
        MediaEntry(id: entry.id, title: 'Outro nome', kind: entry.kind),
      ),
      key,
    );
    expect(
      socialWorkKey(
        MediaEntry(id: 'psn:123', title: entry.title, kind: entry.kind),
      ),
      isNot(key),
    );
  });

  test('hide sends only digest and removal is scoped to the account', () async {
    final key = socialWorkKey(entry);
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        expect(jsonDecode(request.body), {'work_key': key});
        return http.Response(
          jsonEncode([
            {'work_key': key},
          ]),
          201,
        );
      }
      expect(request.method, 'DELETE');
      expect(request.url.queryParameters['user_id'], 'eq.owner');
      expect(request.url.queryParameters['work_key'], 'eq.$key');
      return http.Response('[]', 200);
    });
    addTearDown(client.close);
    final service = SocialHiddenWorks(MiauCloud(client));
    await service.setHidden(entry, expectedUser: 'owner', hidden: true);
    await service.setHidden(entry, expectedUser: 'owner', hidden: false);
  });

  test('read discards hidden keys if account changes during request', () async {
    final client = MockClient((request) async {
      expect(request.url.queryParameters['user_id'], 'eq.owner');
      await const FlutterSecureStorage().delete(key: MiauCloud.sessionKey);
      return http.Response(
        jsonEncode([
          {'work_key': socialWorkKey(entry)},
        ]),
        200,
      );
    });
    addTearDown(client.close);
    await expectLater(
      SocialHiddenWorks(MiauCloud(client)).read(expectedUser: 'owner'),
      throwsA(isA<CloudFailure>()),
    );
  });
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/discover_friends.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('friends preview reuses cache and invalidates on logout', (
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
    SharedPreferences.setMockInitialValues({});
    var requests = 0;
    var active = true;
    late StateSetter update;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return DiscoverFriends(
                active: active,
                onOpen: (_) async {},
                clientFactory: () => MockClient((request) async {
                  expect(
                    request.url.path,
                    '/rest/v1/miauboxd_social_activity',
                  );
                  requests++;
                  return http.Response('[]', 200);
                }),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, 1);
    update(() => active = false);
    await tester.pump();
    update(() => active = true);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await const FlutterSecureStorage().delete(key: MiauCloud.sessionKey);
    update(() => active = false);
    await tester.pump();
    update(() => active = true);
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(
      find.textContaining('Entre na Conta Miau'),
      findsOneWidget,
    );
  });
}

import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/social_profile_page.dart';
import 'package:miauboxd/social_profiles.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('community switch starts off, saves, and ends with privacy', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 6000);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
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
    final saves = <Map<String, dynamic>>[];
    // An account that existed before the new column.
    var row = <String, Object?>{
      ...SocialProfileDraft(
        username: 'miau',
        displayName: 'Nome',
      ).toJson(create: false),
      'user_id': 'owner',
      'auto_sync_social': true,
    }..remove('share_milestones');
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: SocialProfilePage(
          privacyOnly: true,
          clientFactory: () => MockClient((request) async {
            if (request.method == 'PATCH') {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              saves.add(body);
              row = {...row, ...body};
            }
            return http.Response(jsonEncode([row]), 200);
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final community = find.widgetWithText(
      SwitchListTile,
      'Mostrar na Comunidade',
    );
    SwitchListTile tile() => tester.widget<SwitchListTile>(community);
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    expect(tile().value, isFalse);
    await tap(community);
    await tap(find.text('Salvar privacidade'));
    expect(saves.last['share_milestones'], isTrue);
    expect(tile().value, isTrue);

    await tap(find.widgetWithText(SwitchListTile, 'Perfil privado'));
    expect(tile().value, isFalse);
    expect(tile().onChanged, isNull);
    await tap(find.text('Salvar privacidade'));
    expect(saves.last['share_milestones'], isFalse);
    await tap(find.widgetWithText(SwitchListTile, 'Perfil privado'));
    expect(tile().value, isFalse, reason: 'going public asks again');
    expect(tester.takeException(), isNull);
  });
}

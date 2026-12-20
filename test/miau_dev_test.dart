import 'dart:convert';

import 'package:crypto/crypto.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_dev.dart';
import 'package:miauboxd/dev_events.dart';

void main() {
  final hash = sha256.convert(utf8.encode('test-only-password')).toString();
  test('dev access fails closed if hash is missing or invalid', () {
    expect(
      const MiauDevAccess(expectedHash: '').accepts('test-only-password'),
      isFalse,
    );
    expect(const MiauDevAccess(expectedHash: 'invalid').configured, isFalse);
    final access = MiauDevAccess(expectedHash: hash);
    expect(access.accepts('test-only-password'), isTrue);
    expect(access.accepts('wrong'), isFalse);
  });

  testWidgets('password dialog denies wrong password and accepts correct one', (
    tester,
  ) async {
    bool? allowed;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                allowed = await requestMiauDev(
                  context,
                  access: MiauDevAccess(expectedHash: hash),
                );
              },
              child: const Text('Sobre'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Sobre'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'wrong');
    await tester.tap(find.text('Entrar'));
    await tester.pumpAndSettle();
    expect(find.text('Senha incorreta.'), findsOneWidget);
    expect(allowed, isNull);
    await tester.enterText(find.byType(TextField), 'test-only-password');
    await tester.tap(find.text('Entrar'));
    await tester.pumpAndSettle();
    expect(allowed, isTrue);
  });
  testWidgets('missing configuration is explained and access stays locked', (
    tester,
  ) async {
    bool? allowed;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                allowed = await requestMiauDev(
                  context,
                  access: const MiauDevAccess(expectedHash: ''),
                );
              },
              child: const Text('Sobre'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Sobre'));
    await tester.pumpAndSettle();
    expect(find.textContaining('não está configurado'), findsOneWidget);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    expect(allowed, isFalse);
  });
  test('developer event log stores only categories and is bounded', () {
    DevEvents.clear();
    addTearDown(DevEvents.clear);
    DevEvents.setTab(5);
    DevEvents.recordFlutter(
      StateError('PageStorage secret-token user@example.test'),
    );
    final event = DevEvents.events.single;
    expect(event['area'], 'Ajustes');
    expect(event['category'], 'Estado de rolagem');
    expect(jsonEncode(event), isNot(contains('secret-token')));
    expect(jsonEncode(event), isNot(contains('user@example.test')));
    expect(() => event['area'] = 'changed', throwsUnsupportedError);
    for (var i = 0; i < 50; i++) {
      DevEvents.recordAsync(StateError('private error $i'));
    }
    expect(DevEvents.events.length, DevEvents.capacity);
    expect(jsonEncode(DevEvents.events), isNot(contains('private error')));
    DevEvents.clear();
    expect(DevEvents.events, isEmpty);
  });
}

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/main.dart' show EntryDialog;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final width in [360.0, 1100.0]) {
    testWidgets(
      'busca do quadrinho fica junto das ações de leitura a $width',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});
        await tester.binding.setSurfaceSize(Size(width, 850));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EntryDialog(
                kind: MediaKind.book,
                entry: MediaEntry(
                  id: 'comic-test',
                  kind: MediaKind.book,
                  title: 'Quadrinho de teste',
                  platforms: const ['Quadrinhos'],
                  externalIds: const ['mal:manga:42'],
                ),
                isSaved: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final group = find.byKey(const ValueKey('entry-comic-reading-actions'));
        final search = find.byKey(const ValueKey('miauyomi-handoff'));
        final attach = find.text('Anexar ebook');
        expect(group, findsOneWidget);
        expect(search, findsOneWidget);
        expect(attach, findsOneWidget);
        expect(find.descendant(of: group, matching: search), findsOneWidget);
        expect(find.descendant(of: group, matching: attach), findsOneWidget);
        expect(find.text('Anexar ZIP/CBZ'), findsNothing);
        await tester.ensureVisible(group);
        await tester.pumpAndSettle();
        final bounds = tester.getRect(group);
        expect(bounds.width, lessThanOrEqualTo(width));
        for (final action in [search, attach]) {
          final rect = tester.getRect(action);
          expect(rect.left, greaterThanOrEqualTo(bounds.left - .01));
          expect(rect.right, lessThanOrEqualTo(bounds.right + .01));
        }
        expect(tester.takeException(), isNull);
        if (width == 360) {
          // Exercise the relocated action, not just its position in the tree.
          const channel = MethodChannel('com.clara.miauboxd/app');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          final calls = <MethodCall>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method != 'openMiauyomi') return null;
            calls.add(call);
            return 'update_required';
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          await tester.ensureVisible(search);
          await tester.tap(search);
          await tester.pumpAndSettle();
          expect(calls, isEmpty);
          expect(find.textContaining('Quadrinho de teste'), findsWidgets);
          await tester.tap(find.text('Procurar'));
          await tester.pumpAndSettle();
          expect(calls.single.arguments, {
            'action': 'search',
            'kind': 'title',
            'value': 'Quadrinho de teste',
          });
          expect(find.text('Não foi possível abrir o Miauyomi'), findsOneWidget);
          expect(find.text('Atualizar Miauyomi'), findsOneWidget);
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'livro textual mantém sua ação de ebook sem busca Miauyomi',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EntryDialog(
              kind: MediaKind.book,
              entry: MediaEntry(
                id: 'textual',
                kind: MediaKind.book,
                title: 'Livro de teste',
              ),
              isSaved: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Anexar ebook'), findsOneWidget);
      expect(find.byKey(const ValueKey('miauyomi-handoff')), findsNothing);
      expect(
        find.byKey(const ValueKey('entry-comic-reading-actions')),
        findsNothing,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}

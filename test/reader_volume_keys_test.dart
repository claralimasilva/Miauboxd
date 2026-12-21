import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/reader_volume_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'reader volume is opt-in and active only on its reading surface',
    (tester) async {
      const key = 'volume-fixture';
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final turns = <int>[];
      final editor = FocusNode();
      addTearDown(editor.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderVolumeKeys(
            preferenceKey: key,
            ownerRevision: MiauCloud.localAccountRevision.value,
            onTurn: turns.add,
            builder: (context, settings) => Scaffold(
              appBar: AppBar(actions: [?settings]),
              body: Column(
                children: [
                  TextField(focusNode: editor),
                  TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => const AlertDialog(title: Text('Menu')),
                    ),
                    child: const Text('Abrir menu'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const down = LogicalKeyboardKey.audioVolumeDown;
      const up = LogicalKeyboardKey.audioVolumeUp;
      await tester.sendKeyEvent(down);
      expect(turns, isEmpty);

      await tester.tap(find.byTooltip('Botões de volume'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ativar'));
      await tester.pumpAndSettle();
      expect((await SharedPreferences.getInstance()).getBool(key), isTrue);

      await tester.sendKeyDownEvent(down);
      await tester.sendKeyRepeatEvent(down);
      await tester.sendKeyUpEvent(down);
      await tester.sendKeyEvent(up);
      expect(turns, [1, -1]);

      await tester.tap(find.text('Abrir menu'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(down);
      expect(turns, [1, -1]);
      Navigator.of(tester.element(find.text('Menu'))).pop();
      await tester.pumpAndSettle();

      editor.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(down);
      expect(turns, [1, -1]);

      final readerFocus = Focus.maybeOf(tester.element(find.byType(Scaffold)))!;
      readerFocus.requestFocus();
      await tester.pumpAndSettle();
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.sendKeyEvent(down);
      expect(turns, [1, -1]);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.sendKeyEvent(up);
      expect(turns, [1, -1, -1]);
    },
  );
}

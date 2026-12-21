import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/reader_volume_keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Android volume bridge is opt-in and invalidates stale leases', (
    tester,
  ) async {
    const preference = 'volume-fixture';
    const channel = MethodChannel('com.clara.miauboxd/reader_volume');
    const codec = StandardMethodCodec();
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final oldOwner = MiauCloud.localAccountRevision.value;
    addTearDown(() => MiauCloud.localAccountRevision.value = oldOwner);
    final turns = <int>[];
    final commands = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (command) async {
      commands.add(command);
      return command.method == 'arm' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    int lastArmed() =>
        commands.lastWhere((it) => it.method == 'arm').arguments as int;
    Future<void> dispatch(int lease, int delta) async {
      unawaited(
        messenger
            .handlePlatformMessage(
              channel.name,
              codec.encodeMethodCall(
                MethodCall('turn', {'lease': lease, 'delta': delta}),
              ),
              null,
            )
            .then<void>((_) {}),
      );
      await tester.pumpAndSettle();
    }

    final editor = FocusNode();
    addTearDown(editor.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderVolumeKeys(
          preferenceKey: preference,
          ownerRevision: oldOwner,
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
    expect(commands, isEmpty);
    await dispatch(1, 1);
    expect(turns, isEmpty);

    await tester.tap(find.byTooltip('Botões de volume'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ativar'));
    await tester.pumpAndSettle();
    expect((await SharedPreferences.getInstance()).getBool(preference), isTrue);
    final first = lastArmed();

    await dispatch(first, 1);
    await dispatch(first, -1);
    await dispatch(first, 5);
    await dispatch(first + 100, 1);
    // The raw Flutter key no longer handles volume in parallel with Android.
    await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
    expect(turns, [1, -1]);

    await tester.tap(find.text('Abrir menu'));
    await tester.pumpAndSettle();
    expect(commands.last.method, 'disarm');
    await dispatch(first, 1);
    expect(turns, [1, -1]);
    Navigator.of(tester.element(find.text('Menu'))).pop();
    await tester.pumpAndSettle();

    editor.requestFocus();
    await tester.pumpAndSettle();
    expect(commands.last.method, 'disarm');
    await dispatch(lastArmed(), 1);
    expect(turns, [1, -1]);

    Focus.of(tester.element(find.byType(Scaffold))).requestFocus();
    await tester.pumpAndSettle();
    final beforePause = lastArmed();
    expect(beforePause, greaterThan(first));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(commands.last.method, 'disarm');
    await dispatch(beforePause, 1);
    expect(turns, [1, -1]);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    final resumed = lastArmed();
    expect(resumed, greaterThan(beforePause));
    await dispatch(resumed, -1);
    expect(turns, [1, -1, -1]);
    MiauCloud.localAccountRevision.value++;
    await tester.pumpAndSettle();
    expect(commands.last.method, 'disarm');
    await dispatch(resumed, 1);
    expect(turns, [1, -1, -1]);
  });
}

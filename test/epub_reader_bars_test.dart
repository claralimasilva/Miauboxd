// ignore_for_file: deprecated_member_use
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show epub;

void main() {
  testWidgets(
    'Android bars are owned by reading focus and restored on pause and exit',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      const channel = MethodChannel('com.clara.miauboxd/reader_system_bars');
      final messenger = tester.binding.defaultBinaryMessenger;
      final events = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        events.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => EpubReadingPage(
                      title: 'Leitura',
                      book: LocalEpub.parse(epub()),
                      initialLocation: 'epub-v1:0',
                      onChange: (_, _) async {},
                    ),
                  ),
                ),
                child: const Text('Abrir leitura'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(events, isEmpty);
      await tester.tap(find.text('Abrir leitura'));
      await tester.pumpAndSettle();
      expect(events.single.method, 'hide');
      final scope = events.single.arguments;
      await showEpubControls(tester);
      expect(events.last.method, 'restore');
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      expect(events.length, 2);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await showEpubControls(tester);
      expect(events.last.method, 'hide');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(events.last.method, 'restore');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(events.last.method, 'hide');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(events.map((call) => call.method), [
        'hide',
        'restore',
        'hide',
        'restore',
        'hide',
        'restore',
      ]);
      expect(events.every((event) => event.arguments == scope), isTrue);
    },
  );
}

import 'dart:convert';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/book_gallery_cover.dart';
import 'package:miauboxd/cover_clipboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.clara.miauboxd/cover_clipboard');

  test('Android clipboard enforces bounded bytes and null fallback', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (_) async => Uint8List(9));
    await expectLater(readCoverClipboard(8), throwsFormatException);
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await expectLater(readCoverClipboard(8), throwsFormatException);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => Uint8List.fromList([1, 2, 3]),
    );
    expect(await readCoverClipboard(8), [1, 2, 3]);
  });

  testWidgets(
    'cover editor reads Android clipboard only when user taps and rejects text',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var reads = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readImage');
        reads++;
        return Uint8List.fromList(
          utf8.encode('https://example.invalid/image.jpg'),
        );
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => GalleryBookCovers.edit(
                  context,
                  'clipboard-test',
                  stillCurrent: () => true,
                ),
                child: const Text('Editar capa'),
              ),
            ),
          ),
        ),
      );
      expect(reads, 0);
      await tester.tap(find.text('Editar capa'));
      await tester.pumpAndSettle();
      expect(find.text('Colar imagem'), findsOneWidget);
      expect(reads, 0);
      await tester.tap(find.text('Colar imagem'));
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(
        find.textContaining('Não foi possível abrir a imagem'),
        findsOneWidget,
      );
      expect(find.text('Prévia da capa'), findsNothing);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('Colar imagem'), findsNothing);
      expect(reads, 1);
    },
  );

  testWidgets(
    'cover editor discards late clipboard result if ownership changed',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var active = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        active = false;
        return base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGP4DwQACfsD/fteaysAAAAASUVORK5CYII=',
        );
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => GalleryBookCovers.edit(
                  context,
                  'clipboard-test',
                  stillCurrent: () => active,
                ),
                child: const Text('Editar capa'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Editar capa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Colar imagem'));
      await tester.pumpAndSettle();
      expect(find.text('Prévia da capa'), findsNothing);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(GalleryBookCovers.hasKnown('clipboard-test'), false);
    },
  );
}

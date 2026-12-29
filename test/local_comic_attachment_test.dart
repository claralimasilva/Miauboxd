// ignore_for_file: deprecated_member_use
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_comic_attachment.dart';
import 'package:miauboxd/local_comic_reader.dart';

// Locally generated grayscale fixtures with different aspect ratios.
final _first = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAMAAAAHCAAAAADo0qh1AAAADklEQVR4nGNoaGhgwIEBkxwKgWZ6pKYAAAAASUVORK5CYII=',
);
final _second = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAkAAAACCAAAAACvPakPAAAADklEQVR4nGNogAEGOAsAWhQJAbISPYcAAAAASUVORK5CYII=',
);

List<int> _le16(int value) => [value & 255, (value >> 8) & 255];
List<int> _le32(int value) => [..._le16(value), ..._le16(value >> 16)];

// A minimal stored ZIP with exact local/central headers and CRCs.
Uint8List _archive(List<(String, Uint8List)> pages) {
  final local = BytesBuilder();
  final central = BytesBuilder();
  for (final (name, bytes) in pages) {
    final offset = local.length;
    final path = utf8.encode(name);
    final crc = getCrc32(bytes);
    local.add([
      ..._le32(0x04034b50),
      ..._le16(20),
      ..._le16(0x800),
      ..._le16(0),
      ..._le32(0),
      ..._le32(crc),
      ..._le32(bytes.length),
      ..._le32(bytes.length),
      ..._le16(path.length),
      ..._le16(0),
      ...path,
      ...bytes,
    ]);
    central.add([
      ..._le32(0x02014b50),
      ..._le16(0x314),
      ..._le16(20),
      ..._le16(0x800),
      ..._le16(0),
      ..._le32(0),
      ..._le32(crc),
      ..._le32(bytes.length),
      ..._le32(bytes.length),
      ..._le16(path.length),
      ..._le16(0),
      ..._le16(0),
      ..._le16(0),
      ..._le16(0),
      ..._le32(0),
      ..._le32(offset),
      ...path,
    ]);
  }
  final start = local.length;
  final length = central.length;
  local.add(central.takeBytes());
  local.add([
    ..._le32(0x06054b50),
    ..._le32(0),
    ..._le16(pages.length),
    ..._le16(pages.length),
    ..._le32(length),
    ..._le32(start),
    ..._le16(0),
  ]);
  return local.takeBytes();
}

Uint8List _chapter() =>
    _archive([('pages/10.png', _second), ('pages/2.png', _first)]);

ComicChapterFilePicker _file(Uint8List bytes) =>
    () async =>
        (name: 'test.CBZ', size: bytes.length, readStream: Stream.value(bytes));

Future<ComicChapterPageSource?> _pick(
  ComicChapterFilePicker picker, {
  bool Function()? current,
  String edition = 'edition-A',
}) => pickLocalComicChapterSource(
  ownerScope: 'opaque-owner',
  workId: 'local-work',
  editionId: edition,
  chapterId: 'chapter-2',
  title: 'Capítulo de teste',
  stillCurrent: current ?? () => true,
  picker: picker,
);

Future<void> _settleReader(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (!tester.binding.hasScheduledFrame &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'validated file preserves natural ordering, immutable bytes and scope',
    () async {
      final bytes = _chapter();
      var current = true;
      final one = (await _pick(_file(bytes), current: () => current))!;
      final two = (await _pick(_file(bytes)))!;
      final otherEdition = (await _pick(_file(bytes), edition: 'edition-B'))!;
      expect(one.identity.ownerScope, 'opaque-owner');
      expect(one.identity.workId, 'local-work');
      expect(one.identity.editionId, 'edition-A');
      expect(one.identity.chapterId, 'chapter-2');
      expect(one.identity.attachmentToken, matches(RegExp(r'^[0-9a-f]{48}$')));
      expect(two.identity.attachmentToken, isNot(one.identity.attachmentToken));
      expect(otherEdition.identity.editionId, 'edition-B');
      expect(one.pageCount, 2);
      expect(one.descriptorAt(0).label, 'pages/2.png');
      expect(one.descriptorAt(1).label, 'pages/10.png');
      expect(one.descriptorAt(0).mimeType, 'image/png');
      expect((one.descriptorAt(0).width, one.descriptorAt(0).height), (3, 7));
      expect((one.descriptorAt(1).width, one.descriptorAt(1).height), (9, 2));
      final first = await one.loadPage(0);
      expect(first, orderedEquals(_first));
      expect(await one.loadPage(1), orderedEquals(_second));
      expect(() => first[0] = 0, throwsUnsupportedError);
      expect(identical(first, await one.loadPage(0)), isTrue);
      current = false;
      await expectLater(one.loadPage(0), throwsFormatException);
    },
  );

  test(
    'cancelled or stale selected files cannot create a page source',
    () async {
      final bytes = _chapter();
      var current = false;
      var opened = false;
      expect(
        await _pick(() async {
          opened = true;
          return _file(bytes)();
        }, current: () => current),
        isNull,
      );
      expect(opened, isFalse);
      expect(await _pick(() async => null), isNull);

      current = true;
      expect(
        await _pick(() async {
          current = false;
          return _file(bytes)();
        }, current: () => current),
        isNull,
      );

      current = true;
      Stream<List<int>> staleStream() async* {
        yield bytes.sublist(0, 10);
        current = false;
        yield bytes.sublist(10);
      }

      expect(
        await _pick(
          () async =>
              (name: 'test.zip', size: bytes.length, readStream: staleStream()),
          current: () => current,
        ),
        isNull,
      );

      await expectLater(
        _pick(
          () async => (name: 'test.zip', size: bytes.length, readStream: null),
        ),
        throwsFormatException,
      );
      await expectLater(_pick(_file(Uint8List(30))), throwsFormatException);
    },
  );

  test(
    'imported chapter above reader page cap is rejected without truncation',
    () async {
      final bytes = _archive(List.generate(251, (i) => ('$i.png', _first)));
      await expectLater(
        _pick(_file(bytes)),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('250 páginas'),
          ),
        ),
      );
    },
  );

  testWidgets(
    'validated chapter opens bounded reader with explicit completion',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final source = await tester.runAsync(() => _pick(_file(_chapter())));
      expect(source, isNotNull);
      await tester.pumpWidget(
        MaterialApp(home: ComicChapterReadingPage(source: source!)),
      );
      await _settleReader(tester);
      expect(find.text('Página 1 de 2'), findsOneWidget);
      expect(find.text('Capítulo concluído'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('comic-next-page')));
      await _settleReader(tester);
      expect(find.text('Página 2 de 2'), findsOneWidget);
      expect(find.text('Capítulo concluído'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('comic-finish')));
      await _settleReader(tester);
      expect(find.text('Capítulo concluído'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

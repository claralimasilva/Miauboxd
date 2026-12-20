import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory temp;
  late LocalEpubStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('local_epub_store_test');
    store = LocalEpubStore(
      factory: databaseFactoryFfi,
      databasePath: '${temp.path}/epub.db',
    );
  });

  tearDown(() async {
    await store.close();
    await temp.delete(recursive: true);
  });

  Uint8List synthetic(int fill) {
    final bytes = Uint8List(300000)..fillRange(0, 300000, fill);
    bytes.setAll(0, [0x50, 0x4b, 0x03, 0x04]);
    return bytes;
  }

  test('persist bytes and position, with separate opaque book IDs', () async {
    final bytes = synthetic(10);
    await store.save('../a', bytes, filename: r'C:\private\A.epub');
    await store.updateLocation('../a', '{"chapter":2}');
    await store.save('a', synthetic(20), filename: 'B.epub');
    await store.close();

    expect(await store.contains('../a'), isTrue);
    expect(await store.contains('unknown'), isFalse);
    final first = (await store.read('../a'))!;
    expect(first.bytes, orderedEquals(bytes));
    expect(first.filename, 'A.epub');
    expect(first.location, '{"chapter":2}');
    expect((await store.read('a'))!.bytes.last, 20);
  });

  test('valid replacement clears location and delete is idempotent', () async {
    await store.save('book', synthetic(11), filename: 'One.epub');
    await store.updateLocation('book', 'chapter:1');
    await store.save('book', synthetic(22), filename: 'Two.epub');
    final entry = (await store.read('book'))!;
    expect(entry.filename, 'Two.epub');
    expect(entry.bytes.last, 22);
    expect(entry.location, isNull);
    await store.delete('book');
    await store.delete('book');
    expect(await store.contains('book'), isFalse);
    expect(await store.read('book'), isNull);
  });

  test(
    'reject invalid ZIP and oversized position without touching data',
    () async {
      await store.save('book', synthetic(11), filename: 'One.epub');
      await store.updateLocation('book', 'old');
      await expectLater(
        store.save('book', Uint8List(5), filename: 'Bad.epub'),
        throwsFormatException,
      );
      await expectLater(
        store.updateLocation('book', List.filled(3000, 'é').join()),
        throwsArgumentError,
      );
      expect((await store.read('book'))!.location, 'old');
      expect((await store.read('book'))!.bytes.last, 11);
    },
  );
}

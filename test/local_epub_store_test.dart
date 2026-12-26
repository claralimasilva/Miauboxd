import 'dart:convert';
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

  test('HTML and EPUB share local storage without a schema change', () async {
    final bytes = Uint8List.fromList(utf8.encode('<p>Capítulo em HTML.</p>'));
    await store.save('html', bytes, filename: 'Fanfic.HTM');
    await store.updateLocation('html', 'epub-v1:2');
    await store.save(
      'epub',
      synthetic(10),
      filename: 'Livro.epub',
      numberedPages: 42,
    );
    await store.close();

    final read = (await store.read('html'))!;
    expect(read.filename, 'Fanfic.HTM');
    expect((await store.pagination('html'))?.filename, 'Fanfic.HTM');
    expect((await store.pagination('html'))?.numberedPages, isNull);
    expect((await store.pagination('epub'))?.numberedPages, 42);
    expect(read.location, 'epub-v1:2');
    expect(read.bytes, orderedEquals(bytes));
    expect((await store.read('epub'))!.filename, 'Livro.epub');

    await store.save('html', synthetic(20), filename: 'Outro.epub');
    expect((await store.read('html'))!.location, isNull);
  });

  test('stores only an opted-in cover and clears it on replacement', () async {
    final cover = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
    await store.save('book', synthetic(11), filename: 'One.epub', cover: cover);
    expect(await store.readCover('book'), orderedEquals(cover));
    await store.save('book', synthetic(11), filename: 'Other.epub');
    expect(await store.readCover('book'), isNull);
  });

  test(
    'custom fanfic cover is separate from the ebook and scoped key',
    () async {
      final cover = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      await store.writeFanficCover('owner-a:book', cover);
      expect(await store.readFanficCover('owner-a:book'), orderedEquals(cover));
      expect(await store.readFanficCover('owner-b:book'), isNull);
      expect(await store.contains('owner-a:book'), isFalse);

      final book = synthetic(11);
      await store.save('owner-a:book', book, filename: 'Fanfic.epub');
      await store.updateLocation('owner-a:book', 'chapter:2');
      await store.close();
      expect(await store.readFanficCover('owner-a:book'), orderedEquals(cover));
      await store.writeFanficCover('owner-a:book', null);
      expect(await store.readFanficCover('owner-a:book'), isNull);
      final entry = (await store.read('owner-a:book'))!;
      expect(entry.bytes, orderedEquals(book));
      expect(entry.location, 'chapter:2');
    },
  );

  test(
    'header exposes file size and guarded removal keeps separate covers',
    () async {
      final key = 'owner-a:book';
      final bytes = synthetic(11);
      await store.save(key, bytes, filename: 'One.epub');
      await store.updateLocation(key, 'chapter:1');
      await store.writeBookCover(key, Uint8List.fromList([1, 2]));
      await store.writeFanficCover(key, Uint8List.fromList([3, 4]));
      await store.save('owner-b:book', synthetic(22), filename: 'One.epub');
      final header = (await store.header(key))!;
      expect(header.byteCount, bytes.length);
      expect(header.filename, 'One.epub');
      expect(header.attachmentToken, isNotEmpty);
      expect(
        await store.deleteIfUnchanged(
          key,
          header.attachmentToken,
          current: () async => true,
        ),
        isTrue,
      );
      expect(await store.header(key), isNull);
      expect(await store.read(key), isNull);
      expect(await store.readBookCover(key), orderedEquals([1, 2]));
      expect(await store.readFanficCover(key), orderedEquals([3, 4]));
      expect(await store.contains('owner-b:book'), isTrue);
    },
  );

  test(
    'replacement with same filename and size cannot be removed by old consent',
    () async {
      await store.save('book', synthetic(11), filename: 'One.epub');
      final old = (await store.header('book'))!;
      await store.save('book', synthetic(22), filename: 'One.epub');
      await store.updateLocation('book', 'new');
      final replacement = (await store.header('book'))!;
      expect(replacement.byteCount, old.byteCount);
      expect(replacement.attachmentToken, isNot(old.attachmentToken));
      expect(
        await store.deleteIfUnchanged(
          'book',
          old.attachmentToken,
          current: () async => true,
        ),
        isFalse,
      );
      expect((await store.read('book'))!.bytes.last, 22);
      expect(
        await store.updateLocation(
          'book',
          'stale',
          expectedAttachmentToken: old.attachmentToken,
        ),
        isFalse,
      );
      expect((await store.read('book'))!.location, 'new');
    },
  );

  test('account change during deletion rolls back file and locator', () async {
    await store.save('book', synthetic(11), filename: 'One.epub');
    await store.updateLocation('book', 'old');
    final header = (await store.header('book'))!;
    var checks = 0;
    expect(
      await store.deleteIfUnchanged(
        'book',
        header.attachmentToken,
        current: () async => ++checks == 1,
      ),
      isFalse,
    );
    expect(checks, 2);
    expect((await store.read('book'))!.location, 'old');
    expect(
      await store.deleteIfUnchanged(
        'book',
        header.attachmentToken,
        current: () async => false,
      ),
      isFalse,
    );
    expect(await store.contains('book'), isTrue);
  });

  test(
    'legacy v5 file receives a migration token and remains removable',
    () async {
      await store.save('book', synthetic(11), filename: 'Old.epub');
      await store.updateLocation('book', 'old');
      await store.close();
      final old = await databaseFactoryFfi.openDatabase('${temp.path}/epub.db');
      await old.execute('DROP TRIGGER epub_attachment_identity_insert');
      await old.execute(
        'ALTER TABLE epub_documents DROP COLUMN kosync_baseline',
      );
      await old.execute(
        'ALTER TABLE epub_documents DROP COLUMN kosync_reader_lease',
      );
      await old.execute(
        'ALTER TABLE epub_documents DROP COLUMN attachment_token',
      );
      await old.setVersion(5);
      await old.close();
      final header = (await store.header('book'))!;
      expect(header.attachmentToken, isNotEmpty);
      expect((await store.read('book'))!.location, 'old');
      expect(
        await store.deleteIfUnchanged(
          'book',
          header.attachmentToken,
          current: () async => true,
        ),
        isTrue,
      );
    },
  );

  test(
    'old writer without token cannot reuse a migrated attachment identity',
    () async {
      final bytes = Uint8List.fromList([0x50, 0x4b, 0x03, 0x04]);
      await store.save('book', bytes, filename: 'One.epub');
      final consent = (await store.header('book'))!;
      await store.close();
      final legacy = await databaseFactoryFfi.openDatabase(
        '${temp.path}/epub.db',
      );
      await legacy.execute('PRAGMA foreign_keys = ON');
      final id = (await legacy.query(
        'epub_documents',
        columns: ['id'],
      )).single['id'];
      await legacy.transaction((txn) async {
        await txn.delete('epub_documents', where: 'id = ?', whereArgs: [id]);
        await txn.insert('epub_documents', {
          'id': id,
          'filename': 'One.epub',
          'byte_count': bytes.length,
        });
        await txn.insert('epub_chunks', {
          'document_id': id,
          'sequence': 0,
          'data': bytes,
        });
      });
      await legacy.close();
      expect(
        (await store.header('book'))!.attachmentToken,
        isNot(consent.attachmentToken),
      );
      expect(
        await store.deleteIfUnchanged(
          'book',
          consent.attachmentToken,
          current: () async => true,
        ),
        isFalse,
      );
      expect(await store.contains('book'), isTrue);
    },
  );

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

  test(
    'ordinary covers are private, separate from fanfic and ebook, and bounded',
    () async {
      final photo = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      await store.writeBookCover('owner-a:book', photo);
      await store.writeFanficCover(
        'owner-a:book',
        Uint8List.fromList([1, 2, 3]),
      );
      expect(await store.readBookCover('owner-a:book'), orderedEquals(photo));
      expect(await store.readBookCover('owner-b:book'), isNull);
      expect(await store.existingBookCovers(['owner-a:book', 'owner-b:book']), {
        'owner-a:book',
      });
      expect(
        await store.readFanficCover('owner-a:book'),
        orderedEquals([1, 2, 3]),
      );
      expect(await store.contains('owner-a:book'), isFalse);
      await expectLater(
        store.writeBookCover(
          'owner-a:book',
          Uint8List(LocalEpubStore.maxCoverBytes + 1),
        ),
        throwsFormatException,
      );
      expect(await store.readBookCover('owner-a:book'), orderedEquals(photo));
      await store.save('owner-a:book', synthetic(11), filename: 'Book.epub');
      await store.updateLocation('owner-a:book', 'chapter:2');
      await store.close();
      expect(await store.readBookCover('owner-a:book'), orderedEquals(photo));
      await store.writeBookCover('owner-a:book', null);
      expect(await store.readBookCover('owner-a:book'), isNull);
      expect(
        await store.readFanficCover('owner-a:book'),
        orderedEquals([1, 2, 3]),
      );
      expect((await store.read('owner-a:book'))?.location, 'chapter:2');
    },
  );

  test(
    'v4 database migrates without changing existing cover and ebook',
    () async {
      final key = 'owner-a:book';
      final oldCover = Uint8List.fromList([1, 2, 3]);
      await store.writeFanficCover(key, oldCover);
      await store.save(key, synthetic(11), filename: 'Old.epub');
      await store.close();
      // Reproduce the v4 schema, including all columns added since v4.
      final old = await databaseFactoryFfi.openDatabase('${temp.path}/epub.db');
      await old.execute('DROP TABLE local_book_covers');
      await old.execute('DROP TRIGGER epub_attachment_identity_insert');
      await old.execute(
        'ALTER TABLE epub_documents DROP COLUMN kosync_baseline',
      );
      await old.execute(
        'ALTER TABLE epub_documents DROP COLUMN kosync_reader_lease',
      );
      await old.execute(
        'ALTER TABLE epub_documents DROP COLUMN attachment_token',
      );
      await old.setVersion(4);
      await old.close();
      expect(await store.readFanficCover(key), orderedEquals(oldCover));
      expect(await store.contains(key), isTrue);
      expect(await store.readBookCover(key), isNull);
      await store.writeBookCover(key, Uint8List.fromList([4, 5, 6]));
      expect(await store.readBookCover(key), orderedEquals([4, 5, 6]));
    },
  );
  test('v6 preserves attachment identity with no KOSync baseline', () async {
    const id = 'owner-a:book';
    const location = 'epub-v1:2';
    final bytes = synthetic(11);
    await store.save(id, bytes, filename: 'Old.epub');
    await store.updateLocation(id, location);
    final token = (await store.header(id))!.attachmentToken;
    await store.close();

    final old = await databaseFactoryFfi.openDatabase('${temp.path}/epub.db');
    await old.execute('ALTER TABLE epub_documents DROP COLUMN kosync_baseline');
    await old.execute(
      'ALTER TABLE epub_documents DROP COLUMN kosync_reader_lease',
    );
    await old.setVersion(6);
    await old.close();

    final migrated = (await store.read(id))!;
    expect(migrated.attachmentToken, token);
    expect(migrated.location, location);
    expect(migrated.bytes, orderedEquals(bytes));
    final lease = (await store.beginKoSyncReader(id, token, location))!;
    expect(lease.baseline, isNull);
    expect(await store.koSyncReaderCurrent(id, token, lease.lease), isTrue);
  });
  test('clean KOSync marker is consumed and leases never survive interference', () async {
    const id = 'owner-a:book';
    const location = 'epub-v1:2';
    await store.save(id, synthetic(11), filename: 'One.epub');
    await store.updateLocation(id, location);
    final token = (await store.header(id))!.attachmentToken;
    final first = (await store.beginKoSyncReader(id, token, location))!;
    expect(first.baseline, isNull);
    expect(store.koSyncLeaseGenerationCurrent(id, first.generation), isTrue);
    expect(
      await store.finishKoSyncReader(
        id,
        token,
        first.lease,
        cleanLocation: location,
        cleanBaseline: 'fixture',
      ),
      isTrue,
    );
    await store.close();
    final second = (await store.beginKoSyncReader(id, token, location))!;
    expect(second.baseline, 'fixture');
    final claiming = store.beginKoSyncReader(id, token, location);
    // The old reader is invalidated before the database transaction completes.
    expect(store.koSyncLeaseGenerationCurrent(id, second.generation), isFalse);
    final concurrent = (await claiming)!;
    expect(
      store.koSyncLeaseGenerationCurrent(id, concurrent.generation),
      isTrue,
    );
    expect(concurrent.baseline, isNull);
    expect(await store.koSyncReaderCurrent(id, token, second.lease), isFalse);
    expect(
      await store.updateLocation(
        id,
        'epub-v1:9',
        expectedAttachmentToken: token,
        koSyncReaderLease: second.lease,
      ),
      isFalse,
    );
    expect((await store.read(id))!.location, location);
    expect(
      await store.koSyncReaderCurrent(id, token, concurrent.lease),
      isTrue,
    );
    expect(
      await store.finishKoSyncReader(
        id,
        token,
        second.lease,
        cleanLocation: location,
        cleanBaseline: 'stale',
      ),
      isFalse,
    );
    final updating = store.updateLocation(id, location);
    expect(
      store.koSyncLeaseGenerationCurrent(id, concurrent.generation),
      isFalse,
    );
    await updating;
    expect(
      await store.koSyncReaderCurrent(id, token, concurrent.lease),
      isFalse,
    );
    final crashed = (await store.beginKoSyncReader(id, token, location))!;
    expect(crashed.baseline, isNull);
    await store.close();
    final reopened = (await store.beginKoSyncReader(id, token, location))!;
    expect(reopened.baseline, isNull);
    final replacing = store.save(id, synthetic(22), filename: 'Other.epub');
    expect(
      store.koSyncLeaseGenerationCurrent(id, reopened.generation),
      isFalse,
    );
    await replacing;
    expect(
      await store.finishKoSyncReader(
        id,
        token,
        reopened.lease,
        cleanLocation: location,
        cleanBaseline: 'wrong',
      ),
      isFalse,
    );
    expect(
      await store.beginKoSyncReader('owner-b:book', token, location),
      isNull,
    );
  });
}

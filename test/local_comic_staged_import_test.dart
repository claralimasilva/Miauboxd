import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/local_comic_actions.dart';
import 'package:miauboxd/local_comic_archive_backing.dart';
import 'package:miauboxd/local_comic_archive_native.dart';
import 'package:miauboxd/local_comic_attachment.dart';
import 'package:miauboxd/local_comic_import.dart';
import 'package:miauboxd/local_comic_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List _syntheticPng({int side = 535, bool monochrome = false}) {
  // The large-pixel fixture uses valid 1-bit grayscale PNG scanlines. Its
  // compressed bytes stay small even though the real codec decodes 4 MP.
  final stride = monochrome ? 1 + (side + 7) ~/ 8 : side * 3 + 1;
  final pixels = Uint8List(stride * side);
  if (!monochrome) {
    final random = Random(2026);
    for (var row = 0; row < side; row++) {
      final start = row * stride;
      for (var i = 1; i < stride; i++) {
        pixels[start + i] = random.nextInt(256);
      }
    }
  }
  final header = ByteData(13)
    ..setUint32(0, side)
    ..setUint32(4, side)
    ..setUint8(8, monochrome ? 1 : 8)
    ..setUint8(9, monochrome ? 0 : 2);
  List<int> chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    return [
      ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
      ...body,
      ...(ByteData(4)..setUint32(0, getCrc32(body))).buffer.asUint8List(),
    ];
  }

  return (BytesBuilder(copy: false)
        ..add([137, 80, 78, 71, 13, 10, 26, 10])
        ..add(chunk('IHDR', header.buffer.asUint8List()))
        ..add(chunk('IDAT', zlib.encode(pixels)))
        ..add(chunk('IEND', [])))
      .takeBytes();
}

/// Stream a ZIP fixture to disk; only one synthetic page and central metadata
/// are in memory. No real comic or 100+ MiB fixture checked into the repo.
File _storedZip(
  File file,
  Uint8List page,
  List<String> names, {
  bool badCrc = false,
}) {
  final handle = file.openSync(mode: FileMode.write);
  final directory = BytesBuilder(copy: false);
  final crc = getCrc32(page);
  try {
    for (final (index, name) in names.indexed) {
      final nameBytes = utf8.encode(name);
      final offset = handle.positionSync();
      final declaredCrc = badCrc && index == names.length - 1 ? crc ^ 1 : crc;
      final local = ByteData(30)
        ..setUint32(0, 0x04034b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(6, 0x0800, Endian.little)
        ..setUint32(14, declaredCrc, Endian.little)
        ..setUint32(18, page.length, Endian.little)
        ..setUint32(22, page.length, Endian.little)
        ..setUint16(26, nameBytes.length, Endian.little);
      handle.writeFromSync(local.buffer.asUint8List());
      handle.writeFromSync(nameBytes);
      handle.writeFromSync(page);
      final central = ByteData(46)
        ..setUint32(0, 0x02014b50, Endian.little)
        ..setUint16(4, 20, Endian.little)
        ..setUint16(6, 20, Endian.little)
        ..setUint16(8, 0x0800, Endian.little)
        ..setUint32(16, declaredCrc, Endian.little)
        ..setUint32(20, page.length, Endian.little)
        ..setUint32(24, page.length, Endian.little)
        ..setUint16(28, nameBytes.length, Endian.little)
        ..setUint32(42, offset, Endian.little);
      directory.add(central.buffer.asUint8List());
      directory.add(nameBytes);
    }
    final start = handle.positionSync();
    final central = directory.takeBytes();
    handle.writeFromSync(central);
    final end = ByteData(22)
      ..setUint32(0, 0x06054b50, Endian.little)
      ..setUint16(8, names.length, Endian.little)
      ..setUint16(10, names.length, Endian.little)
      ..setUint32(12, central.length, Endian.little)
      ..setUint32(16, start, Endian.little);
    handle.writeFromSync(end.buffer.asUint8List());
    handle.flushSync();
    return file;
  } finally {
    handle.closeSync();
  }
}

class _ObservedBacking implements ComicArchiveBacking {
  _ObservedBacking(this.inner);
  final ComicArchiveBacking inner;
  int peakRead = 0;
  int reads = 0;
  int disposed = 0;
  @override
  bool get diskBacked => inner.diskBacked;
  @override
  int get length => inner.length;
  @override
  Uint8List readAt(int offset, int length) {
    peakRead = max(peakRead, length);
    reads++;
    return inner.readAt(offset, length);
  }

  @override
  Future<void> checkCommitSpace(int expandedBytes) =>
      inner.checkCommitSpace(expandedBytes);

  @override
  Future<void> dispose() async {
    disposed++;
    await inner.dispose();
  }
}

ComicAttachmentScope _scope() => localComicScope(
  MediaEntry(
    id: 'fixture-comic',
    title: 'Quadrinho sintético',
    kind: MediaKind.book,
    platforms: const ['HQ'],
    favorite: true,
  )..ensureIncarnationId(),
  'account:fixture',
)!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory temp;
  late Directory stageRoot;
  late LocalComicStore store;
  _ObservedBacking? observed;
  var available = 4 * comicDiskExpandedBytes;
  bool active() => true;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('comic-staging-test-');
    stageRoot = Directory('${temp.path}/private-staging');
    store = LocalComicStore(
      factory: databaseFactoryFfi,
      path: '${temp.path}/comics.db',
    );
    observed = null;
    available = 4 * comicDiskExpandedBytes;
  });

  tearDown(() async {
    await observed?.dispose();
    await store.close();
    await temp.delete(recursive: true);
  });

  Future<ComicArchiveBacking?> factory({
    required int fileSize,
    required Stream<List<int>> stream,
    required bool Function() current,
    void Function(int, int)? progress,
  }) async {
    final inner = await stageComicArchiveAt(
      stageRoot,
      fileSize: fileSize,
      stream: stream,
      current: current,
      availableBytes: () async => available,
      progress: progress,
    );
    return observed = _ObservedBacking(inner);
  }

  PickedComicChapterFile pick(File file) => (
    name: 'fixture.cbz',
    size: file.lengthSync(),
    readStream: file.openRead(),
  );

  test(
    '134 flat PNG pages over 102 MiB import without a full archive read',
    () async {
      final page = _syntheticPng();
      final file = _storedZip(File('${temp.path}/large.cbz'), page, [
        for (var i = 134; i >= 1; i--) '$i.png',
      ]);
      expect(file.lengthSync(), greaterThan(102 * 1024 * 1024));
      // A stale private staging directory from a previous process is reclaimed.
      final stale = Directory('${stageRoot.path}/stage-stale')
        ..createSync(recursive: true);
      File('${stale.path}/archive.zip').writeAsBytesSync([1, 2, 3]);
      var samples = 0;
      var maxRss = ProcessInfo.currentRss;
      final archive = (await prepareLocalComicArchive(
        pick(file),
        stillCurrent: active,
        stageFactory: factory,
        progress: (phase, done, total) {
          if (phase == 'Verificando páginas') {
            samples++;
            maxRss = max(maxRss, ProcessInfo.currentRss);
          }
        },
      ))!;
      try {
        expect(stale.existsSync(), isFalse);
        expect(archive.pageCount, 134);
        expect(archive.pageName(1), '2.png');
        expect(archive.pageName(9), '10.png');
        expect(archive.suggestChapters(), isEmpty);
        expect(await archive.previewPage(0), page);
        expect(observed!.peakRead, lessThan(2 * 1024 * 1024));
        expect(samples, 134);
        // Actual RSS sampling is diagnostic (VM/codec allocator varies); the
        // hard assertion is the maximum region the ZIP backing ever returns.
        expect(maxRss, greaterThan(0));
        final scope = _scope();
        expect(
          await store.saveArchive(
            scope,
            archive: archive,
            chapters: [(start: 1, title: 'Obra completa')],
            current: active,
          ),
          isTrue,
        );
        final chapter = (await store.chapters(scope)).single;
        expect(chapter.pages, 134);
        final reopened = (await store.openChapter(
          scope,
          chapter,
          current: active,
        ))!;
        expect(await reopened.loadPage(133), page);
        expect(observed!.peakRead, lessThan(2 * 1024 * 1024));
        expect(observed!.reads, greaterThan(134));
      } finally {
        await archive.dispose();
      }
      expect(observed!.disposed, 1);
      expect(stageRoot.listSync(), isEmpty);
      expect(file.existsSync(), isTrue);
    },
  );

  test('cancel copy, reject bad CRC, traversal and duplicate names; clean private stage', () async {
    final page = _syntheticPng(side: 32);
    final valid = _storedZip(File('${temp.path}/first.cbz'), page, [
      '1.png',
      '2.png',
    ]);
    var current = true;
    expect(
      await prepareLocalComicArchive(
        pick(valid),
        stillCurrent: () => current,
        stageFactory: factory,
        progress: (_, _, _) => current = false,
      ),
      isNull,
    );
    expect(stageRoot.listSync(), isEmpty);
    expect(valid.existsSync(), isTrue);
    for (final (names, badCrc) in <(List<String>, bool)>[
      (['1.png', '2.png'], true),
      (['../1.png'], false),
      (['a.png', 'A.png'], false),
    ]) {
      final file = _storedZip(
        File('${temp.path}/bad.cbz'),
        page,
        names,
        badCrc: badCrc,
      );
      await expectLater(
        prepareLocalComicArchive(
          pick(file),
          stillCurrent: active,
          stageFactory: factory,
        ),
        throwsFormatException,
      );
      expect(stageRoot.listSync(), isEmpty);
    }
  });

  test('stale private stages are cleaned before checking free space', () async {
    final page = _syntheticPng(side: 16);
    final file = _storedZip(File('${temp.path}/recover.cbz'), page, ['1.png']);
    final stale = Directory('${stageRoot.path}/stage-crashed')
      ..createSync(recursive: true);
    File('${stale.path}/archive.zip').writeAsBytesSync([1, 2, 3]);
    final unrelated = File('${stageRoot.path}/keep.txt')
      ..writeAsStringSync('keep');
    var checks = 0;
    Future<ComicArchiveBacking?> reclaimFactory({
      required int fileSize,
      required Stream<List<int>> stream,
      required bool Function() current,
      void Function(int, int)? progress,
    }) async => stageComicArchiveAt(
      stageRoot,
      fileSize: fileSize,
      stream: stream,
      current: current,
      availableBytes: () async {
        checks++;
        return stale.existsSync() ? 0 : available;
      },
      progress: progress,
    );
    final archive = (await prepareLocalComicArchive(
      pick(file),
      stillCurrent: active,
      stageFactory: reclaimFactory,
    ))!;
    try {
      expect(stale.existsSync(), isFalse);
      expect(unrelated.readAsStringSync(), 'keep');
      expect(checks, 2);
      expect(await archive.previewPage(0), page);
    } finally {
      await archive.dispose();
    }
    expect(stageRoot.listSync().map((entity) => entity.path), [unrelated.path]);
  });

  test(
    '134 valid 4 MP scans pass staged preflight and sequential decode',
    () async {
      const side = 2000;
      final page = _syntheticPng(side: side, monochrome: true);
      final file = _storedZip(File('${temp.path}/aggregate.cbz'), page, [
        for (var i = 134; i >= 1; i--) '$i.png',
      ]);
      expect(134 * side * side, greaterThan(512 * 1000 * 1000));

      // Cancellation remains responsive after crossing the former aggregate
      // limit. All headers are checked before any codec allocation.
      var current = true;
      var cancelledHeaders = 0;
      var cancelledDecodes = 0;
      expect(
        await prepareLocalComicArchive(
          pick(file),
          stillCurrent: () => current,
          stageFactory: factory,
          progress: (phase, done, _) {
            if (phase == 'Conferindo dimensões') {
              cancelledHeaders = done;
              if (done == 130) current = false;
            }
            if (phase == 'Verificando páginas') cancelledDecodes = done;
          },
        ),
        isNull,
      );
      expect(cancelledHeaders, 130);
      expect(cancelledDecodes, 0);
      expect(stageRoot.listSync(), isEmpty);

      var headers = 0;
      var decoded = 0;
      final archive = (await prepareLocalComicArchive(
        pick(file),
        stillCurrent: active,
        stageFactory: factory,
        progress: (phase, done, total) {
          expect(total, greaterThan(0));
          if (phase == 'Conferindo dimensões') headers = done;
          if (phase == 'Verificando páginas') {
            expect(headers, 134);
            decoded = done;
          }
        },
      ))!;
      try {
        expect(archive.pageCount, 134);
        expect(headers, 134);
        expect(decoded, 134);
        expect(archive.pageName(0), '1.png');
        expect(archive.pageName(133), '134.png');
        expect(await archive.previewPage(133), page);
        expect(observed!.peakRead, lessThan(2 * 1024 * 1024));
        final scope = _scope();
        expect(
          await store.saveArchive(
            scope,
            archive: archive,
            chapters: [(start: 1, title: 'Obra completa')],
            current: active,
          ),
          isTrue,
        );
        expect((await store.chapters(scope)).single.pages, 134);
      } finally {
        await archive.dispose();
      }
      expect(stageRoot.listSync(), isEmpty);

      // The memory-only importer keeps its independent 256 MP ceiling.
      await expectLater(
        importLocalComicChapter(
          workId: 'fixture',
          chapterId: 'memory',
          fileName: 'aggregate.cbz',
          readStream: file.openRead(),
          fileSize: file.lengthSync(),
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('limite de pixels'),
          ),
        ),
      );
    },
  );

  test(
    'staged preflight still rejects a page above 12 MP before decoding',
    () async {
      final page = _syntheticPng(side: 16);
      ByteData.sublistView(page)
        ..setUint32(16, 4001)
        ..setUint32(20, 3000)
        ..setUint32(29, getCrc32(Uint8List.sublistView(page, 12, 29)));
      final file = _storedZip(File('${temp.path}/oversize.cbz'), page, [
        '1.png',
      ]);
      var decoded = 0;
      await expectLater(
        prepareLocalComicArchive(
          pick(file),
          stillCurrent: active,
          stageFactory: factory,
          progress: (phase, done, _) {
            if (phase == 'Verificando páginas') decoded = done;
          },
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('12 megapixels por página'),
          ),
        ),
      );
      expect(decoded, 0);
      expect(stageRoot.listSync(), isEmpty);
    },
  );

  test('staged ZIP rejects the 257th page before decode', () async {
    final page = _syntheticPng(side: 16);
    final file = _storedZip(File('${temp.path}/too-many.cbz'), page, [
      for (var i = 1; i <= 257; i++) '$i.png',
    ]);
    var decoded = 0;
    await expectLater(
      prepareLocalComicArchive(
        pick(file),
        stillCurrent: active,
        stageFactory: factory,
        progress: (phase, done, _) {
          if (phase == 'Verificando páginas') decoded = done;
        },
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('mais de 256 páginas'),
        ),
      ),
    );
    expect(decoded, 0);
    expect(stageRoot.listSync(), isEmpty);
  });

  test(
    'actual stream size disagreement or insufficient disk leaves no stage',
    () async {
      final page = _syntheticPng(side: 16);
      final file = _storedZip(File('${temp.path}/test.cbz'), page, ['1.png']);
      available = 0;
      await expectLater(
        prepareLocalComicArchive(
          pick(file),
          stillCurrent: active,
          stageFactory: factory,
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Espaço livre insuficiente'),
          ),
        ),
      );
      available = 4 * comicDiskExpandedBytes;
      await expectLater(
        prepareLocalComicArchive(
          (
            name: 'fixture.cbz',
            size: file.lengthSync() + 1,
            readStream: file.openRead(),
          ),
          stillCurrent: active,
          stageFactory: factory,
        ),
        throwsFormatException,
      );
      expect(stageRoot.listSync(), isEmpty);
      await expectLater(
        prepareLocalComicArchive(
          (
            name: 'fixture.cbz',
            size: file.lengthSync() - 1,
            readStream: file.openRead(),
          ),
          stillCurrent: active,
          stageFactory: factory,
        ),
        throwsFormatException,
      );
      expect(stageRoot.listSync(), isEmpty);
    },
  );

  test('deflated page works and post-copy disk budget is checked', () async {
    final page = _syntheticPng(side: 20);
    final file = File('${temp.path}/compressed.cbz')
      ..writeAsBytesSync(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.bytes('1.png', page)),
        ),
      );
    var checks = 0;
    Future<ComicArchiveBacking?> lowAfterCopy({
      required int fileSize,
      required Stream<List<int>> stream,
      required bool Function() current,
      void Function(int, int)? progress,
    }) async => stageComicArchiveAt(
      stageRoot,
      fileSize: fileSize,
      stream: stream,
      current: current,
      availableBytes: () async => ++checks == 1 ? available : 0,
      progress: progress,
    );
    await expectLater(
      prepareLocalComicArchive(
        pick(file),
        stillCurrent: active,
        stageFactory: lowAfterCopy,
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Espaço livre insuficiente'),
        ),
      ),
    );
    expect(checks, 2);
    expect(stageRoot.listSync(), isEmpty);
    final archive = (await prepareLocalComicArchive(
      pick(file),
      stillCurrent: active,
      stageFactory: factory,
    ))!;
    try {
      expect(await archive.previewPage(0), page);
      final scope = _scope();
      available = 0;
      await expectLater(
        store.saveArchive(
          scope,
          archive: archive,
          chapters: [(start: 1, title: 'Não salvar')],
          current: active,
        ),
        throwsFormatException,
      );
      expect(await store.chapters(scope), isEmpty);
    } finally {
      await archive.dispose();
    }
    expect(stageRoot.listSync(), isEmpty);
  });

  test('cancel in validation or SQL insert preserves previous chapter and cleans stage', () async {
    final page = _syntheticPng(side: 16);
    final file = _storedZip(File('${temp.path}/valid.cbz'), page, [
      '1.png',
      '2.png',
      '3.png',
    ]);
    var current = true;
    expect(
      await prepareLocalComicArchive(
        pick(file),
        stillCurrent: () => current,
        stageFactory: factory,
        progress: (phase, done, _) {
          if (phase == 'Verificando páginas' && done == 1) current = false;
        },
      ),
      isNull,
    );
    expect(stageRoot.listSync(), isEmpty);
    current = true;
    final scope = _scope();
    final old = (await prepareLocalComicArchive(
      pick(file),
      stillCurrent: active,
      stageFactory: factory,
    ))!;
    try {
      expect(
        await store.saveArchive(
          scope,
          archive: old,
          chapters: [(start: 1, title: 'Anterior')],
          current: active,
        ),
        isTrue,
      );
    } finally {
      await old.dispose();
    }
    final token = (await store.chapters(scope)).single.token;
    final next = (await prepareLocalComicArchive(
      pick(file),
      stillCurrent: () => current,
      stageFactory: factory,
    ))!;
    try {
      expect(
        await store.saveArchive(
          scope,
          archive: next,
          chapters: [
            (start: 1, title: 'Primeiro'),
            (start: 2, title: 'Segundo'),
          ],
          current: () => current,
          progress: (phase, done, _) {
            if (phase == 'Salvando páginas' && done == 1) current = false;
          },
        ),
        isFalse,
      );
      expect((await store.chapters(scope)).single.token, token);
      await expectLater(next.previewPage(0), throwsA(anything));
    } finally {
      await next.dispose();
    }
    expect(stageRoot.listSync(), isEmpty);
  });

  testWidgets('narrow details shows inline size error and explicit retry', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    var picks = 0;
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: LocalComicActions(
              store: store,
              changes: changes,
              contextCurrent: active,
              scope: () => null,
              authorize: () async => true,
              prepare: () async => _scope(),
              picker: () async {
                picks++;
                if (picks != 1) return null;
                return (
                  name: 'large.cbz',
                  size: 102 * 1024 * 1024,
                  readStream: Stream<List<int>>.multi((controller) {
                    reads++;
                    controller.close();
                  }),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar ZIP ou CBZ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('102.0 MiB'), findsOneWidget);
    expect(find.textContaining('48.0 MiB'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Escolher outro arquivo'), findsOneWidget);
    expect(reads, 0);
    await tester.tap(find.text('Escolher outro arquivo'));
    await tester.pumpAndSettle();
    expect(picks, 2);
    expect(find.text('Importar ZIP ou CBZ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

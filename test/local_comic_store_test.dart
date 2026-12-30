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
import 'package:miauboxd/library_repository.dart';
import 'package:miauboxd/library_store.dart';
import 'package:miauboxd/local_comic_actions.dart';
import 'package:miauboxd/local_comic_import_plan.dart';
import 'package:miauboxd/local_comic_attachment.dart';
import 'package:miauboxd/local_comic_reader.dart';
import 'package:miauboxd/local_comic_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _page2 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAMAAAAHCAAAAADo0qh1AAAADklEQVR4nGNoaGhgwIEBkxwKgWZ6pKYAAAAASUVORK5CYII=',
);
final _page10 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAkAAAACCAAAAACvPakPAAAADklEQVR4nGNogAEGOAsAWhQJAbISPYcAAAAASUVORK5CYII=',
);

List<int> _zip(List<int> page10) => ZipEncoder().encode(
  Archive()
    ..addFile(ArchiveFile.bytes('10.png', page10))
    ..addFile(ArchiveFile.bytes('2.png', _page2)),
);

final _cbz = _zip(_page10);

Uint8List _largePng() {
  const width = 384;
  const height = 384;
  final random = Random(2026);
  final pixels = Uint8List((width * 3 + 1) * height);
  for (var row = 0; row < height; row++) {
    final start = row * (width * 3 + 1);
    for (var i = 1; i <= width * 3; i++) {
      pixels[start + i] = random.nextInt(256);
    }
  }
  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  List<int> chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    return [
      ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
      ...body,
      ...(ByteData(4)..setUint32(0, getCrc32(body))).buffer.asUint8List(),
    ];
  }

  return (BytesBuilder()
        ..add([137, 80, 78, 71, 13, 10, 26, 10])
        ..add(chunk('IHDR', header.buffer.asUint8List()))
        ..add(chunk('IDAT', zlib.encode(pixels)))
        ..add(chunk('IEND', [])))
      .takeBytes();
}

Future<PickedComicChapterFile?> _pick() async =>
    (name: 'synthetic.cbz', size: _cbz.length, readStream: Stream.value(_cbz));

MediaEntry _work({String edition = '2026'}) => MediaEntry(
  id: 'test-comic',
  title: 'Quadrinho de teste',
  kind: MediaKind.book,
  platforms: const ['Mangá'],
  bookEditionYear: edition,
  favorite: true,
);

const _owner = 'account:synthetic-owner';
bool _active() => true;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory temp;
  late LocalComicStore comics;
  late String path;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('miauboxd-comics-');
    path = '${temp.path}/comics.db';
    comics = LocalComicStore(factory: databaseFactoryFfi, path: path);
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await comics.close();
    await temp.delete(recursive: true);
  });

  Future<PreparedComicArchive> prepareNames(
    List<String> names, {
    bool Function() current = _active,
  }) async {
    final archive = Archive();
    for (final name in names) {
      archive.addFile(ArchiveFile.bytes(name, _page2));
    }
    final bytes = ZipEncoder().encode(archive);
    return (await prepareLocalComicArchive((
      name: 'synthetic.cbz',
      size: bytes.length,
      readStream: Stream.value(bytes),
    ), stillCurrent: current))!;
  }

  test('134 flat pages remain one whole work and naturally sorted', () async {
    final archive = await prepareNames([
      for (var i = 134; i >= 1; i--) '$i.png',
    ]);
    expect(archive.pageCount, 134);
    expect(archive.pageName(1), '2.png');
    expect(archive.pageName(9), '10.png');
    expect(archive.suggestChapters(), isEmpty);
    final scope = localComicScope(_work()..ensureIncarnationId(), _owner)!;
    expect(
      await comics.saveArchive(
        scope,
        archive: archive,
        chapters: [(start: 1, title: 'Obra completa')],
        current: _active,
      ),
      isTrue,
    );
    expect((await comics.chapters(scope)).single.pages, 134);
  });

  test(
    'only explicit folders or chapter/page names suggest divisions',
    () async {
      final folders = await prepareNames([
        'Volume/Cap 10/1.png',
        'Volume/Cap 2/10.png',
        'Volume/Cap 2/2.png',
      ]);
      expect(folders.suggestChapters(), [
        (start: 1, title: 'Volume/Cap 2'),
        (start: 3, title: 'Volume/Cap 10'),
      ]);
      final names = await prepareNames([
        'chapter10-page1.png',
        'chapter2-page2.png',
        'chapter2-page10.png',
      ]);
      expect(names.suggestChapters(), [
        (start: 1, title: 'Capítulo 2'),
        (start: 3, title: 'Capítulo 10'),
      ]);
      final mixed = await prepareNames(['1.png', 'Cap 2/1.png']);
      expect(mixed.suggestChapters(), isEmpty);
      final justPages = await prepareNames(['001-02.png', '002-01.png']);
      expect(justPages.suggestChapters(), isEmpty);
      expect(
        () => folders.validateChapters([(start: 2, title: 'Sem primeira')]),
        throwsFormatException,
      );
      expect(
        () => folders.validateChapters([
          (start: 1, title: 'Duplicado'),
          (start: 2, title: 'duplicado'),
        ]),
        throwsFormatException,
      );
      expect(
        () => folders.validateChapters([
          (start: 1, title: 'Um'),
          (start: 1, title: 'Dois'),
        ]),
        throwsFormatException,
      );
      expect(
        () => folders.validateChapters([(start: 1, title: 'Inválido\nNome')]),
        throwsFormatException,
      );
    },
  );

  test('confirmed split persists ordered independent chapters', () async {
    final archive = await prepareNames(['10.png', '1.png', '2.png']);
    final scope = localComicScope(_work()..ensureIncarnationId(), _owner)!;
    expect(
      await comics.saveArchive(
        scope,
        archive: archive,
        chapters: [(start: 1, title: 'Primeiro'), (start: 3, title: 'Segundo')],
        current: _active,
      ),
      isTrue,
    );
    final chapters = await comics.chapters(scope);
    expect(chapters.map((c) => c.pages), [2, 1]);
    final first = (await comics.openChapter(
      scope,
      chapters.first,
      current: _active,
    ))!;
    final second = (await comics.openChapter(
      scope,
      chapters.last,
      current: _active,
    ))!;
    expect(first.descriptorAt(1).label, '2.png');
    expect(second.descriptorAt(0).label, '10.png');
    expect(
      first.identity.attachmentToken,
      isNot(second.identity.attachmentToken),
    );
    expect(
      await comics.chapters((
        owner: 'other',
        recordId: scope.recordId,
        incarnationId: scope.incarnationId,
        editionId: scope.editionId,
      )),
      isEmpty,
    );
  });

  test(
    'duplicate or failure in later chapter rolls back the entire archive',
    () async {
      final archive = await prepareNames(['1.png', '2.png']);
      final scope = localComicScope(_work()..ensureIncarnationId(), _owner)!;
      await comics.pickAndSave(
        scope,
        title: 'Original',
        current: _active,
        picker: _pick,
      );
      final existing = (await comics.chapters(scope)).single;
      await expectLater(
        comics.saveArchive(
          scope,
          archive: archive,
          chapters: [(start: 1, title: 'New'), (start: 2, title: 'Original')],
          current: _active,
        ),
        throwsFormatException,
      );
      final triggerDb = await databaseFactoryFfi.openDatabase(path);
      await triggerDb.execute("""
CREATE TRIGGER second_chapter_fails BEFORE INSERT ON comic_pages
WHEN (SELECT label FROM comic_chapters WHERE token = NEW.token) = 'Second'
BEGIN SELECT RAISE(ABORT, 'synthetic failure in second chapter'); END
""");
      await expectLater(
        comics.saveArchive(
          scope,
          archive: archive,
          chapters: [(start: 1, title: 'First'), (start: 2, title: 'Second')],
          current: _active,
        ),
        throwsA(anything),
      );
      expect((await comics.chapters(scope)).single.token, existing.token);
      expect(comics.replaced.value, isNull);
    },
  );

  test('scope invalidation while reviewing prevents any writes', () async {
    var current = true;
    final archive = await prepareNames([
      '1.png',
      '2.png',
    ], current: () => current);
    final scope = localComicScope(_work()..ensureIncarnationId(), _owner)!;
    current = false;
    expect(
      await comics.saveArchive(
        scope,
        archive: archive,
        chapters: [(start: 1, title: 'First'), (start: 2, title: 'Second')],
        current: () => current,
      ),
      isFalse,
    );
    expect(await comics.chapters(scope), isEmpty);
  });

  testWidgets(
    'import plan requires an explicit choice and cancel returns nothing',
    (tester) async {
      final archive = (await tester.runAsync(
        () => prepareNames(['1.png', '2.png']),
      ))!;
      final changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      List<ComicArchiveChapter>? result;
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showComicImportPlan(
                    context,
                    archive: archive,
                    changes: changes,
                    current: _active,
                  );
                  closed = true;
                },
                child: const Text('Testar'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Testar'));
      await tester.pumpAndSettle();
      expect(find.text('Obra completa'), findsOneWidget);
      expect(find.text('Separar em capítulos'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Importar'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Separar em capítulos'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Não identificamos capítulos'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(result, isNull);
    },
  );

  test('reopens the manifest, page, and marker after closing SQLite', () async {
    final work = _work()..ensureIncarnationId();
    final largePage = _largePng();
    expect(largePage.length, greaterThan(128 * 1024));
    final archive = _zip(largePage);
    final scope = localComicScope(work, _owner)!;
    expect(
      await comics.pickAndSave(
        scope,
        title: '1',
        current: _active,
        picker: () async => (
          name: 'synthetic.cbz',
          size: archive.length,
          readStream: Stream.value(archive),
        ),
      ),
      isTrue,
    );
    final chapter = (await comics.chapters(scope)).single;
    final reading = (await comics.openChapter(
      scope,
      chapter,
      current: _active,
    ))!;
    expect(reading.descriptorAt(0).label, '2.png');
    expect(reading.descriptorAt(1).label, '10.png');
    final lease = reading.begin(reading.identity);
    await reading.save(
      ComicReadingMarker(
        identity: reading.identity,
        pageIndex: 1,
        mode: ComicReadingMode.verticalScroll,
        pageFraction: .25,
        updatedAt: DateTime.utc(2026),
      ),
      lease,
    );
    await comics.close();
    comics = LocalComicStore(factory: databaseFactoryFfi, path: path);
    final reopened = (await comics.chapters(scope)).single;
    expect(reopened.token, chapter.token);
    final source = (await comics.openChapter(
      scope,
      reopened,
      current: _active,
    ))!;
    expect(await source.loadPage(1), largePage);
    expect(await source.loadPage(0), _page2);
    final restored = await source.load(
      source.identity,
      source.begin(source.identity),
    );
    expect(restored?.pageIndex, 1);
    expect(restored?.mode, ComicReadingMode.verticalScroll);
    expect(restored?.pageFraction, .25);
    expect(
      await comics.chapters(localComicScope(work, 'account:other')!),
      isEmpty,
    );
    final otherEdition = _work(edition: '2027')
      ..preserveIncarnationForEdit(work.incarnationId);
    expect(
      await comics.chapters(localComicScope(otherEdition, _owner)!),
      isEmpty,
    );
  });

  test(
    'cancelled or stale replacement leaves the original chapter intact',
    () async {
      final scope = localComicScope(_work()..ensureIncarnationId(), _owner)!;
      await comics.pickAndSave(
        scope,
        title: '1',
        current: _active,
        picker: _pick,
      );
      final original = (await comics.chapters(scope)).single;
      expect(
        await comics.pickAndSave(
          scope,
          title: original.title,
          current: _active,
          replacing: original,
          picker: () async => null,
        ),
        isFalse,
      );
      var current = true;
      Stream<List<int>> interrupted() async* {
        yield _cbz.sublist(0, 22);
        current = false;
        yield _cbz.sublist(22);
      }

      expect(
        await comics.pickAndSave(
          scope,
          title: original.title,
          replacing: original,
          current: () => current,
          picker: () async => (
            name: 'synthetic.cbz',
            size: _cbz.length,
            readStream: interrupted(),
          ),
        ),
        isFalse,
      );
      final source = (await comics.openChapter(
        scope,
        original,
        current: _active,
      ))!;
      expect(await source.loadPage(0), _page2);
      expect(comics.replaced.value, isNull);

      // Fail after the transaction has executed DELETE, then verify rollback.
      final triggerDb = await databaseFactoryFfi.openDatabase(path);
      await triggerDb.execute('''
CREATE TRIGGER test_import_fails BEFORE INSERT ON comic_pages BEGIN
  SELECT RAISE(ABORT, 'synthetic import failure');
END
''');
      await expectLater(
        comics.pickAndSave(
          scope,
          title: original.title,
          current: _active,
          replacing: original,
          picker: _pick,
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect((await comics.chapters(scope)).single.token, original.token);
      expect(await source.loadPage(0), _page2);
      expect(comics.replaced.value, isNull);
      await triggerDb.execute('DROP TRIGGER test_import_fails');

      await comics.pickAndSave(
        scope,
        title: original.title,
        current: _active,
        replacing: original,
        picker: _pick,
      );
      expect(comics.replaced.value, original.token);
      expect(
        await comics.openChapter(scope, original, current: _active),
        isNull,
      );
      expect(
        (await comics.chapters(scope)).single.token,
        isNot(original.token),
      );
      await expectLater(source.loadPage(0), throwsFormatException);
    },
  );

  testWidgets(
    'import action fits narrow work details and cancels file selection',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scope = localComicScope(_work()..ensureIncarnationId(), _owner)!;
      final changes = ValueNotifier(0);
      addTearDown(changes.dispose);
      var picked = 0;
      ComicAttachmentScope? prepared;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: LocalComicActions(
              store: comics,
              changes: changes,
              contextCurrent: _active,
              scope: () => prepared,
              authorize: () async => true,
              prepare: () async => prepared = scope,
              picker: () async {
                picked++;
                return null;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Importar ZIP ou CBZ'));
      await tester.pumpAndSettle();
      expect(picked, 1);
      expect(prepared, isNull);
      expect(find.text('Importar ZIP ou CBZ'), findsOneWidget);
      expect(find.text('Ler capítulos'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final reason in ['exclusão', 'troca de conta', 'substituição']) {
    testWidgets('leitor fecha e descarta as páginas após $reason', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final (library, repository, scope, chapter) = (await tester.runAsync(
        () async {
          comics = LocalComicStore(
            factory: databaseFactoryFfiNoIsolate,
            path: path,
          );
          final prefs = await SharedPreferences.getInstance();
          final library = await LibraryStore.open(
            prefs,
            factory: databaseFactoryFfiNoIsolate,
            path: '${temp.path}/library.db',
          );
          final repository = LibraryRepository(prefs, store: library);
          final work = _work();
          expect(await library.save([work]), isTrue);
          final id = await library.claimIncarnation(
            work.id,
            expectedRevision: library.revision,
            current: _active,
          );
          final stored = library.storedEntry(work.id)!;
          expect(stored.incarnationId, id);
          expect(stored.favorite, isTrue);
          final scope = localComicScope(stored, _owner)!;
          await comics.pickAndSave(
            scope,
            title: '1',
            current: _active,
            picker: _pick,
          );
          return (
            library,
            repository,
            scope,
            (await comics.chapters(scope)).single,
          );
        },
      ))!;
      addTearDown(library.close);
      final account = ValueNotifier(_owner);
      addTearDown(account.dispose);
      late BuildContext home;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              home = context;
              return const Scaffold(body: Text('Ficha'));
            },
          ),
        ),
      );
      ComicPageMemoryCache? activeCache;
      Object? openError;
      var closed = false;
      unawaited(
        openStoredComicReader(
          home,
          store: comics,
          scope: scope,
          chapter: chapter,
          changes: Listenable.merge([library.changes, account]),
          current: () =>
              account.value == scope.owner &&
              library.storedEntry(scope.recordId)?.incarnationId ==
                  scope.incarnationId,
          onCache: (value) => activeCache = value,
        ).then(
          (_) {
            closed = true;
          },
          onError: (Object error) {
            openError = error;
          },
        ),
      );
      for (
        var i = 0;
        i < 80 &&
            (activeCache?.cachedIndices.isEmpty ?? true) &&
            openError == null;
        i++
      ) {
        tester.binding.scheduleFrame();
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(openError, isNull);
      await tester.pumpAndSettle();
      expect(find.byType(ComicChapterReadingPage), findsOneWidget);
      final cache = activeCache!;
      expect(cache.cachedIndices, isNotEmpty);

      await tester.runAsync(() async {
        switch (reason) {
          case 'exclusão':
            expect(await library.save([]), isTrue);
            expect(cache.cachedByteCount, 0);
            final recreated = _work();
            expect(await repository.save([recreated]), isTrue);
            expect(recreated.incarnationId, isNot(scope.incarnationId));
            expect(
              await comics.chapters(localComicScope(recreated, _owner)!),
              isEmpty,
            );
          case 'troca de conta':
            account.value = 'account:another';
          case 'substituição':
            expect(
              await comics.pickAndSave(
                scope,
                title: chapter.title,
                current: _active,
                replacing: chapter,
                picker: _pick,
              ),
              isTrue,
            );
        }
        expect(cache.cachedIndices, isEmpty);
        expect(cache.cachedDecodedByteCount, 0);
      });
      tester.binding.scheduleFrame();
      await tester.pumpAndSettle();
      for (var i = 0; i < 40 && !closed; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(openError, isNull);
      expect(closed, isTrue);
      expect(find.byType(ComicChapterReadingPage), findsNothing);
      expect(find.text('Ficha'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}

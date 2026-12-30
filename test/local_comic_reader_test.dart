// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_comic_reader.dart';

/// Minimal valid 1x1 PNG (transparent pixel) for synthetic comic page fixtures.
final Uint8List _validPngBytes = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // signature
  0x00, 0x00, 0x00, 0x0D, // IHDR length
  0x49, 0x48, 0x44, 0x52, // IHDR
  0x00, 0x00, 0x00, 0x01, // width 1
  0x00, 0x00, 0x00, 0x01, // height 1
  0x08, 0x06, 0x00, 0x00, 0x00, // 8-bit RGBA
  0x1F, 0x15, 0xC4, 0x89, // IHDR CRC
  0x00, 0x00, 0x00, 0x0A, // IDAT length
  0x49, 0x44, 0x41, 0x54, // IDAT
  0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01,
  0x0D, 0x0A, 0x2D, 0xB4, // IDAT CRC
  0x00, 0x00, 0x00, 0x00, // IEND length
  0x49, 0x45, 0x4E, 0x44, // IEND
  0xAE, 0x42, 0x60, 0x82, // IEND CRC
]);

final _nonuniformPages = <(int, int, Uint8List)>[
  (
    3,
    7,
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAMAAAAHCAAAAADo0qh1AAAADklEQVR4nGNoaGhgwIEBkxwKgWZ6pKYAAAAASUVORK5CYII=',
    ),
  ),
  (
    9,
    2,
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAkAAAACCAAAAACvPakPAAAADklEQVR4nGNogAEGOAsAWhQJAbISPYcAAAAASUVORK5CYII=',
    ),
  ),
  (
    2,
    5,
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAIAAAAFCAAAAABK2GJAAAAADUlEQVR4nGNoaGBAQgAljwUBhu0ASAAAAABJRU5ErkJggg==',
    ),
  ),
];

class _SyntheticComicSource implements ComicChapterPageSource {
  _SyntheticComicSource({
    this.title = 'Capítulo Sintético 1',
    required this.pageCount,
    this.nonuniform = false,
    this.attachmentToken = 'synthetic-attachment',
    this.customLoader,
    this.fixturePage,
  });

  @override
  ComicChapterIdentity get identity => (
    ownerScope: 'synthetic-owner',
    workId: 'synthetic-work',
    editionId: 'synthetic-edition',
    chapterId: 'synthetic-cap-1',
    attachmentToken: attachmentToken,
  );
  final String attachmentToken;

  @override
  final String title;

  @override
  final int pageCount;

  final bool nonuniform;
  final (int, int, Uint8List)? fixturePage;
  final Future<Uint8List> Function(int index)? customLoader;
  final List<int> requestedIndices = [];

  @override
  ComicPageDescriptor descriptorAt(int index) => ComicPageDescriptor(
    index: index,
    label: 'pagina_${index + 1}.png',
    width: fixturePage?.$1 ?? (nonuniform ? _nonuniformPages[index % 3].$1 : 1),
    height:
        fixturePage?.$2 ?? (nonuniform ? _nonuniformPages[index % 3].$2 : 1),
    mimeType: 'image/png',
  );

  @override
  Future<Uint8List> loadPage(int index) async {
    requestedIndices.add(index);
    if (customLoader != null) {
      return customLoader!(index);
    }
    return Uint8List.fromList(
      fixturePage?.$3 ??
          (nonuniform ? _nonuniformPages[index % 3].$3 : _validPngBytes),
    );
  }
}

Future<void> _drainCache(ComicPageMemoryCache cache) async {
  for (var attempt = 0; attempt < 200 && cache.pendingCount > 0; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(cache.pendingCount, 0);
}

Future<void> _settleReader(WidgetTester tester) async {
  // The engine's static-image codec is asynchronous, not a fake timer.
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

Widget _wrapTestApp(
  Widget child, {
  Size size = const Size(390, 844),
  double textScale = 1.0,
}) => MediaQuery(
  data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
  child: MaterialApp(theme: ThemeData(useMaterial3: true), home: child),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Cortar margens laterais', () {
    Uint8List page({int width = 100, int height = 160, int white = 253}) {
      final pixels = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final i = (y * width + x) * 4;
          final art = x >= 14 && x < width - 15;
          pixels[i] = pixels[i + 1] = pixels[i + 2] = art ? 30 : white;
          pixels[i + 3] = 255;
        }
      }
      return pixels;
    }

    test('only opaque neutral side columns; no vertical trim', () {
      final pixels = page();
      // A synthetic page number at the bottom center remains in the image.
      final number = (159 * 100 + 50) * 4;
      pixels[number] = pixels[number + 1] = pixels[number + 2] = 0;
      final before = Uint8List.fromList(pixels);
      expect(detectComicSideMargins(pixels, 100, 160), (left: 10, right: 11));
      expect(pixels, before);
    });

    test('one edge ink pixel prevents losing marginal text', () {
      final pixels = page();
      final ink = (147 * 100 + 2) * 4;
      pixels[ink] = pixels[ink + 1] = pixels[ink + 2] = 0;
      expect(detectComicSideMargins(pixels, 100, 160), (left: 0, right: 11));
      final faint = page();
      faint[ink] = faint[ink + 1] = faint[ink + 2] = 250;
      expect(detectComicSideMargins(faint, 100, 160), (left: 0, right: 11));
    });

    test(
      'dark, transparent, blank, colored and rotated fields stay intact',
      () {
        expect(detectComicSideMargins(page(white: 0), 100, 160), isNull);
        expect(detectComicSideMargins(page(white: 200), 100, 160), isNull);
        final blank = Uint8List(100 * 160 * 4)
          ..fillRange(0, 100 * 160 * 4, 255);
        expect(detectComicSideMargins(blank, 100, 160), isNull);
        final alpha = page();
        for (var y = 0; y < 160; y++) {
          alpha[(y * 100) * 4 + 3] = 0;
          alpha[(y * 100 + 99) * 4 + 3] = 0;
        }
        expect(detectComicSideMargins(alpha, 100, 160), isNull);
        final colored = page();
        for (var y = 0; y < 160; y++) {
          colored[(y * 100) * 4] = 255;
          colored[(y * 100) * 4 + 1] = 250;
          colored[(y * 100 + 99) * 4] = 255;
          colored[(y * 100 + 99) * 4 + 1] = 250;
        }
        expect(detectComicSideMargins(colored, 100, 160), isNull);
        expect(
          detectComicSideMargins(page(width: 160, height: 100), 160, 100),
          isNull,
        );
        expect(detectComicSideMargins(Uint8List(4), 100, 160), isNull);
      },
    );

    Future<Uint8List> syntheticPng() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawColor(const Color(0xfffdfdfd), BlendMode.src);
      canvas.drawRect(
        const Rect.fromLTWH(14, 10, 71, 140),
        Paint()..color = const Color(0xff202020),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 160);
      picture.dispose();
      try {
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        return Uint8List.fromList(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    }

    Future<void> awaitMargins(ComicPageMemoryCache cache, int index) async {
      for (var i = 0; i < 200 && cache.marginsFor(index) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(cache.marginsFor(index), (left: 10, right: 11));
    }

    test('cancelled readback on toggle off can scan again', () async {
      final png = await syntheticPng();
      final cache = ComicPageMemoryCache(
        source: _SyntheticComicSource(
          pageCount: 1,
          fixturePage: (100, 160, png),
        ),
      );
      addTearDown(cache.dispose);
      cache.focusOn(0);
      await _drainCache(cache);
      final original = cache.imageFor(0);
      cache.setTrimMargins(true);
      // toByteData is asynchronous: cancel before it can complete.
      cache.setTrimMargins(false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(cache.marginsFor(0), isNull);
      cache.setTrimMargins(true);
      await awaitMargins(cache, 0);
      expect(cache.imageFor(0), same(original));
      expect(cache.bytesFor(0), png);
    });

    test('focus cancels readback even for retained neighboring page', () async {
      final png = await syntheticPng();
      final cache = ComicPageMemoryCache(
        source: _SyntheticComicSource(
          pageCount: 3,
          fixturePage: (100, 160, png),
        ),
      );
      addTearDown(cache.dispose);
      cache.focusOn(0);
      await _drainCache(cache);
      final original = cache.imageFor(0);
      cache.setTrimMargins(true);
      cache.focusOn(1);
      await _drainCache(cache);
      await awaitMargins(cache, 1);
      // The former active page remains cached, but its stale readback was
      // neither published nor marked checked.
      expect(cache.imageFor(0), same(original));
      expect(cache.marginsFor(0), isNull);
      cache.focusOn(0);
      await _drainCache(cache);
      await awaitMargins(cache, 0);
      expect(cache.imageFor(0), same(original));
      expect(cache.bytesFor(0), png);
    });

    testWidgets('optional crop keeps original image, page and fit', (
      tester,
    ) async {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      final bytes = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(const Color(0xfffdfdfd), BlendMode.src);
        canvas.drawRect(
          const Rect.fromLTWH(14, 10, 71, 140),
          Paint()..color = const Color(0xff202020),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(100, 160);
        picture.dispose();
        try {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          return Uint8List.fromList(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
        } finally {
          image.dispose();
        }
      });
      expect(bytes, isNotNull);
      final source = _SyntheticComicSource(
        pageCount: 1,
        fixturePage: (100, 160, bytes!),
      );
      final cache = ComicPageMemoryCache(source: source);
      addTearDown(cache.dispose);
      await tester.pumpWidget(
        _wrapTestApp(ComicChapterReadingPage(source: source, cache: cache)),
      );
      await _settleReader(tester);
      final raw = find.byKey(const ValueKey('comic-image-0'));
      final toggle = find.byKey(const ValueKey('comic-trim-margins-toggle'));
      expect(tester.widget<RawImage>(raw).fit, BoxFit.contain);
      expect(cache.marginsFor(0), isNull);
      expect(find.byKey(const ValueKey('comic-finish')), findsOneWidget);
      final decoded = cache.imageFor(0);
      final budget = cache.cachedDecodedByteCount;
      await tester.tap(toggle);
      await tester.runAsync(() async {
        for (var i = 0; i < 100 && cache.marginsFor(0) == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await _settleReader(tester);
      expect(cache.marginsFor(0), (left: 10, right: 11));
      expect(tester.widget<RawImage>(raw).fit, BoxFit.fill);
      final size = tester.getSize(raw);
      expect(size.width / size.height, closeTo(100 / 160, .01));
      expect(find.text('Página 1 de 1'), findsOneWidget);
      expect(cache.imageFor(0), same(decoded));
      expect(cache.cachedDecodedByteCount, budget);
      expect(cache.bytesFor(0), bytes);
      expect(find.byKey(const ValueKey('comic-finish')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
      await _settleReader(tester);
      expect(tester.widget<RawImage>(raw).fit, BoxFit.fill);
      expect(find.text('Página 1 de 1'), findsOneWidget);
      expect(find.byKey(const ValueKey('comic-finish')), findsNothing);
      expect(find.text('Capítulo concluído'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
      await _settleReader(tester);
      await tester.tap(toggle);
      await _settleReader(tester);
      expect(cache.marginsFor(0), isNull);
      expect(tester.widget<RawImage>(raw).fit, BoxFit.contain);
      expect(cache.imageFor(0), same(decoded));
      expect(find.text('Página 1 de 1'), findsOneWidget);
      expect(find.byKey(const ValueKey('comic-finish')), findsOneWidget);
      expect(find.text('Capítulo concluído'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('comic-finish')));
      await _settleReader(tester);
      expect(find.text('Capítulo concluído'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('ComicPageMemoryCache', () {
    test(
      'loads only active window on demand and evicts distant pages',
      () async {
        final evicted = <int>[];
        final source = _SyntheticComicSource(pageCount: 12);
        final cache = ComicPageMemoryCache(
          source: source,
          maxCachedPages: 3,
          prefetchRadius: 1,
          onEvict: (index, _) => evicted.add(index),
        );
        addTearDown(cache.dispose);

        cache.focusOn(0);
        await _drainCache(cache);

        expect(source.requestedIndices, containsAll([0, 1]));
        expect(source.requestedIndices, isNot(contains(5)));
        expect(source.requestedIndices, isNot(contains(11)));
        expect(cache.cachedIndices.length, lessThanOrEqualTo(3));

        cache.focusOn(9);
        await _drainCache(cache);

        expect(evicted, containsAll([0, 1]));
        expect(cache.bytesFor(0), isNull);
        expect(cache.bytesFor(1), isNull);
        expect(cache.bytesFor(9), isNotNull);
        expect(cache.cachedIndices.length, lessThanOrEqualTo(3));
      },
    );

    test('enforces byte budget by evicting farthest cached pages', () async {
      final source = _SyntheticComicSource(pageCount: 6);
      final cache = ComicPageMemoryCache(
        source: source,
        maxCachedPages: 5,
        prefetchRadius: 1,
        maxCachedBytes: _validPngBytes.length * 2,
      );
      addTearDown(cache.dispose);

      cache.focusOn(1);
      await _drainCache(cache);

      expect(cache.cachedIndices.length, lessThanOrEqualTo(2));
      expect(cache.bytesFor(1), isNotNull);
      expect(
        cache.cachedByteCount,
        lessThanOrEqualTo(_validPngBytes.length * 2),
      );
    });

    test('discards stale in-flight load after moving far away', () async {
      final completer = Completer<Uint8List>();
      final source = _SyntheticComicSource(
        pageCount: 12,
        customLoader: (index) {
          if (index == 0) return completer.future;
          return Future.value(Uint8List.fromList(_validPngBytes));
        },
      );
      final cache = ComicPageMemoryCache(
        source: source,
        maxCachedPages: 3,
        prefetchRadius: 1,
      );
      addTearDown(cache.dispose);

      cache.focusOn(0);
      cache.focusOn(10);
      completer.complete(Uint8List.fromList(_validPngBytes));
      await _drainCache(cache);

      expect(cache.bytesFor(0), isNull);
      expect(cache.bytesFor(10), isNotNull);
    });

    test(
      'records clear errors for invalid bytes and out-of-bounds index',
      () async {
        final source = _SyntheticComicSource(
          pageCount: 3,
          customLoader: (index) async {
            if (index == 0) return Uint8List(0);
            if (index == 1) return Uint8List.fromList(const [1, 2, 3, 4, 5]);
            return Uint8List.fromList(_validPngBytes);
          },
        );
        final cache = ComicPageMemoryCache(source: source);
        addTearDown(cache.dispose);

        await cache.ensureLoaded(0);
        await cache.ensureLoaded(1);
        await cache.ensureLoaded(99);

        expect(cache.errorFor(0)?.message, contains('vazia'));
        expect(cache.errorFor(1)?.message, contains('imagem válida'));
        expect(cache.errorFor(99)?.message, contains('inválido'));
        expect(cache.hasAnyFailure, isTrue);
        expect(source.requestedIndices, isNot(contains(99)));
      },
    );

    test('retry clears error once page source recovers', () async {
      var fail = true;
      final source = _SyntheticComicSource(
        pageCount: 2,
        customLoader: (index) async {
          if (index == 0 && fail) {
            throw const FormatException('Arquivo corrompido.');
          }
          return Uint8List.fromList(_validPngBytes);
        },
      );
      final cache = ComicPageMemoryCache(source: source);
      addTearDown(cache.dispose);

      await cache.ensureLoaded(0);
      expect(cache.hasAnyFailure, isTrue);

      fail = false;
      await cache.ensureLoaded(0, forceRetry: true);
      expect(cache.errorFor(0), isNull);
      expect(cache.bytesFor(0), isNotNull);
      expect(cache.hasAnyFailure, isFalse);
    });
  });

  test(
    'rejects oversized encoded pages and mismatched decoded dimensions',
    () async {
      final oversize = _SyntheticComicSource(
        pageCount: 1,
        customLoader: (_) async =>
            Uint8List(ComicPageMemoryCache.maxEncodedPageBytes + 1),
      );
      final cache = ComicPageMemoryCache(source: oversize);
      addTearDown(cache.dispose);
      await cache.ensureLoaded(0);
      expect(cache.bytesFor(0), isNull);
      expect(cache.errorFor(0)?.message, contains('limite'));
      final wrongDimensions = _SyntheticComicSource(
        pageCount: 1,
        customLoader: (_) async => _nonuniformPages[0].$3,
      );
      final wrong = ComicPageMemoryCache(source: wrongDimensions);
      addTearDown(wrong.dispose);
      await wrong.ensureLoaded(0);
      expect(wrong.imageFor(0), isNull);
      expect(wrong.errorFor(0)?.message, contains('Dimensões'));
    },
  );

  test(
    'decode budget is hard even for one image; obsolete errors are discarded',
    () async {
      final source = _SyntheticComicSource(pageCount: 1, nonuniform: true);
      final cache = ComicPageMemoryCache(source: source, maxDecodedBytes: 4);
      addTearDown(cache.dispose);
      await cache.ensureLoaded(0);
      expect(cache.cachedDecodedByteCount, lessThanOrEqualTo(4));

      final stale = Completer<Uint8List>();
      final slow = _SyntheticComicSource(
        pageCount: 12,
        customLoader: (index) {
          if (index == 0) return stale.future;
          return Future.value(Uint8List.fromList(_validPngBytes));
        },
      );
      final queue = ComicPageMemoryCache(source: slow);
      addTearDown(queue.dispose);
      queue.focusOn(0);
      for (var i = 1; i <= 10; i++) {
        queue.focusOn(i);
        expect(queue.pendingCount, lessThanOrEqualTo(4));
      }
      expect(slow.requestedIndices, [0]);
      stale.completeError(const FormatException('obsolete'));
      await _drainCache(queue);
      expect(queue.errorFor(0), isNull);
      expect(queue.imageFor(10), isNotNull);
    },
  );

  test('a reopened attachment fences an earlier marker writer', () async {
    final source = _SyntheticComicSource(pageCount: 4);
    final store = InMemoryComicReadingMarkerStore();
    final old = store.begin(source.identity);
    final fresh = store.begin(source.identity);
    final marker = ComicReadingMarker(
      identity: source.identity,
      pageIndex: 2,
      mode: ComicReadingMode.paged,
      updatedAt: DateTime.utc(2026),
    );
    await store.save(marker, fresh);
    await store.save(marker.copyWith(pageIndex: 0), old);
    expect((await store.load(source.identity, fresh))?.pageIndex, 2);
    expect(await store.load(source.identity, old), isNull);
  });

  group('ComicChapterReadingPage', () {
    setUp(() {
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
    });
    testWidgets(
      'paged mode fits viewport with no vertical scrolling and supports tap/swipe',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 4);
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(ComicChapterReadingPage(source: source)),
        );
        await _settleReader(tester);

        expect(find.byKey(const ValueKey('comic-paged-view')), findsOneWidget);
        expect(find.text('Página 1 de 4'), findsOneWidget);

        final image = tester.widget<RawImage>(
          find.byKey(const ValueKey('comic-image-0')),
        );
        expect(image.fit, BoxFit.contain);

        // Vertical drag must not move away from page 1.
        await tester.drag(
          find.byKey(const ValueKey('comic-paged-view')),
          const Offset(0, -300),
        );
        await _settleReader(tester);
        expect(find.text('Página 1 de 4'), findsOneWidget);

        // Tap right side advances to page 2.
        await tester.tapAt(const Offset(350, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await _settleReader(tester);
        expect(find.text('Página 2 de 4'), findsOneWidget);

        // Horizontal swipe advances to page 3.
        await tester.drag(
          find.byKey(const ValueKey('comic-paged-view')),
          const Offset(-320, 0),
        );
        await _settleReader(tester);
        expect(find.text('Página 3 de 4'), findsOneWidget);

        // Tap left side returns to page 2.
        await tester.tapAt(const Offset(40, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await _settleReader(tester);
        expect(find.text('Página 2 de 4'), findsOneWidget);

        // Tap center toggles chrome off and back on.
        await tester.tapAt(const Offset(195, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await _settleReader(tester);
        expect(find.byKey(const ValueKey('comic-page-counter')), findsNothing);
        await tester.tapAt(const Offset(195, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await _settleReader(tester);
        expect(
          find.byKey(const ValueKey('comic-page-counter')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'preserves page position across mode toggle and screen rotation',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 6, nonuniform: true);
        final markerStore = InMemoryComicReadingMarkerStore();

        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(source: source, markerStore: markerStore),
          ),
        );
        await _settleReader(tester);

        // Advance to page 3 (index 2).
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await _settleReader(tester);
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await _settleReader(tester);
        expect(find.text('Página 3 de 6'), findsOneWidget);

        // Switch to vertical continuous scroll mode.
        await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
        await _settleReader(tester);
        expect(
          find.byKey(const ValueKey('comic-vertical-view')),
          findsOneWidget,
        );
        expect(find.text('Página 3 de 6'), findsOneWidget);
        final vertical = find.byKey(const ValueKey('comic-vertical-view'));
        final visible = find.byKey(const ValueKey('comic-vpage-2'));
        expect(visible, findsOneWidget);
        expect(
          tester.getRect(visible).top,
          closeTo(tester.getRect(vertical).top, 1),
        );

        // Rotate to landscape.
        await tester.binding.setSurfaceSize(const Size(844, 390));
        await _settleReader(tester);
        expect(find.text('Página 3 de 6'), findsOneWidget);
        expect(
          tester.getRect(visible).top,
          closeTo(tester.getRect(vertical).top, 1),
        );

        // Switch back to paged mode while in landscape.
        await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
        await _settleReader(tester);
        expect(find.byKey(const ValueKey('comic-paged-view')), findsOneWidget);
        expect(find.text('Página 3 de 6'), findsOneWidget);
      },
    );

    testWidgets(
      'restores page and mode when closed and reopened with local marker store',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 5);
        final markerStore = InMemoryComicReadingMarkerStore();

        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(source: source, markerStore: markerStore),
          ),
        );
        await _settleReader(tester);

        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await _settleReader(tester);
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await _settleReader(tester);
        await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
        await _settleReader(tester);

        expect(find.text('Página 3 de 5'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 300));
        await _settleReader(tester);
        expect(markerStore.peek(source.identity)?.pageIndex, 2);
        expect(
          markerStore.peek(source.identity)?.mode,
          ComicReadingMode.verticalScroll,
        );

        // Close reader.
        await tester.pumpWidget(_wrapTestApp(const SizedBox.shrink()));
        await _settleReader(tester);

        // Reopen reader with same marker store.
        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(source: source, markerStore: markerStore),
          ),
        );
        await _settleReader(tester);

        expect(
          find.byKey(const ValueKey('comic-vertical-view')),
          findsOneWidget,
        );
        expect(find.text('Página 3 de 5'), findsOneWidget);
        final vertical = find.byKey(const ValueKey('comic-vertical-view'));
        final visible = find.byKey(const ValueKey('comic-vpage-2'));
        expect(visible, findsOneWidget);
        expect(
          tester.getRect(visible).top,
          closeTo(tester.getRect(vertical).top, 1),
        );
      },
    );

    testWidgets(
      'double tap zooms in and locks horizontal page swipe until reset',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 3);
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(ComicChapterReadingPage(source: source)),
        );
        await _settleReader(tester);

        final zoomFinder = find.byKey(const ValueKey('comic-zoom-0'));
        expect(zoomFinder, findsOneWidget);

        await tester.tap(zoomFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(zoomFinder);
        await _settleReader(tester);

        final viewer = tester.widget<InteractiveViewer>(zoomFinder);
        expect(
          viewer.transformationController!.value.getMaxScaleOnAxis(),
          greaterThan(1.5),
        );

        final pageView = tester.widget<PageView>(
          find.byKey(const ValueKey('comic-paged-view')),
        );
        expect(pageView.physics, isA<NeverScrollableScrollPhysics>());
      },
    );

    testWidgets('pinch magnifies and shrinks without turning the page', (
      tester,
    ) async {
      final source = _SyntheticComicSource(pageCount: 3);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        _wrapTestApp(ComicChapterReadingPage(source: source)),
      );
      await _settleReader(tester);
      final zoom = find.byKey(const ValueKey('comic-zoom-0'));
      final center = tester.getCenter(zoom);
      final first = await tester.startGesture(center - const Offset(35, 0));
      final second = await tester.startGesture(center + const Offset(35, 0));
      await tester.pump();
      await first.moveTo(center - const Offset(100, 0));
      await second.moveTo(center + const Offset(100, 0));
      await tester.pump();
      final transform = tester
          .widget<InteractiveViewer>(zoom)
          .transformationController!;
      expect(transform.value.getMaxScaleOnAxis(), greaterThan(1.1));
      expect(find.text('Página 1 de 3'), findsOneWidget);
      await first.moveTo(center - const Offset(12, 0));
      await second.moveTo(center + const Offset(12, 0));
      await tester.pump();
      await first.up();
      await second.up();
      await _settleReader(tester);
      expect(transform.value.getMaxScaleOnAxis(), closeTo(1.0, .02));
      expect(find.text('Página 1 de 3'), findsOneWidget);
      expect(
        tester
            .widget<PageView>(find.byKey(const ValueKey('comic-paged-view')))
            .physics,
        isA<PageScrollPhysics>(),
      );
    });

    testWidgets(
      'shows invalid page error and never marks chapter completed on failure',
      (tester) async {
        var failLastPage = true;
        final source = _SyntheticComicSource(
          pageCount: 2,
          customLoader: (index) async {
            if (index == 1 && failLastPage) {
              throw const FormatException('Imagem corrompida.');
            }
            return Uint8List.fromList(_validPngBytes);
          },
        );

        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(ComicChapterReadingPage(source: source)),
        );
        await _settleReader(tester);

        // Advance to the last (failing) page.
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await _settleReader(tester);

        expect(find.text('Página 2 inválida'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('comic-retry-page-2')),
          findsOneWidget,
        );
        expect(find.text('Falha em página'), findsOneWidget);
        expect(find.text('Capítulo concluído'), findsNothing);

        // Recover and retry: completion remains explicit.
        failLastPage = false;
        await tester.tap(find.byKey(const ValueKey('comic-retry-page-2')));
        await _settleReader(tester);

        expect(find.text('Capítulo concluído'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('comic-finish')));
        await _settleReader(tester);
        expect(find.text('Capítulo concluído'), findsOneWidget);
      },
    );

    testWidgets(
      'skipping to the final page never completes and rejects another attachment marker',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 4);
        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(
              source: source,
              initialMarker: ComicReadingMarker(
                identity: _SyntheticComicSource(
                  pageCount: 4,
                  attachmentToken: 'old',
                ).identity,
                pageIndex: 3,
                mode: ComicReadingMode.paged,
                updatedAt: DateTime.utc(2026),
              ),
            ),
          ),
        );
        await _settleReader(tester);
        expect(find.text('Página 1 de 4'), findsOneWidget);
        final slider = tester.widget<Slider>(find.byType(Slider));
        slider.onChanged!(3);
        await _settleReader(tester);
        expect(find.text('Página 4 de 4'), findsOneWidget);
        expect(find.byKey(const ValueKey('comic-finish')), findsNothing);
        expect(find.text('Capítulo concluído'), findsNothing);
      },
    );

    testWidgets(
      'a mounted page under another route cannot gain display credit',
      (tester) async {
        final completion = Completer<Uint8List>();
        final source = _SyntheticComicSource(
          pageCount: 1,
          customLoader: (_) => completion.future,
        );
        await tester.pumpWidget(
          _wrapTestApp(ComicChapterReadingPage(source: source)),
        );
        await tester.pump();
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(
          navigator.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Outra tela')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        completion.complete(Uint8List.fromList(_validPngBytes));
        await _settleReader(tester);
        expect(
          find.byKey(const ValueKey('comic-finish'), skipOffstage: false),
          findsNothing,
        );
        navigator.pop();
        await _settleReader(tester);
        expect(find.byKey(const ValueKey('comic-finish')), findsOneWidget);
      },
    );

    testWidgets(
      'a superseded reader cannot finish or overwrite its newer lease',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 2);
        final store = InMemoryComicReadingMarkerStore();
        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(source: source, markerStore: store),
          ),
        );
        await _settleReader(tester);
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await _settleReader(tester);
        final finish = find.byKey(const ValueKey('comic-finish'));
        expect(finish, findsOneWidget);
        final fresh = store.begin(source.identity);
        await store.save(
          ComicReadingMarker(
            identity: source.identity,
            pageIndex: 0,
            mode: ComicReadingMode.paged,
            updatedAt: DateTime.utc(2026),
          ),
          fresh,
        );
        // The rendered button may be stale until next build: invocation itself
        // must check the lease. No external callback exists in this pilot.
        await tester.tap(finish);
        await _settleReader(tester);
        expect(find.text('Capítulo concluído'), findsNothing);
        await tester.pumpWidget(_wrapTestApp(const SizedBox.shrink()));
        await _settleReader(tester);
        expect(store.peek(source.identity)?.pageIndex, 0);
      },
    );

    testWidgets(
      'a requested page is not saved or credited before the viewport reaches it',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 3);
        final store = InMemoryComicReadingMarkerStore();
        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(source: source, markerStore: store),
          ),
        );
        await _settleReader(tester);
        final slider = tester.widget<Slider>(find.byType(Slider));
        final oldMarker = store.peek(source.identity);
        // No frame: the controller has not reached page 3.
        slider.onChanged!(2);
        expect(store.peek(source.identity)?.pageIndex, oldMarker?.pageIndex);
        // Closing before the scheduled jump cannot persist the desired index.
        await tester.pumpWidget(_wrapTestApp(const SizedBox.shrink()));
        await _settleReader(tester);
        expect(store.peek(source.identity)?.pageIndex, oldMarker?.pageIndex);
      },
    );

    testWidgets('renders empty chapter safely without marking completed', (
      tester,
    ) async {
      final source = _SyntheticComicSource(pageCount: 0);

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapTestApp(ComicChapterReadingPage(source: source)),
      );
      await _settleReader(tester);

      expect(find.text('Nenhuma página disponível'), findsOneWidget);
      expect(find.text('Capítulo concluído'), findsNothing);
    });

    testWidgets('has no overflow at 320 dp width with 2x text scale', (
      tester,
    ) async {
      final source = _SyntheticComicSource(
        pageCount: 3,
        title: 'Capítulo com título muito longo para testar largura compacta',
        customLoader: (index) async {
          if (index == 0) {
            return Uint8List.fromList(const [0x00, 0x01, 0x02, 0x03]);
          }
          return Uint8List.fromList(_validPngBytes);
        },
      );

      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapTestApp(
          ComicChapterReadingPage(source: source),
          size: const Size(320, 640),
          textScale: 2.0,
        ),
      );
      await _settleReader(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Página 1 inválida'), findsOneWidget);
      final trim = find.byKey(const ValueKey('comic-trim-margins-toggle'));
      final mode = find.byKey(const ValueKey('comic-mode-toggle'));
      expect(trim.hitTestable(), findsOneWidget);
      expect(mode.hitTestable(), findsOneWidget);
      expect(tester.getRect(trim).right, lessThanOrEqualTo(320));
      await tester.tap(trim);
      await _settleReader(tester);
      expect(tester.takeException(), isNull);
      expect(tester.widget<IconButton>(trim).isSelected, isTrue);
      await tester.tap(trim);
      await _settleReader(tester);
      expect(tester.widget<IconButton>(trim).isSelected, isFalse);

      await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
      await _settleReader(tester);
      expect(tester.takeException(), isNull);
    });
  });
}

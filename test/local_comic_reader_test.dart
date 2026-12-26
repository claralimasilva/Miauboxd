// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:typed_data';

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

class _SyntheticComicSource implements ComicChapterPageSource {
  _SyntheticComicSource({
    this.title = 'Capítulo Sintético 1',
    required this.pageCount,
    this.aspectRatio = 0.7,
    this.customLoader,
  });

  @override
  final String chapterId = 'synthetic-cap-1';

  @override
  final String title;

  @override
  final int pageCount;

  final double aspectRatio;
  final Future<Uint8List> Function(int index)? customLoader;
  final List<int> requestedIndices = [];

  @override
  ComicPageDescriptor descriptorAt(int index) => ComicPageDescriptor(
    index: index,
    label: 'pagina_${index + 1}.png',
    aspectRatio: aspectRatio,
    mimeType: 'image/png',
  );

  @override
  Future<Uint8List> loadPage(int index) async {
    requestedIndices.add(index);
    if (customLoader != null) {
      return customLoader!(index);
    }
    return Uint8List.fromList(_validPngBytes);
  }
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
        await pumpEventQueue();

        expect(source.requestedIndices, containsAll([0, 1]));
        expect(source.requestedIndices, isNot(contains(5)));
        expect(source.requestedIndices, isNot(contains(11)));
        expect(cache.cachedIndices.length, lessThanOrEqualTo(3));

        cache.focusOn(9);
        await pumpEventQueue();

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
        maxCachedPages: 6,
        prefetchRadius: 1,
        maxCachedBytes: _validPngBytes.length * 2,
      );
      addTearDown(cache.dispose);

      cache.focusOn(1);
      await pumpEventQueue();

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
      await pumpEventQueue();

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

  group('ComicChapterReadingPage', () {
    testWidgets(
      'paged mode fits viewport with no vertical scrolling and supports tap/swipe',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 4);
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(ComicChapterReadingPage(source: source)),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('comic-paged-view')), findsOneWidget);
        expect(find.text('Página 1 de 4'), findsOneWidget);

        final image = tester.widget<Image>(
          find.byKey(const ValueKey('comic-image-0')),
        );
        expect(image.fit, BoxFit.contain);

        // Vertical drag must not move away from page 1.
        await tester.drag(
          find.byKey(const ValueKey('comic-paged-view')),
          const Offset(0, -300),
        );
        await tester.pumpAndSettle();
        expect(find.text('Página 1 de 4'), findsOneWidget);

        // Tap right side advances to page 2.
        await tester.tapAt(const Offset(350, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.text('Página 2 de 4'), findsOneWidget);

        // Horizontal swipe advances to page 3.
        await tester.drag(
          find.byKey(const ValueKey('comic-paged-view')),
          const Offset(-320, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('Página 3 de 4'), findsOneWidget);

        // Tap left side returns to page 2.
        await tester.tapAt(const Offset(40, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.text('Página 2 de 4'), findsOneWidget);

        // Tap center toggles chrome off and back on.
        await tester.tapAt(const Offset(195, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('comic-page-counter')), findsNothing);
        await tester.tapAt(const Offset(195, 422));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('comic-page-counter')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'preserves page position across mode toggle and screen rotation',
      (tester) async {
        final source = _SyntheticComicSource(pageCount: 6, aspectRatio: 0.7);
        final markerStore = InMemoryComicReadingMarkerStore();

        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(source: source, markerStore: markerStore),
          ),
        );
        await tester.pumpAndSettle();

        // Advance to page 3 (index 2).
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await tester.pumpAndSettle();
        expect(find.text('Página 3 de 6'), findsOneWidget);

        // Switch to vertical continuous scroll mode.
        await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('comic-vertical-view')),
          findsOneWidget,
        );
        expect(find.text('Página 3 de 6'), findsOneWidget);

        // Rotate to landscape.
        await tester.binding.setSurfaceSize(const Size(844, 390));
        await tester.pumpAndSettle();
        expect(find.text('Página 3 de 6'), findsOneWidget);

        // Switch back to paged mode while in landscape.
        await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
        await tester.pumpAndSettle();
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
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
        await tester.pumpAndSettle();

        expect(find.text('Página 3 de 5'), findsOneWidget);
        expect(markerStore.peek(source.chapterId)?.pageIndex, 2);
        expect(
          markerStore.peek(source.chapterId)?.mode,
          ComicReadingMode.verticalScroll,
        );

        // Close reader.
        await tester.pumpWidget(_wrapTestApp(const SizedBox.shrink()));
        await tester.pumpAndSettle();

        // Reopen reader with same marker store.
        await tester.pumpWidget(
          _wrapTestApp(
            ComicChapterReadingPage(source: source, markerStore: markerStore),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('comic-vertical-view')),
          findsOneWidget,
        );
        expect(find.text('Página 3 de 5'), findsOneWidget);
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
        await tester.pumpAndSettle();

        final zoomFinder = find.byKey(const ValueKey('comic-zoom-0'));
        expect(zoomFinder, findsOneWidget);

        await tester.tap(zoomFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(zoomFinder);
        await tester.pumpAndSettle();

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

    testWidgets(
      'shows invalid page error and never marks chapter completed on failure',
      (tester) async {
        var failLastPage = true;
        bool? completed;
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
          _wrapTestApp(
            ComicChapterReadingPage(
              source: source,
              onCompletionChanged: (value) => completed = value,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Advance to the last (failing) page.
        await tester.tap(find.byKey(const ValueKey('comic-next-page')));
        await tester.pumpAndSettle();

        expect(find.text('Página 2 inválida'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('comic-retry-page-2')),
          findsOneWidget,
        );
        expect(find.text('Falha em página'), findsOneWidget);
        expect(completed, isNot(true));

        // Recover and retry: now chapter completes normally.
        failLastPage = false;
        await tester.tap(find.byKey(const ValueKey('comic-retry-page-2')));
        await tester.pumpAndSettle();

        expect(find.text('Capítulo concluído'), findsOneWidget);
        expect(completed, isTrue);
      },
    );

    testWidgets('renders empty chapter safely without marking completed', (
      tester,
    ) async {
      bool? completed;
      final source = _SyntheticComicSource(pageCount: 0);

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapTestApp(
          ComicChapterReadingPage(
            source: source,
            onCompletionChanged: (value) => completed = value,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nenhuma página disponível'), findsOneWidget);
      expect(completed, isNot(true));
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
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Página 1 inválida'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('comic-mode-toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}

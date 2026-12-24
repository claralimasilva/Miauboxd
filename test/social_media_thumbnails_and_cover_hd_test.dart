// ignore_for_file: deprecated_member_use
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/catalog_screen.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cover_image_cache.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_attachment_picker.dart';
import 'package:miauboxd/social_media_cache.dart';
import 'package:miauboxd/social_media_client.dart';
import 'package:miauboxd/social_media_widgets.dart';

String _idOf(int i) => '22345678-1234-1234-1234-${'$i'.padLeft(12, '0')}';

Future<Uint8List> _png(WidgetTester tester, int width, int height) async =>
    (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.indigo, BlendMode.src);
      final image = await recorder.endRecording().toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _ThumbnailMediaFixture
    implements SocialMediaAccess, SocialMediaThumbnailAccess {
  _ThumbnailMediaFixture({
    required this.thumbBytes,
    required this.fullBytes,
    this.fullMime = 'image/png',
    this.failFull = false,
  });

  final Uint8List thumbBytes;
  final Uint8List fullBytes;
  final String fullMime;
  bool failFull;
  final calls = <String>[];

  @override
  Future<List<SocialMediaRef?>> presence(
    String user,
    List<SocialMediaTarget> targets,
  ) async => List.filled(targets.length, null);

  @override
  Future<SocialMediaRef> upload(
    String user,
    SocialMediaTarget target,
    SocialAttachmentDraft draft,
  ) => throw UnimplementedError();

  @override
  Future<SocialAttachmentDraft?> readThumbnail(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {
    calls.add('thumb:${ref.id}');
    return SocialAttachmentDraft(
      Uint8List.fromList(thumbBytes),
      'image/png',
      isThumbnail: true,
    );
  }

  @override
  Future<SocialAttachmentDraft?> read(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {
    calls.add('full:${ref.id}');
    if (failFull) throw Exception('temporary error');
    return SocialAttachmentDraft(
      Uint8List.fromList(fullBytes),
      fullMime,
      isThumbnail: false,
    );
  }

  @override
  Future<void> remove(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {}
}

void main() {
  group('boxd-miniaturas-anexos', () {
    testWidgets(
      'feed card loads lightweight thumbnail only; full original loads on tap and reuses cache',
      (tester) async {
        final thumb = await _png(tester, 160, 80);
        final full = await _png(tester, 400, 200);
        final service = _ThumbnailMediaFixture(
          thumbBytes: thumb,
          fullBytes: full,
        );
        final cache = SocialMediaCache();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SocialMediaInline(
                  service: service,
                  cache: cache,
                  user: 'owner-a',
                  target: publicationAttachmentTarget(_idOf(1)),
                  reference: (id: _idOf(1), type: 'image/png', giphyId: null),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        // Feed only downloaded thumbnail; full original not fetched yet.
        expect(service.calls, ['thumb:${_idOf(1)}']);
        expect(
          find.byKey(const ValueKey('social-media-gif-badge')),
          findsNothing,
        );
        final size = tester.getSize(find.byType(Image));
        expect(size.width / size.height, closeTo(2.0, 0.02));

        // Tapping opens viewer and downloads full original on demand.
        await tester.tap(find.byType(Image));
        await _settle(tester);
        expect(find.byType(SocialMediaViewer), findsOneWidget);
        expect(service.calls, ['thumb:${_idOf(1)}', 'full:${_idOf(1)}']);

        // Closing and re-opening reuses cached full bytes without a new request.
        await tester.tap(find.byTooltip('Fechar'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Image));
        await _settle(tester);
        expect(service.calls, ['thumb:${_idOf(1)}', 'full:${_idOf(1)}']);
      },
    );

    testWidgets(
      'local GIF shows static preview with GIF badge in feed and loads original on zoom',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 640);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final thumb = await _png(tester, 200, 100);
        final full = await _png(tester, 400, 200);
        final service = _ThumbnailMediaFixture(
          thumbBytes: thumb,
          fullBytes: full,
          fullMime: 'image/png',
        );
        final cache = SocialMediaCache();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SocialMediaInline(
                  service: service,
                  cache: cache,
                  user: 'owner-a',
                  target: publicationAttachmentTarget(_idOf(2)),
                  reference: (id: _idOf(2), type: 'image/gif', giphyId: null),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);

        expect(service.calls, ['thumb:${_idOf(2)}']);
        expect(
          find.byKey(const ValueKey('social-media-gif-badge')),
          findsOneWidget,
        );
        expect(find.text('GIF'), findsOneWidget);
        // Animation is paused in feed card for local GIFs.
        final ticker = tester.widget<TickerMode>(
          find
              .ancestor(
                of: find.byType(Image),
                matching: find.byType(TickerMode),
              )
              .first,
        );
        expect(ticker.enabled, isFalse);

        // Tapping opens viewer where animation is enabled and full original loads.
        await tester.tap(find.byType(Image));
        await _settle(tester);
        expect(service.calls, ['thumb:${_idOf(2)}', 'full:${_idOf(2)}']);
        final viewerTicker = tester.widget<TickerMode>(
          find
              .descendant(
                of: find.byType(SocialMediaViewer),
                matching: find.byType(TickerMode),
              )
              .first,
        );
        expect(viewerTicker.enabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'viewer keeps thumbnail visible and offers retry when full download fails; account switch drops both',
      (tester) async {
        final thumb = await _png(tester, 180, 90);
        final full = await _png(tester, 360, 180);
        final service = _ThumbnailMediaFixture(
          thumbBytes: thumb,
          fullBytes: full,
          failFull: true,
        );
        final cache = SocialMediaCache();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SocialMediaInline(
                  service: service,
                  cache: cache,
                  user: 'owner-a',
                  target: publicationAttachmentTarget(_idOf(3)),
                  reference: (id: _idOf(3), type: 'image/png', giphyId: null),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);
        await tester.tap(find.byType(Image));
        await _settle(tester);

        // Thumbnail stays displayed and retry button appears.
        expect(find.text('Carregar original'), findsOneWidget);
        service.failFull = false;
        await tester.tap(find.text('Carregar original'));
        await _settle(tester);
        expect(find.text('Carregar original'), findsNothing);
        expect(service.calls, [
          'thumb:${_idOf(3)}',
          'full:${_idOf(3)}',
          'full:${_idOf(3)}',
        ]);

        // Switching account immediately clears both thumb and full cache keys.
        MiauCloud.localAccountRevision.value++;
        await tester.pump();
        expect(cache.peek(SocialMediaCache.thumbKey(_idOf(3))), isNull);
        expect(cache.peek(SocialMediaCache.fullKey(_idOf(3))), isNull);
      },
    );

    testWidgets(
      'viewer retry keeps its original attachment after the feed replaces and removes the card',
      (tester) async {
        final thumb = await _png(tester, 180, 90);
        final full = await _png(tester, 360, 180);
        final original = _ThumbnailMediaFixture(
          thumbBytes: thumb,
          fullBytes: full,
          failFull: true,
        );
        final replacement = _ThumbnailMediaFixture(
          thumbBytes: thumb,
          fullBytes: full,
        );
        final cache = SocialMediaCache();
        final selection = ValueNotifier<int>(1);
        addTearDown(selection.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ValueListenableBuilder<int>(
                  valueListenable: selection,
                  builder: (_, value, child) {
                    if (value == 0) return const SizedBox.shrink();
                    return SocialMediaInline(
                      service: value == 1 ? original : replacement,
                      cache: cache,
                      user: value == 1 ? 'owner-a' : 'owner-b',
                      target: publicationAttachmentTarget(_idOf(value)),
                      reference: (
                        id: _idOf(value),
                        type: 'image/png',
                        giphyId: null,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await _settle(tester);
        await tester.tap(find.byType(Image));
        await _settle(tester);
        expect(find.text('Carregar original'), findsOneWidget);

        selection.value = 2;
        await _settle(tester);
        await tester.tap(find.text('Carregar original'));
        await _settle(tester);
        expect(find.text('Carregar original'), findsOneWidget);
        expect(original.calls.where((call) => call.startsWith('full:')), [
          'full:${_idOf(1)}',
          'full:${_idOf(1)}',
        ]);
        expect(
          replacement.calls.where((call) => call.startsWith('full:')),
          isEmpty,
        );

        selection.value = 0;
        await _settle(tester);
        original.failFull = false;
        await tester.tap(find.text('Carregar original'));
        await _settle(tester);
        expect(find.text('Carregar original'), findsNothing);
        expect(original.calls.where((call) => call.startsWith('full:')), [
          'full:${_idOf(1)}',
          'full:${_idOf(1)}',
          'full:${_idOf(1)}',
        ]);
        expect(
          replacement.calls.where((call) => call.startsWith('full:')),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'SocialMediaCache.remove evicts thumb, full and legacy keys',
      () async {
        final cache = SocialMediaCache();
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        await cache.load(
          SocialMediaCache.thumbKey('att-1'),
          () async =>
              SocialAttachmentDraft(bytes, 'image/webp', isThumbnail: true),
        );
        await cache.load(
          SocialMediaCache.fullKey('att-1'),
          () async => SocialAttachmentDraft(bytes, 'image/png'),
        );
        expect(cache.length, 2);
        cache.remove('att-1');
        expect(cache.length, 0);
        expect(cache.peek(SocialMediaCache.thumbKey('att-1')), isNull);
        expect(cache.peek(SocialMediaCache.fullKey('att-1')), isNull);
      },
    );
  });

  group('boxd-capas-cache-hd', () {
    test('CoverImageUrls resolves authorized HD variants without touching unauthorized or single-size sources', () {
      expect(
        CoverImageUrls.hdVariant('https://image.tmdb.org/t/p/w342/abc.jpg'),
        'https://image.tmdb.org/t/p/w780/abc.jpg',
      );
      expect(
        CoverImageUrls.hdVariant('https://image.tmdb.org/t/p/w780/abc.jpg'),
        isNull,
      );
      expect(
        CoverImageUrls.hdVariant(
          'https://covers.openlibrary.org/b/id/12345-M.jpg?default=false',
        ),
        'https://covers.openlibrary.org/b/id/12345-L.jpg?default=false',
      );
      expect(
        CoverImageUrls.hdVariant(
          'https://uploads.mangadex.org/covers/11111111-1111-1111-1111-111111111111/22222222-2222-2222-2222-222222222222.jpg.256.jpg',
        ),
        'https://uploads.mangadex.org/covers/11111111-1111-1111-1111-111111111111/22222222-2222-2222-2222-222222222222.jpg.512.jpg',
      );
      expect(
        CoverImageUrls.hdVariant(
          'https://images.igdb.com/igdb/image/upload/t_cover_big/co1234.jpg',
        ),
        'https://images.igdb.com/igdb/image/upload/t_cover_big_2x/co1234.jpg',
      );
      expect(
        CoverImageUrls.hdVariant(
          'https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx1.png',
        ),
        'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx1.png',
      );
      expect(
        CoverImageUrls.hdVariant(
          'https://is1-ssl.mzstatic.com/image/thumb/Publication/v4/aa/bb/cc/100x100bb.jpg',
        ),
        'https://is1-ssl.mzstatic.com/image/thumb/Publication/v4/aa/bb/cc/600x600bb.jpg',
      );
      // Single-resolution or non-allowlisted sources return null (no duplicate fetch).
      expect(
        CoverImageUrls.hdVariant(
          'https://public.kafka.com.br/images/9788576573135.jpg',
        ),
        isNull,
      );
      expect(
        CoverImageUrls.hdVariant(
          'https://books.google.com/books/content?id=abc&printsec=frontcover&img=1&zoom=1',
        ),
        isNull,
      );
      expect(
        CoverImageUrls.hdVariant('http://image.tmdb.org/t/p/w342/abc.jpg'),
        isNull,
      );
    });

    test('CoverImageUrls.cacheKey deduplicates host case, query order, fragments and tracking params', () {
      final a = CoverImageUrls.cacheKey(
        'https://Image.TMDB.org/t/p/w342/poster.jpg?b=2&a=1&utm_source=feed#top',
      );
      final b = CoverImageUrls.cacheKey(
        'https://image.tmdb.org/t/p/w342/poster.jpg?a=1&b=2',
      );
      expect(a, b);
      expect(a, 'https://image.tmdb.org/t/p/w342/poster.jpg?a=1&b=2');
      expect(
        CoverImageUrls.cacheKey(
          'https://image.tmdb.org/t/p/w342/poster.jpg?utm_source=feed#top',
        ),
        CoverImageUrls.cacheKey('https://image.tmdb.org/t/p/w342/poster.jpg'),
      );
    });

    test('CoverImageCache keeps thumbnail and HD disk budgets separate and bounded', () {
      expect(
        CoverImageCache.thumbnailCacheKey,
        isNot(CoverImageCache.hdCacheKey),
      );
      expect(
        CoverImageCache.maxHdObjects,
        lessThan(CoverImageCache.maxThumbnailObjects),
      );
      expect(
        CoverImageCache.hdStalePeriod,
        lessThan(CoverImageCache.thumbnailStalePeriod),
      );
    });

    testWidgets(
      'ExpandableWorkPoster uses thumbnail cache in card and on-demand HD variant only when expanded',
      (tester) async {
        const tmdbThumb = 'https://image.tmdb.org/t/p/w342/sample.jpg';
        const tmdbHd = 'https://image.tmdb.org/t/p/w780/sample.jpg';
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: ExpandableWorkPoster(
                url: tmdbThumb,
                kind: MediaKind.film,
                title: 'Filme HD',
              ),
            ),
          ),
        );
        // Card preview does NOT request HD yet.
        expect(find.byType(CachedNetworkImage), findsNothing);
        await tester.tap(find.byKey(const ValueKey('expand-work-poster')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Expanded dialog requests HD URL using dedicated bounded HD cache.
        final expanded = find.byKey(const ValueKey('expanded-work-poster'));
        expect(expanded, findsOneWidget);
        final hdImage = tester.widget<CachedNetworkImage>(
          find.descendant(
            of: expanded,
            matching: find.byType(CachedNetworkImage),
          ),
        );
        expect(hdImage.imageUrl, tmdbHd);
        expect(hdImage.cacheKey, CoverImageUrls.cacheKey(tmdbHd));
        expect(hdImage.cacheManager, same(CoverImageCache.hd));
      },
    );
  });
}

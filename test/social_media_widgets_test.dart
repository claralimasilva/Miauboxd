// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/social_attachment_picker.dart';
import 'package:miauboxd/social_connections.dart';
import 'package:miauboxd/social_media_cache.dart';
import 'package:miauboxd/social_media_client.dart';
import 'package:miauboxd/social_media_widgets.dart';

String idOf(int i) => '12345678-1234-1234-1234-${'$i'.padLeft(12, '0')}';

Future<Uint8List> png(WidgetTester tester, int width, int height) async =>
    (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
      final image = await recorder.endRecording().toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;

class _MediaFixture implements SocialMediaAccess {
  _MediaFixture(this.image);
  final Uint8List? image;
  final opens = <String>[];
  bool fail = false;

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
  Future<SocialAttachmentDraft?> read(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {
    opens.add(ref.id);
    expect(target, publicationAttachmentTarget(ref.id));
    if (fail) throw Exception('offline');
    final bytes = image;
    // A new list each time, as a real download would return.
    return bytes == null
        ? null
        : SocialAttachmentDraft(Uint8List.fromList(bytes), 'image/png');
  }

  @override
  Future<void> remove(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {}
}

void main() {
  testWidgets('the clip opens local and configured GIF choices', (
    tester,
  ) async {
    SocialAttachmentDraft? selected;
    final gif = SocialAttachmentDraft(
      Uint8List.fromList('GIF89a'.codeUnits),
      'image/gif',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              SocialMediaClip(
                value: null,
                onChanged: (draft) => selected = draft,
                pickOnlineGif: (_) async => gif,
              ),
              const Text('Postar'),
            ],
          ),
        ),
      ),
    );
    final clip = find.byTooltip('Anexar imagem ou GIF');
    expect(
      tester.getCenter(clip).dx,
      lessThan(tester.getCenter(find.text('Postar')).dx),
    );
    await tester.tap(clip);
    await tester.pumpAndSettle();
    expect(find.text('Escolher arquivo'), findsOneWidget);
    await tester.tap(find.text('Buscar GIF'));
    await tester.pumpAndSettle();
    expect(selected, same(gif));
  });

  // Real decoding needs real async time between frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Widget feed(
    _MediaFixture service,
    SocialMediaCache cache, {
    int count = 1,
    ScrollController? controller,
  }) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        controller: controller,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < count; i++) ...[
              SocialMediaInline(
                key: ValueKey(i),
                service: service,
                cache: cache,
                user: 'test-user',
                target: publicationAttachmentTarget(idOf(i)),
                reference: (id: idOf(i), type: 'image/png', giphyId: null),
              ),
              const SizedBox(height: 400),
            ],
          ],
        ),
      ),
    ),
  );

  testWidgets('the image shows by itself and opens enlarged', (tester) async {
    final service = _MediaFixture(await png(tester, 200, 100));
    await tester.pumpWidget(feed(service, SocialMediaCache()));
    await settle(tester);
    expect(service.opens, [idOf(0)]);
    expect(find.text('Ver imagem'), findsNothing);
    final image = find.byType(Image);
    expect(tester.getSize(image), const Size(200, 100));

    await tester.tap(image);
    await settle(tester);
    expect(find.byType(SocialMediaViewer), findsOneWidget);
    expect(service.opens, hasLength(1));
    await tester.tap(find.byTooltip('Fechar'));
    await tester.pumpAndSettle();
    expect(find.byType(SocialMediaViewer), findsNothing);
  });

  testWidgets('a tall image keeps its proportion within the height limit', (
    tester,
  ) async {
    final service = _MediaFixture(await png(tester, 300, 900));
    await tester.pumpWidget(feed(service, SocialMediaCache()));
    await settle(tester);
    final size = tester.getSize(find.byType(Image));
    expect(size.height, closeTo(320, .5));
    expect(size.width, closeTo(320 / 3, .5));
  });

  testWidgets('only cards near the screen load, and returning reuses them', (
    tester,
  ) async {
    final service = _MediaFixture(await png(tester, 200, 100));
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      feed(service, SocialMediaCache(), count: 12, controller: controller),
    );
    await settle(tester);
    expect(service.opens.length, inInclusiveRange(1, 3));
    expect(service.opens, isNot(contains(idOf(11))));

    controller.jumpTo(controller.position.maxScrollExtent);
    await settle(tester);
    expect(service.opens, contains(idOf(11)));
    expect(service.opens, isNot(contains(idOf(5))));
    // Far from the screen the picture is released but the space stays.
    final first = find.byKey(const ValueKey(0), skipOffstage: false);
    expect(
      find.descendant(
        of: first,
        matching: find.byType(Image, skipOffstage: false),
        skipOffstage: false,
      ),
      findsNothing,
    );
    expect(tester.getSize(first).height, 116);

    final before = service.opens.length;
    controller.jumpTo(0);
    await settle(tester);
    expect(find.byType(Image), findsWidgets);
    expect(service.opens, hasLength(before));
  });

  testWidgets('the image fits a narrow dialog with large text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    final service = _MediaFixture(await png(tester, 1200, 600));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Resenha'),
                      SocialMediaInline(
                        service: service,
                        cache: SocialMediaCache(),
                        user: 'test-user',
                        target: publicationAttachmentTarget(idOf(0)),
                        reference: (
                          id: idOf(0),
                          type: 'image/png',
                          giphyId: null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            child: const Text('Abrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(Image));
    expect(size.width / size.height, closeTo(2, .02));
    expect(size.width, inInclusiveRange(150, 280));
  });

  testWidgets('a hidden tab does not load its attachments', (tester) async {
    final service = _MediaFixture(await png(tester, 20, 20));
    Widget tabs(int index) => MaterialApp(
      home: Scaffold(
        body: IndexedStack(
          index: index,
          children: [
            const SizedBox.expand(),
            SocialMediaInline(
              service: service,
              cache: SocialMediaCache(),
              user: 'test-user',
              target: publicationAttachmentTarget(idOf(0)),
              reference: (id: idOf(0), type: 'image/png', giphyId: null),
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(tabs(0));
    await settle(tester);
    expect(service.opens, isEmpty);
    await tester.pumpWidget(tabs(1));
    await settle(tester);
    expect(service.opens, hasLength(1));
  });

  testWidgets('a denied attachment is discreet and a failure can be retried', (
    tester,
  ) async {
    final service = _MediaFixture(null);
    await tester.pumpWidget(feed(service, SocialMediaCache()));
    await settle(tester);
    expect(find.text('Anexo indisponível.'), findsOneWidget);
    expect(service.opens, hasLength(1));

    final failing = _MediaFixture(await png(tester, 20, 20))..fail = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(feed(failing, SocialMediaCache()));
    await settle(tester);
    expect(find.text('Não foi possível carregar a imagem.'), findsOneWidget);
    expect(failing.opens, hasLength(1));
    failing.fail = false;
    await tester.tap(find.text('Tentar de novo'));
    await settle(tester);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('changing account hides the image and the enlarged view', (
    tester,
  ) async {
    final service = _MediaFixture(await png(tester, 200, 100));
    await tester.pumpWidget(feed(service, SocialMediaCache()));
    await settle(tester);
    await tester.tap(find.byType(Image));
    await settle(tester);
    MiauCloud.localAccountRevision.value++;
    await tester.pump();
    expect(find.byType(Image, skipOffstage: false), findsNothing);
  });

  group('attachment cache', () {
    SocialAttachmentDraft draft(int size) =>
        SocialAttachmentDraft(Uint8List(size), 'image/png');

    test('reuses, expires and evicts the least recently used', () async {
      var now = DateTime(2026);
      final cache = SocialMediaCache(maxBytes: 250, clock: () => now);
      var reads = 0;
      Future<SocialAttachmentDraft?> read() async {
        reads++;
        return draft(100);
      }

      await cache.load('a', read);
      await cache.load('b', read);
      await cache.load('a', read);
      expect(reads, 2);
      await cache.load('c', read); // 300 bytes: 'b' leaves.
      expect(cache.length, 2);
      await cache.load('a', read);
      expect(reads, 3);
      await cache.load('b', read);
      expect(reads, 4);
      now = now.add(const Duration(minutes: 11));
      await cache.load('b', read);
      expect(reads, 5);
    });

    test('never keeps a denial and joins equal requests', () async {
      final cache = SocialMediaCache();
      var reads = 0;
      final gate = Completer<void>();
      Future<SocialAttachmentDraft?> denied() async {
        reads++;
        await gate.future;
        return null;
      }

      final both = [cache.load('a', denied), cache.load('a', denied)];
      gate.complete();
      expect(await Future.wait(both), [null, null]);
      expect(reads, 1);
      await cache.load('a', denied);
      expect(reads, 2);
    });

    test('limits parallel reads and skips who left the queue', () async {
      final cache = SocialMediaCache(maxParallel: 2);
      final gate = Completer<void>();
      final started = <String>[];
      Future<SocialAttachmentDraft?> Function() read(String id) => () async {
        started.add(id);
        await gate.future;
        return draft(1);
      };

      final a = cache.load('a', read('a')), b = cache.load('b', read('b'));
      final c = cache.load('c', read('c'), wanted: () => false);
      final d = cache.load('d', read('d'));
      final skipped = expectLater(c, throwsA(isA<SocialMediaSkipped>()));
      await pumpEventQueue();
      expect(started, ['a', 'b']);
      gate.complete();
      await Future.wait([a, b, d, skipped]);
      expect(started, ['a', 'b', 'd']);
    });

    test('an account or permission change drops everything', () async {
      final cache = SocialMediaCache();
      await cache.load('a', () async => draft(1));
      cache.rememberPixels('a', 10, 20);
      expect(cache.pixels('a'), (10, 20));
      SocialConnections.revision++;
      expect(cache.pixels('a'), isNull);
      expect(cache.length, 0);

      final late = cache.load('b', () async {
        MiauCloud.localAccountRevision.value++;
        return draft(1);
      });
      await expectLater(late, throwsA(isA<CloudFailure>()));
      expect(cache.length, 0);
    });
  });
}

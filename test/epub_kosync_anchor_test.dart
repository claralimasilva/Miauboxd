import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_epub.dart';
import 'package:miauboxd/local_epub_reader.dart';
import 'package:miauboxd/kosync_progress_preview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'epub_reader_test_controls.dart';
import 'local_epub_test.dart' show epub;

void main() {
  test('encodes old and new KOReader paths with exact round trip', () {
    final bytes = epub(
      firstChapter:
          '<html><body><h2>Título</h2>'
          '<p>Oi   <em>🌙mar</em></p><p hidden="">segredo</p>'
          '<p>Fim</p></body></html>',
    );
    final book = LocalEpub.parse(bytes);
    const target = (chapter: 0, paragraph: 1, offset: 4);
    const expected = '/body[1]/DocFragment[1]/body[1]/p[1]/em[1]/text()[1].1';
    expect(encodeKoSyncAnchor((bytes, book.spine, target)), expected);
    expect(resolveKoSyncAnchor((bytes, book.spine, expected)), target);
    expect(
      resolveKoSyncAnchor((
        bytes,
        book.spine,
        '/body/DocFragment[1]/body/p[1]/em/text().1',
      )),
      target,
    );
    expect(
      resolveKoSyncAnchor((
        bytes,
        book.spine,
        '/body[2]/DocFragment[1]/body[1]/p[1]/em[1]/text()[1].1',
      )),
      isNull,
    );
    expect(
      encodeKoSyncAnchor((
        bytes,
        book.spine,
        (chapter: 0, paragraph: 1, offset: 1000),
      )),
      isNull,
    );
  });

  test(
    'encoder respects unreadable spine occurrence and rejects ambiguity',
    () {
      final bytes = epub(
        firstChapter: '<html><body><img src="a"/></body></html>',
      );
      final book = LocalEpub.parse(bytes);
      const target = (chapter: 0, paragraph: 0, offset: 3);
      final pointer = encodeKoSyncAnchor((bytes, book.spine, target));
      expect(pointer, startsWith('/body[1]/DocFragment[2]/body[1]/'));
      expect(resolveKoSyncAnchor((bytes, book.spine, pointer!)), target);
      expect(
        encodeKoSyncAnchor((bytes, [...book.spine, book.spine.last], target)),
        isNull,
      );
    },
  );

  test('maps inline text through normalization and rejects unsafe paths', () {
    final bytes = epub(
      firstChapter:
          '<html><body><h2>Título</h2>'
          '<p>Oi   <em>🌙mar</em></p><p hidden="">segredo</p></body></html>',
    );
    final book = LocalEpub.parse(bytes);
    EpubAnchor? locate(String path) =>
        resolveKoSyncAnchor((bytes, book.spine, path));
    const root = '/body/DocFragment[1]/body';
    expect(locate('$root/p[1]/em/text()[1].1'), (
      chapter: 0,
      paragraph: 1,
      offset: 4,
    ));
    expect(locate('$root/p[2]/text().1'), isNull);
    expect(locate('$root/p[1]/em/text().999'), isNull);
    expect(locate('$root/../text().0'), isNull);
    expect(locate('/body/DocFragment[3]/body/p/text().0'), isNull);
  });

  test('image-only pages do not shift subsequent fragments', () {
    final bytes = epub(
      firstChapter: '<html><body><img src="a"/></body></html>',
    );
    final book = LocalEpub.parse(bytes);
    expect(book.chapters, hasLength(1));
    expect(
      resolveKoSyncAnchor((
        bytes,
        book.spine,
        '/body/DocFragment[2]/body/p/text().3',
      )),
      (chapter: 0, paragraph: 0, offset: 3),
    );
  });

  for (final accept in [false, true]) {
    testWidgets('KOSync only changes position after consent ($accept)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final bytes = epub();
      final book = LocalEpub.parse(bytes);
      final writes = <(String, int?)>[];
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Leitura',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (location, percent) async {
              writes.add((location, percent));
            },
            lookupPosition: () async {
              calls++;
              return (
                anchor: resolveKoSyncAnchor((
                  bytes,
                  book.spine,
                  '/body/DocFragment[2]/body/p/text().2',
                )),
                fraction: .72,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('72,0%'), findsOneWidget);
      expect(writes, isEmpty);
      await tester.tap(find.text(accept ? 'Ir para a posição' : 'Ficar aqui'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      if (accept) {
        expect(writes, [('epub-v1:1', null)]);
        expect(find.text('Segunda parte'), findsOneWidget);
      } else {
        expect(writes, isEmpty);
      }
    });
  }
  testWidgets('KOSync ignores results after real vertical reading scroll', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(350, 430));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final book = LocalEpub.parse(
      epub(
        firstChapter:
            '<html><body><p>${List.filled(160, 'palavra').join(' ')}</p></body></html>',
      ),
    );
    final pending = Completer<KoSyncDestination?>();
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (_, _) async {},
          lookupPosition: () => pending.future,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final body = find.byKey(const PageStorageKey('epub-text-0'));
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first,
        )
        .position;
    await tester.drag(body, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(scroll.pixels, greaterThan(0));
    pending.complete((
      anchor: (chapter: 1, paragraph: 0, offset: 2),
      fraction: .72,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Continuar de onde parou?'), findsNothing);
    expect(scroll.pixels, greaterThan(0));
  });

  testWidgets('KOSync CTA cannot move after the reader context changes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var current = true;
    final writes = <String>[];
    final book = LocalEpub.parse(epub());
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (location, _) async => writes.add(location),
          positionStillValid: () => current,
          lookupPosition: () async =>
              (anchor: (chapter: 1, paragraph: 0, offset: 2), fraction: .72),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ir para a posição'), findsOneWidget);
    current = false;
    await tester.tap(find.text('Ir para a posição'));
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('Segunda parte'), findsNothing);
  });
  testWidgets('menu A requests a fresh KOSync position after opening', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final book = LocalEpub.parse(epub());
    final writes = <String>[];
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (location, _) async => writes.add(location),
          lookupPosition: () async {
            calls++;
            if (calls == 1) return null;
            return (
              anchor: (chapter: 1, paragraph: 0, offset: 2),
              fraction: .72,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
    await showEpubControls(tester);
    await tester.tap(find.byTooltip('Aparência da leitura'));
    await tester.pumpAndSettle();
    final action = find.text('Buscar posição no KOSync');
    await tester.ensureVisible(action);
    await tester.tap(action.hitTestable());
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.textContaining('72,0%'), findsOneWidget);
    expect(writes, isEmpty);
    await tester.tap(find.text('Ir para a posição'));
    await tester.pumpAndSettle();
    expect(writes, ['epub-v1:1']);
  });

  testWidgets('manual KOSync returns to the start of the same section', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(350, 430));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final book = LocalEpub.parse(
      epub(
        firstChapter:
            '<html><body><p>${List.filled(160, 'palavra').join(' ')}</p></body></html>',
      ),
    );
    var calls = 0;
    var prepared = 0;
    final writes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (location, _) async => writes.add(location),
          lookupPosition: () async {
            calls++;
            return (
              anchor: (chapter: 0, paragraph: 0, offset: 0),
              fraction: 0.0,
            );
          },
          prepareSendPosition: (_, _, _) async {
            prepared++;
            return null;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Continuar de onde parou?'), findsNothing);

    final body = find.byKey(const PageStorageKey('epub-text-0'));
    double offset() => tester
        .state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first,
        )
        .position
        .pixels;
    await tester.drag(body, const Offset(0, -180));
    await tester.pumpAndSettle();
    final scrolled = offset();
    expect(scrolled, greaterThan(40));

    Future<void> lookup() async {
      final appearance = find.byTooltip('Aparência da leitura');
      if (appearance.evaluate().isEmpty) await showEpubControls(tester);
      await tester.tap(appearance);
      await tester.pumpAndSettle();
      final action = find.text('Buscar posição no KOSync');
      await tester.ensureVisible(action);
      await tester.tap(action.hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Continuar de onde parou?'), findsOneWidget);
    }

    await lookup();
    expect(calls, 2);
    expect(offset(), closeTo(scrolled, 1));
    await tester.tap(find.text('Ficar aqui'));
    await tester.pumpAndSettle();
    expect(offset(), closeTo(scrolled, 1));

    await lookup();
    expect(calls, 3);
    await tester.tap(find.text('Ir para a posição'));
    await tester.pumpAndSettle();
    expect(offset(), closeTo(0, 1));

    // Repeated manual consent after a fresh scroll still returns to the exact
    // start, even if the previously accepted target has the same tuple.
    await tester.drag(body, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(offset(), greaterThan(40));
    await lookup();
    expect(calls, 4);
    await tester.tap(find.text('Ir para a posição'));
    await tester.pumpAndSettle();
    expect(offset(), closeTo(0, 1));
    expect(writes, isEmpty);
    expect(prepared, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'failed lookup, changed account and reopening never send automatically',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final book = LocalEpub.parse(epub());
      final pending = Completer<KoSyncDestination?>();
      var calls = 0;
      var prepared = 0;
      var valid = true;
      final writes = <String>[];

      Widget reader() => EpubReadingPage(
        title: 'Leitura',
        book: book,
        initialLocation: 'epub-v1:0',
        onChange: (location, _) async => writes.add(location),
        positionStillValid: () => valid,
        lookupPosition: () async {
          calls++;
          if (calls == 1) throw StateError('offline');
          if (calls == 2) return pending.future;
          return null;
        },
        prepareSendPosition: (_, _, _) async {
          prepared++;
          return null;
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context)
                    .push<void>(MaterialPageRoute(builder: (_) => reader())),
                child: const Text('Abrir leitura'),
              ),
            ),
          ),
        ),
      );
      Future<void> openReader() async {
        await tester.tap(find.text('Abrir leitura'));
        await tester.pumpAndSettle();
      }

      await openReader();
      expect(calls, 1);
      expect(prepared, 0);
      await showEpubControls(tester);
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      final action = find.text('Buscar posição no KOSync');
      await tester.ensureVisible(action);
      await tester.tap(action.hitTestable());
      await tester.pumpAndSettle();
      expect(calls, 2);
      // Exercise the actual navigator exit rather than disposing the widget
      // directly. The pending GET must not show a dialog outside the reader.
      valid = false;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Abrir leitura'), findsOneWidget);
      pending.complete((
        anchor: (chapter: 1, paragraph: 0, offset: 2),
        fraction: .72,
      ));
      await tester.pumpAndSettle();
      expect(writes, isEmpty);
      expect(prepared, 0);
      expect(tester.takeException(), isNull);

      valid = true;
      await openReader();
      expect(calls, 3);
      expect(prepared, 0);
      expect(find.text('Continuar de onde parou?'), findsNothing);
      expect(writes, isEmpty);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Abrir leitura'), findsOneWidget);
      expect(prepared, 0);
    },
  );

  for (final exact in [true, false]) {
    testWidgets('manual KOSync send requires consent (exact=$exact)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final book = LocalEpub.parse(epub());
      var prepared = 0;
      var submitted = 0;
      bool? approximate;
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Leitura',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (_, _) async {},
            prepareSendPosition: (anchor, fraction, stillValid) async {
              prepared++;
              expect(stillValid(), isTrue);
              expect(anchor, (chapter: 0, paragraph: 0, offset: 0));
              expect(fraction, 0);
              return (
                exact: exact,
                remote: (
                  status: KoSyncPreviewStatus.found,
                  fraction: .75,
                  updatedAt: DateTime.utc(2026, 12, 24),
                  pointer: '/body/DocFragment[2]/body/p/text().1',
                ),
                submit: (bool allowApproximate) async {
                  submitted++;
                  approximate = allowApproximate;
                  return KoSyncPushStatus.sent;
                },
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(prepared, 0);
      expect(find.byTooltip('Aparência da leitura'), findsNothing);
      await showEpubControls(tester);
      Future<void> openSend() async {
        await tester.tap(find.byTooltip('Aparência da leitura'));
        await tester.pumpAndSettle();
        final action = find.text('Enviar posição ao KOSync');
        await tester.ensureVisible(action);
        await tester.tap(action.hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('Enviar posição ao KOSync?'), findsOneWidget);
        expect(find.textContaining('75,0%'), findsOneWidget);
      }

      await openSend();
      await tester.tap(find.text('Cancelar').hitTestable());
      await tester.pumpAndSettle();
      expect(submitted, 0);

      await openSend();
      await tester.tap(
        find
            .text(exact ? 'Enviar posição' : 'Enviar só percentual')
            .hitTestable(),
      );
      await tester.pumpAndSettle();
      expect(prepared, 2);
      expect(submitted, 1);
      expect(approximate, !exact);
    });
  }

  testWidgets('owner change during manual KOSync confirmation prevents send', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final book = LocalEpub.parse(epub());
    var valid = true;
    var submitted = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (_, _) async {},
          positionStillValid: () => valid,
          prepareSendPosition: (_, _, _) async => (
            exact: true,
            remote: (
              status: KoSyncPreviewStatus.empty,
              fraction: null,
              updatedAt: null,
              pointer: null,
            ),
            submit: (bool _) async {
              submitted++;
              return KoSyncPushStatus.sent;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Aparência da leitura'), findsNothing);
    await showEpubControls(tester);
    await tester.tap(find.byTooltip('Aparência da leitura'));
    await tester.pumpAndSettle();
    final action = find.text('Enviar posição ao KOSync');
    await tester.ensureVisible(action);
    await tester.tap(action.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Enviar posição ao KOSync?'), findsOneWidget);
    valid = false;
    await tester.tap(find.text('Enviar posição').hitTestable());
    await tester.pumpAndSettle();
    expect(submitted, 0);
  });
  for (final opted in [false, true]) {
    testWidgets('clean auto-resume opening decision ($opted)', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final bytes = epub();
      final book = LocalEpub.parse(bytes);
      final writes = <(String, int?)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Leitura',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (location, percent) async {
              writes.add((location, percent));
            },
            lookupPosition: () async =>
                (anchor: (chapter: 1, paragraph: 0, offset: 0), fraction: .2),
            mayAutoResume: (_) async => opted,
            autoResumeStillValid: () => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (opted) {
        expect(find.text('Ir para a posição'), findsNothing);
        expect(writes, contains(('epub-v1:1', null)));
      } else {
        expect(find.text('Ir para a posição'), findsOneWidget);
        await tester.tap(find.text('Ficar aqui'));
        await tester.pumpAndSettle();
        expect(writes, isEmpty);
      }
    });
  }
  testWidgets('revoked resume consent during async decision cannot move', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final book = LocalEpub.parse(epub());
    final decision = Completer<bool>();
    var currentConsent = true;
    final writes = <(String, int?)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: EpubReadingPage(
          title: 'Leitura',
          book: book,
          initialLocation: 'epub-v1:0',
          onChange: (location, percent) async {
            writes.add((location, percent));
          },
          lookupPosition: () async =>
              (anchor: (chapter: 1, paragraph: 0, offset: 0), fraction: .2),
          mayAutoResume: (_) => decision.future,
          autoResumeStillValid: () => currentConsent,
        ),
      ),
    );
    await tester.pumpAndSettle();
    currentConsent = false;
    decision.complete(true);
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('Ir para a posição'), findsNothing);
  });
  testWidgets(
    'font preview activation during resume decision blocks native jump',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'epub_reader_appearance_v1': '{"bookStyle":true,"originalFonts":false}',
      });
      final book = LocalEpub.parse(epub());
      final decision = Completer<bool>();
      final preview = Completer<LocalEpub?>();
      var checked = false;
      var previewStarted = false;
      final writes = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: EpubReadingPage(
            title: 'Leitura',
            book: book,
            initialLocation: 'epub-v1:0',
            onChange: (location, _) async {
              writes.add(location);
            },
            lookupPosition: () async =>
                (anchor: (chapter: 1, paragraph: 0, offset: 0), fraction: .2),
            mayAutoResume: (_) {
              checked = true;
              return decision.future;
            },
            autoResumeStillValid: () => true,
            loadAndroidPreviewBook: () {
              previewStarted = true;
              return preview.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(checked, isTrue);
      expect(previewStarted, isFalse);
      await showEpubControls(tester);
      await tester.tap(find.byTooltip('Aparência da leitura'));
      await tester.pumpAndSettle();
      final originalFonts = find.text('Fonte original do EPUB');
      await tester.ensureVisible(originalFonts);
      await tester.tap(originalFonts.hitTestable());
      await tester.pump();
      expect(previewStarted, isTrue);
      // Pop the modal itself; this bottom sheet has no BackButton widget.
      Navigator.of(tester.element(originalFonts)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Aparência da leitura'), findsNothing);
      expect(find.byType(EpubReadingPage), findsOneWidget);
      decision.complete(true);
      await tester.pump();
      expect(writes, isEmpty);
      expect(find.text('Ir para a posição'), findsNothing);
      preview.complete(null);
      await tester.pumpAndSettle();
    },
  );
}

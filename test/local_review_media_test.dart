import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:miauboxd/social_review_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_store.dart';
import 'package:miauboxd/local_review_media.dart';
import 'package:miauboxd/social_attachment_picker.dart';

MediaEntry work({String body = 'Resenha', bool private = true}) => MediaEntry(
  id: 'work',
  title: 'Livro',
  kind: MediaKind.book,
  review: body,
  privateReview: private,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final gif = SocialAttachmentDraft(
    base64Decode('R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7'),
    'image/gif',
  );
  final png = SocialAttachmentDraft(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX1sAAAAASUVORK5CYII=',
    ),
    'image/png',
  );

  test('private image and GIF persist locally without cloud codec fields', () async {
    final dir = await Directory.systemTemp.createTemp('miau-private-media');
    addTearDown(() => dir.delete(recursive: true));
    SharedPreferences.setMockInitialValues({
      'library_v1': encodeLibrary([work()]),
    });
    final prefs = await SharedPreferences.getInstance();
    Future<LibraryStore> open() => LibraryStore.open(
      prefs,
      factory: databaseFactoryFfi,
      path: '${dir.path}/library.db',
    );
    var store = await open();
    var observed = await store.readLocalReviewMedia(
      work(),
      0,
      'offline',
      () => true,
    );
    LocalReviewMediaChange change(
      LocalReviewMediaAction action, {
      String? token,
      SocialAttachmentDraft? draft,
      String owner = 'offline',
      bool valid = true,
    }) => LocalReviewMediaChange(
      owner: owner,
      episode: 0,
      expectedToken: token,
      action: action,
      current: () => valid,
      draft: draft,
      expectedIncarnation: observed.incarnation,
      expectedReviewHash: observed.reviewHash,
    );
    expect(
      await store.saveEntry(
        work(),
        media: change(LocalReviewMediaAction.replace, draft: gif),
      ),
      isTrue,
    );
    final first = (await store.readLocalReviewMedia(
      work(),
      0,
      'offline',
      () => true,
    )).media;
    expect(first!.draft.bytes, gif.bytes);
    final token = first.token;
    await store.close();

    store = await open();
    addTearDown(store.close);
    observed = await store.readLocalReviewMedia(
      work(),
      0,
      'offline',
      () => true,
    );
    final reopened = observed.media;
    expect(reopened!.token, token);
    expect(reopened.draft.bytes, gif.bytes);
    expect(
      (await store.readLocalReviewMedia(
        work(),
        0,
        'other-account',
        () => true,
      )).media,
      isNull,
    );
    expect(encodeLibrary(await store.read()), encodeLibrary([work()]));
    expect(encodeLibrary(await store.read()), isNot(contains(token)));

    // Explicit retain-local action when publishing text never serializes media.
    final public = work(private: false);
    expect(
      await store.saveEntry(
        public,
        media: change(LocalReviewMediaAction.keep, token: token),
      ),
      isTrue,
    );
    observed = await store.readLocalReviewMedia(
      public,
      0,
      'offline',
      () => true,
    );
    expect(observed.media!.draft.bytes, gif.bytes);
    expect(encodeLibrary(await store.read()), encodeLibrary([public]));

    expect(
      await store.saveEntry(
        public,
        media: change(LocalReviewMediaAction.replace, token: token, draft: png),
      ),
      isTrue,
    );
    observed = await store.readLocalReviewMedia(
      public,
      0,
      'offline',
      () => true,
    );
    final second = observed.media;
    expect(second!.token, isNot(token));
    expect(second.draft.bytes, png.bytes);
    expect(
      await store.saveEntry(
        work(),
        media: change(LocalReviewMediaAction.keep, token: token),
      ),
      isFalse,
    );
    expect((await store.read()).single.privateReview, isFalse);
    expect(
      await store.saveEntry(
        work(),
        media: change(
          LocalReviewMediaAction.keep,
          token: second.token,
          valid: false,
        ),
      ),
      isFalse,
    );
    expect((await store.read()).single.privateReview, isFalse);

    // The same ID and identical payload during restore never revive the link.
    expect(await store.save([public], replaceLocalMedia: true), isTrue);
    expect(
      (await store.readLocalReviewMedia(
        public,
        0,
        'offline',
        () => true,
      )).media,
      isNull,
    );
    expect(await store.db.query('local_review_media'), hasLength(1));
    expect(await store.save([public]), isTrue);
    expect(
      (await store.readLocalReviewMedia(
        public,
        0,
        'offline',
        () => true,
      )).media,
      isNull,
    );
  });

  test('reject remote GIF references and malformed bytes atomically', () async {
    SharedPreferences.setMockInitialValues({
      'library_v1': encodeLibrary([work()]),
    });
    final store = await LibraryStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    final observed = await store.readLocalReviewMedia(
      work(),
      0,
      'offline',
      () => true,
    );
    for (final draft in [
      SocialAttachmentDraft.giphy('external', 'https://example.invalid/a.gif'),
      SocialAttachmentDraft(Uint8List.fromList([1, 2, 3]), 'image/png'),
    ]) {
      expect(
        await store.saveEntry(
          work(body: 'Changed'),
          media: LocalReviewMediaChange(
            owner: 'offline',
            episode: 0,
            expectedToken: null,
            action: LocalReviewMediaAction.replace,
            draft: draft,
            current: () => true,
            expectedIncarnation: observed.incarnation,
            expectedReviewHash: observed.reviewHash,
          ),
        ),
        isFalse,
      );
      expect((await store.read()).single.review, 'Resenha');
    }
  });

  test(
    'stale null-token draft cannot attach after same-ID restore or recreation',
    () async {
      SharedPreferences.setMockInitialValues({
        'library_v1': encodeLibrary([work()]),
      });
      final store = await LibraryStore.open(
        await SharedPreferences.getInstance(),
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      final before = await store.readLocalReviewMedia(
        work(),
        0,
        'offline',
        () => true,
      );
      expect(before.media, isNull);
      LocalReviewMediaChange delayed(LocalReviewMediaSnapshot snapshot) =>
          LocalReviewMediaChange(
            owner: 'offline',
            episode: 0,
            expectedToken: null,
            action: LocalReviewMediaAction.replace,
            draft: gif,
            current: () => true,
            expectedIncarnation: snapshot.incarnation,
            expectedReviewHash: snapshot.reviewHash,
          );
      expect(await store.save([work()], replaceLocalMedia: true), isTrue);
      expect(await store.saveEntry(work(), media: delayed(before)), isFalse);
      final restored = await store.readLocalReviewMedia(
        work(),
        0,
        'offline',
        () => true,
      );
      expect(restored.incarnation, isNot(before.incarnation));
      expect(await store.save([]), isTrue);
      expect(await store.save([work()]), isTrue);
      expect(await store.saveEntry(work(), media: delayed(restored)), isFalse);
      final newWork = await store.readLocalReviewMedia(
        work(),
        0,
        'offline',
        () => true,
      );
      expect(newWork.media, isNull);
      expect(await store.saveEntry(work(), media: delayed(newWork)), isTrue);
    },
  );

  test('same-id incarnation replacement retires private media', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LibraryStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    final first = work()..ensureIncarnationId();
    expect(await store.save([first]), isTrue);
    final before = await store.readLocalReviewMedia(
      first,
      0,
      'offline',
      () => true,
    );
    expect(
      await store.saveEntry(
        first,
        previous: first,
        media: LocalReviewMediaChange(
          owner: 'offline',
          episode: 0,
          expectedToken: null,
          action: LocalReviewMediaAction.replace,
          draft: gif,
          current: () => true,
          expectedIncarnation: before.incarnation,
          expectedReviewHash: before.reviewHash,
        ),
      ),
      isTrue,
    );
    final replacement = work()..ensureIncarnationId();
    expect(replacement.incarnationId, isNot(first.incarnationId));
    expect(await store.save([replacement]), isTrue);
    await expectLater(
      store.readLocalReviewMedia(first, 0, 'offline', () => true),
      throwsA(isA<StateError>()),
    );
    expect(
      (await store.readLocalReviewMedia(
        replacement,
        0,
        'offline',
        () => true,
      )).media,
      isNull,
    );
    expect(await store.db.query('local_review_media'), hasLength(1));
  });

  testWidgets('account revision removes attachment preview and action', (
    tester,
  ) async {
    final revision = ValueNotifier(0);
    addTearDown(revision.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LocalReviewAccountGuard(
          revision: revision,
          current: () => revision.value == 0,
          builder: () => const Column(
            children: [Text('private image'), Text('Usar anexo local')],
          ),
        ),
      ),
    );
    expect(find.text('private image'), findsOneWidget);
    revision.value++;
    await tester.pump();
    expect(find.text('private image'), findsNothing);
    expect(find.text('Usar anexo local'), findsNothing);
    expect(find.text('Conta alterada. Reabra a resenha.'), findsOneWidget);
  });
}

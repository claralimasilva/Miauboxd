import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_store.dart';
import 'package:miauboxd/local_review_media.dart';
import 'package:miauboxd/social_attachment_picker.dart';

MediaEntry work({String body = 'Resenha', bool private = true}) =>
    MediaEntry(id: 'work', title: 'Livro', kind: MediaKind.book,
      review: body, privateReview: private);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final gif = SocialAttachmentDraft(
    base64Decode('R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7'),
    'image/gif',
  );
  final png = SocialAttachmentDraft(
    base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX1sAAAAASUVORK5CYII='),
    'image/png',
  );

  test('private image and GIF persist locally without cloud codec fields', () async {
    final dir = await Directory.systemTemp.createTemp('miau-private-media');
    addTearDown(() => dir.delete(recursive: true));
    SharedPreferences.setMockInitialValues({'library_v1': encodeLibrary([work()])});
    final prefs = await SharedPreferences.getInstance();
    Future<LibraryStore> open() => LibraryStore.open(prefs,
      factory: databaseFactoryFfi, path: '${dir.path}/library.db');
    var store = await open();
    LocalReviewMediaChange change(LocalReviewMediaAction action, {String? token,
      SocialAttachmentDraft? draft, String owner = 'offline', bool valid = true}) =>
      LocalReviewMediaChange(owner: owner, episode: 0, expectedToken: token,
        action: action, current: () => valid, draft: draft);
    expect(await store.saveEntry(work(), media: change(LocalReviewMediaAction.replace, draft: gif)), isTrue);
    final first = await store.readLocalReviewMedia(work(), 0, 'offline', () => true);
    expect(first!.draft.bytes, gif.bytes);
    final token = first.token;
    await store.close();

    store = await open();
    addTearDown(store.close);
    final reopened = await store.readLocalReviewMedia(work(), 0, 'offline', () => true);
    expect(reopened!.token, token);
    expect(reopened.draft.bytes, gif.bytes);
    expect(await store.readLocalReviewMedia(work(), 0, 'other-account', () => true), isNull);
    expect(encodeLibrary(await store.read()), encodeLibrary([work()]));
    expect(encodeLibrary(await store.read()), isNot(contains(token)));

    // Explicit retain-local action when publishing text never serializes media.
    final public = work(private: false);
    expect(await store.saveEntry(public, media: change(LocalReviewMediaAction.keep, token: token)), isTrue);
    expect((await store.readLocalReviewMedia(public, 0, 'offline', () => true))!.draft.bytes, gif.bytes);
    expect(encodeLibrary(await store.read()), encodeLibrary([public]));

    expect(await store.saveEntry(public, media: change(LocalReviewMediaAction.replace,
      token: token, draft: png)), isTrue);
    final second = await store.readLocalReviewMedia(public, 0, 'offline', () => true);
    expect(second!.token, isNot(token));
    expect(second.draft.bytes, png.bytes);
    expect(await store.saveEntry(work(), media: change(LocalReviewMediaAction.keep,
      token: token)), isFalse);
    expect((await store.read()).single.privateReview, isFalse);
    expect(await store.saveEntry(work(), media: change(LocalReviewMediaAction.keep,
      token: second.token, valid: false)), isFalse);
    expect((await store.read()).single.privateReview, isFalse);

    // The same ID and identical payload during restore never revive the link.
    expect(await store.save([public], replaceLocalMedia: true), isTrue);
    expect(await store.readLocalReviewMedia(public, 0, 'offline', () => true), isNull);
    expect(await store.db.query('local_review_media'), hasLength(1));
    expect(await store.save([public]), isTrue);
    expect(await store.readLocalReviewMedia(public, 0, 'offline', () => true), isNull);
  });

  test('reject remote GIF references and malformed bytes atomically', () async {
    SharedPreferences.setMockInitialValues({'library_v1': encodeLibrary([work()])});
    final store = await LibraryStore.open(await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi, path: inMemoryDatabasePath);
    addTearDown(store.close);
    for (final draft in [
      SocialAttachmentDraft.giphy('external', 'https://example.invalid/a.gif'),
      SocialAttachmentDraft(Uint8List.fromList([1,2,3]), 'image/png'),
    ]) {
      expect(await store.saveEntry(work(body: 'Changed'), media:
        LocalReviewMediaChange(owner: 'offline', episode: 0, expectedToken: null,
          action: LocalReviewMediaAction.replace, draft: draft, current: () => true)), isFalse);
      expect((await store.read()).single.review, 'Resenha');
    }
  });
}

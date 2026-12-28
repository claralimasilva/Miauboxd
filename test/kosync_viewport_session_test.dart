import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/kosync_progress_preview.dart';
import 'package:miauboxd/kosync_viewport_session.dart';
import 'package:miauboxd/local_epub.dart';

const local = (chapter: 0, paragraph: 0, offset: 8);
const earlier = (chapter: 0, paragraph: 0, offset: 2);
const token = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const document = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

String pointer(EpubAnchor anchor) =>
    '/body[1]/DocFragment[1]/body[1]/p[1]/text()[1].${anchor.offset}';

KoSyncPreview marker(EpubAnchor anchor, int seconds, double fraction) => (
  status: KoSyncPreviewStatus.found,
  pointer: pointer(anchor),
  fraction: fraction,
  updatedAt: DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
);

void main() {
  final old = marker(local, 10, .8);
  final fresh = marker(earlier, 20, .2);
  final checkpoint = KoSyncViewportCheckpoint(
    token: token,
    document: document,
    location: 'epub-v1:0',
    revision: 'rev1',
    anchor: local,
    remote: old,
  );

  test(
    'latest receipt wins even backwards only on clean exact local anchor',
    () async {
      KoSyncPreview remote = fresh;
      bool valid = true;
      final access = KoSyncViewportAccess(
        token: token,
        document: document,
        current: () async => valid,
        fetch: () async => remote,
        resolve: (value) async => value == pointer(earlier) ? earlier : local,
        encode: (anchor) async => pointer(anchor),
        send: (_, _, _, _) async => throw StateError('No PUT on open'),
      );
      Future<KoSyncViewportDecision> open({
        String? location = 'epub-v1:0',
        String? revision = 'rev1',
        KoSyncViewportCheckpoint? clean,
      }) => startKoSyncViewport(
        access: access,
        local: local,
        location: location,
        revision: revision,
        checkpoint: clean,
        visible: (_) => true,
        markerCurrent: () async => valid,
      );
      final restored = KoSyncViewportCheckpoint.decode(checkpoint.toJson());
      expect(restored, isNotNull);
      expect((await open(clean: restored)).initial, earlier);
      expect((await open(clean: restored)).canSend, isTrue);
      expect((await open()).initial, local);
      expect((await open()).canSend, isFalse);
      expect((await open(location: null)).initial, earlier);
      expect(
        (await open(clean: restored, revision: 'newRevision')).initial,
        local,
      );
      remote = marker(earlier, 9, .9);
      expect((await open(clean: restored)).canSend, isFalse);
      remote = marker(earlier, 10, .4);
      expect((await open(clean: restored)).canSend, isFalse);
      remote = (
        status: KoSyncPreviewStatus.found,
        pointer: '/ambiguous',
        fraction: .3,
        updatedAt: DateTime.utc(2026),
      );
      expect((await open(clean: restored)).canSend, isFalse);
      valid = false;
      expect((await open(clean: restored)).canSend, isFalse);
    },
  );

  test(
    'close does one PUT, read-back verifies exact marker without retry',
    () async {
      var reads = 0, sends = 0;
      var current = true;
      KoSyncPreview remote = old;
      final access = KoSyncViewportAccess(
        token: token,
        document: document,
        current: () async => current,
        fetch: () async {
          reads++;
          return remote;
        },
        resolve: (_) async => null,
        encode: (anchor) async => pointer(anchor),
        send: (value, fraction, stillCurrent, active) async {
          expect(await stillCurrent(), isTrue);
          expect(active(), isTrue);
          sends++;
          expect(value, pointer(earlier));
          expect(fraction, .2);
          remote = fresh;
          // Timeout does not mean PUT failed. Readback may still prove it.
          return KoSyncPushStatus.unconfirmed;
        },
      );
      Future<KoSyncViewportFinish> close() => finishKoSyncViewport(
        access: access,
        opening: old,
        anchor: earlier,
        fraction: .2,
        markerCurrent: () async => current,
        sessionActive: () => current,
      );
      final sent = await close();
      expect(sent.confirmed, fresh);
      expect(sends, 1);
      expect(reads, 2);
      final conflicted = await close();
      expect(conflicted.confirmed, isNull);
      expect(sends, 1);
      expect(reads, 3);
      current = false;
      await close();
      expect(reads, 3);
      expect(sends, 1);
    },
  );

  test('uncertain write with different readback never retries', () async {
    var reads = 0, sends = 0;
    final access = KoSyncViewportAccess(
      token: token,
      document: document,
      current: () async => true,
      fetch: () async {
        reads++;
        return old;
      },
      resolve: (_) async => null,
      encode: (anchor) async => pointer(anchor),
      send: (_, _, _, _) async {
        sends++;
        return KoSyncPushStatus.unconfirmed;
      },
    );
    final result = await finishKoSyncViewport(
      access: access,
      opening: old,
      anchor: earlier,
      fraction: .2,
      markerCurrent: () async => true,
      sessionActive: () => true,
    );
    expect(result.confirmed, isNull);
    expect(result.notice, contains('não confirmado'));
    expect(reads, 2);
    expect(sends, 1);
  });
}

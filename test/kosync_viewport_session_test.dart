import 'dart:async';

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
    'manual exact request needs explicit confirmation and never guesses',
    () async {
      var valid = true;
      var pointerValid = true;
      var confirmations = 0;
      final access = KoSyncViewportManualAccess(
        preview: fresh,
        current: () async => valid,
        active: () => valid,
        resolve: (_) async => earlier,
        encode: (anchor) async => pointerValid ? pointer(anchor) : '/different',
      );
      Future<KoSyncViewportDecision> request(
        bool accept, {
        bool stale = false,
      }) => startManualKoSyncViewport(
        access: access,
        local: local,
        visible: (_) => true,
        markerCurrent: () async => valid,
        confirmMove: (_) async {
          confirmations++;
          if (stale) valid = false;
          return accept;
        },
      );
      final declined = await request(false);
      expect(declined.initial, local);
      expect(declined.remote, isNull);
      final accepted = await request(true);
      expect(accepted.initial, earlier);
      expect(accepted.remote, fresh);
      expect(confirmations, 2);
      pointerValid = false;
      expect((await request(true)).initial, local);
      expect(confirmations, 2);
      pointerValid = true;
      expect((await request(true, stale: true)).initial, local);
      expect(confirmations, 3);
    },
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
        active: () => true,
        fetch: () async => remote,
        resolve: (value) async => value == pointer(earlier) ? earlier : local,
        encode: (anchor) async => pointer(anchor),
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
      expect((await open(clean: restored)).remote, fresh);
      expect((await open()).initial, local);
      expect((await open()).remote, isNull);
      expect((await open(location: null)).initial, earlier);
      expect(
        (await open(clean: restored, revision: 'newRevision')).initial,
        local,
      );
      remote = marker(local, 9, .9);
      expect((await open(clean: restored)).remote, isNull);
      remote = marker(earlier, 9, .9);
      expect((await open(clean: restored)).remote, isNull);
      remote = marker(earlier, 10, .4);
      expect((await open(clean: restored)).remote, isNull);
      remote = (
        status: KoSyncPreviewStatus.found,
        pointer: '/ambiguous',
        fraction: .3,
        updatedAt: DateTime.utc(2026),
      );
      expect((await open(clean: restored)).remote, isNull);
      valid = false;
      expect((await open(clean: restored)).remote, isNull);
    },
  );

  test(
    'in-flight GET is discarded when another session replaces the marker',
    () async {
      final response = Completer<KoSyncPreview>();
      final requested = Completer<void>();
      var currentMarker = true;
      final access = KoSyncViewportAccess(
        token: token,
        document: document,
        current: () async => true,
        active: () => true,
        fetch: () {
          requested.complete();
          return response.future;
        },
        resolve: (_) async => fail('a stale session cannot resolve a pointer'),
        encode: (_) async => fail('a stale session cannot encode a pointer'),
      );
      final pending = startKoSyncViewport(
        access: access,
        local: local,
        location: checkpoint.location,
        revision: checkpoint.revision,
        checkpoint: checkpoint,
        visible: (_) => true,
        markerCurrent: () async => currentMarker,
      );
      await requested.future;
      currentMarker = false;
      response.complete(fresh);
      final decision = await pending;
      expect(decision.initial, local);
      expect(decision.remote, isNull);
    },
  );

  test('failed GET preserves local progress without retry', () async {
    var reads = 0;
    final access = KoSyncViewportAccess(
      token: token,
      document: document,
      current: () async => true,
      active: () => true,
      fetch: () async {
        reads++;
        throw StateError('offline');
      },
      resolve: (_) async => fail('there is no pointer'),
      encode: (_) async => fail('there is no pointer'),
    );
    final decision = await startKoSyncViewport(
      access: access,
      local: local,
      location: checkpoint.location,
      revision: checkpoint.revision,
      checkpoint: checkpoint,
      visible: (_) => true,
      markerCurrent: () async => true,
    );
    expect(reads, 1);
    expect(decision.initial, local);
    expect(decision.remote, isNull);
  });

  test(
    'closing refuses a newer server marker and a revoked local session',
    () async {
      var remote = fresh;
      var active = true;
      var staleOnFetch = false;
      var reads = 0;
      var sends = 0;
      final access = KoSyncViewportAccess(
        token: token,
        document: document,
        current: () async => active,
        active: () => active,
        resolve: (_) async => null,
        encode: (at) async => pointer(at),
        fetch: () async {
          reads++;
          if (staleOnFetch) active = false;
          return remote;
        },
        sendOnClose: (_, _, _, _) async {
          sends++;
          return KoSyncPushStatus.sent;
        },
      );
      Future<KoSyncViewportFinish> close() => finishKoSyncViewport(
        access: access,
        opening: old,
        anchor: earlier,
        fraction: .2,
        markerCurrent: () async => true,
        sessionActive: () => active,
      );
      expect((await close()).notice, contains('remota mudou'));
      remote = old;
      staleOnFetch = true;
      expect((await close()).confirmed, isNull);
      expect(reads, 2);
      expect(sends, 0);
    },
  );

  test('closing never retries an uncertain send', () async {
    var reads = 0;
    var sends = 0;
    final access = KoSyncViewportAccess(
      token: token,
      document: document,
      current: () async => true,
      active: () => true,
      resolve: (_) async => null,
      encode: (at) async => pointer(at),
      fetch: () async {
        reads++;
        return old;
      },
      sendOnClose: (_, _, _, _) async {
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
    expect(result.notice, contains('envio não confirmado'));
    expect(reads, 2);
    expect(sends, 1);
  });
}

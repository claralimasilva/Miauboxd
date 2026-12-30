import 'dart:convert';

import 'kosync_progress_preview.dart';
import 'local_epub.dart';

/// Server timestamps order accepted updates, not offline reading time.
/// The stock KOSync protocol offers no conditional write.
class KoSyncViewportAccess {
  const KoSyncViewportAccess({
    required this.token,
    required this.document,
    required this.current,
    required this.active,
    required this.fetch,
    required this.resolve,
    required this.encode,
    this.sendOnClose,
  });

  final String token, document;
  final Future<bool> Function() current;
  final bool Function() active;
  final Future<KoSyncPreview> Function() fetch;
  final Future<EpubAnchor?> Function(String pointer) resolve;
  final Future<String?> Function(EpubAnchor anchor) encode;
  final Future<KoSyncPushStatus> Function(
    String pointer,
    double fraction,
    Future<bool> Function() current,
    bool Function() active,
  )?
  sendOnClose;
}

/// Explicit, single-use read request. It never enables automatic resume or
/// automatic upload, and carries no persisted auto-resume token.
class KoSyncViewportManualAccess {
  const KoSyncViewportManualAccess({
    required this.preview,
    required this.current,
    required this.active,
    required this.resolve,
    required this.encode,
  });

  final KoSyncPreview preview;
  final Future<bool> Function() current;
  final bool Function() active;
  final Future<EpubAnchor?> Function(String pointer) resolve;
  final Future<String?> Function(EpubAnchor anchor) encode;
}

class KoSyncViewportCheckpoint {
  const KoSyncViewportCheckpoint({
    required this.token,
    required this.document,
    required this.location,
    required this.revision,
    required this.anchor,
    required this.remote,
  });

  final String token, document, location, revision;
  final EpubAnchor anchor;
  final KoSyncPreview remote;

  bool matches(
    KoSyncViewportAccess access,
    String? location,
    String? revision,
    EpubAnchor anchor,
  ) =>
      token == access.token &&
      document == access.document &&
      this.location == location &&
      this.revision == revision &&
      this.anchor == anchor;

  Object toJson() => {
    'token': token,
    'document': document,
    'location': location,
    'revision': revision,
    'anchor': [anchor.chapter, anchor.paragraph, anchor.offset],
    'pointer': remote.pointer,
    'fraction': remote.fraction,
    'stamp': remote.updatedAt?.millisecondsSinceEpoch,
  };

  static KoSyncViewportCheckpoint? decode(Object? raw) {
    try {
      if (raw is! Map || jsonEncode(raw).length > 4096) return null;
      final token = raw['token'] as String;
      final document = raw['document'] as String;
      final location = raw['location'] as String;
      final revision = raw['revision'] as String;
      final anchor = raw['anchor'] as List;
      final pointer = raw['pointer'] as String;
      final fraction = (raw['fraction'] as num).toDouble();
      final stamp = raw['stamp'] as int;
      final hex = RegExp(r'^[a-f0-9]{32}$');
      if (!hex.hasMatch(token) ||
          !hex.hasMatch(document) ||
          !RegExp(r'^epub-v1:[0-9]{1,8}$').hasMatch(location) ||
          revision.isEmpty ||
          revision.length > 128 ||
          anchor.length != 3 ||
          anchor.any((value) => value is! int || value < 0) ||
          pointer.isEmpty ||
          pointer.length > 2048 ||
          !fraction.isFinite ||
          fraction < 0 ||
          fraction > 1 ||
          stamp <= 0 ||
          stamp > 253402300799000) {
        return null;
      }
      return KoSyncViewportCheckpoint(
        token: token,
        document: document,
        location: location,
        revision: revision,
        anchor: (
          chapter: anchor[0] as int,
          paragraph: anchor[1] as int,
          offset: anchor[2] as int,
        ),
        remote: (
          status: KoSyncPreviewStatus.found,
          pointer: pointer,
          fraction: fraction,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true),
        ),
      );
    } catch (_) {
      return null;
    }
  }
}

class KoSyncViewportDecision {
  const KoSyncViewportDecision(this.initial, this.remote, this.notice);
  final EpubAnchor initial;
  final KoSyncPreview? remote;
  final String? notice;
}

/// No positional guess. A first ambiguous local marker is preserved; a clean
/// checkpoint permits a newer accepted remote timestamp, even at lower %.
Future<KoSyncViewportDecision> startKoSyncViewport({
  required KoSyncViewportAccess access,
  required EpubAnchor local,
  required String? location,
  required String? revision,
  required KoSyncViewportCheckpoint? checkpoint,
  required bool Function(EpubAnchor) visible,
  required Future<bool> Function() markerCurrent,
}) async {
  KoSyncViewportDecision hold(String notice) =>
      KoSyncViewportDecision(local, null, notice);
  try {
    if (!await access.current() || !await markerCurrent()) {
      return hold('KOSync: posição local preservada.');
    }
    final remote = await access.fetch();
    if (!await access.current() || !await markerCurrent()) {
      return hold('KOSync: posição local preservada.');
    }
    if (remote.status == KoSyncPreviewStatus.empty) {
      return KoSyncViewportDecision(local, remote, null);
    }
    if (remote.status != KoSyncPreviewStatus.found ||
        remote.pointer == null ||
        remote.updatedAt == null) {
      return hold('KOSync indisponível. Posição local preservada.');
    }
    final target = await access.resolve(remote.pointer!);
    // KOReader permits omitting [1] on any step. Compare normalized
    // structural pointers rather than accepting a rounded/clamped anchor.
    final encoded = target == null ? null : await access.encode(target);
    if (target == null ||
        encoded == null ||
        _pointer(encoded) != _pointer(remote.pointer) ||
        !visible(target) ||
        !await access.current() ||
        !await markerCurrent()) {
      return hold(
        'KOSync: posição diferente ou incompatível. Mantida a posição local.',
      );
    }
    final clean =
        checkpoint != null &&
        checkpoint.matches(access, location, revision, local);
    final previous = clean ? checkpoint.remote.updatedAt : null;
    if (previous != null && remote.updatedAt!.isBefore(previous)) {
      return hold('KOSync: posição remota anterior. Mantida a posição local.');
    }
    if (target == local ||
        location == null ||
        (previous != null && remote.updatedAt!.isAfter(previous))) {
      return KoSyncViewportDecision(target, remote, null);
    }
    return hold('KOSync: conflito de posição. Mantida a posição local.');
  } catch (_) {
    return hold('KOSync indisponível. Posição local preservada.');
  }
}

/// An explicit lookup can accept a different exact marker only after the
/// user confirms. As with automatic resume, no approximate fallback exists.
Future<KoSyncViewportDecision> startManualKoSyncViewport({
  required KoSyncViewportManualAccess access,
  required EpubAnchor local,
  required bool Function(EpubAnchor) visible,
  required Future<bool> Function() markerCurrent,
  required Future<bool> Function(double fraction) confirmMove,
}) async {
  KoSyncViewportDecision hold(String? notice) =>
      KoSyncViewportDecision(local, null, notice);
  bool active() => access.active();
  Future<bool> current() async =>
      active() && await access.current() && await markerCurrent() && active();
  try {
    if (!await current()) return hold('KOSync: posição local preservada.');
    final remote = access.preview;
    final fraction = remote.fraction;
    if (remote.status != KoSyncPreviewStatus.found ||
        remote.pointer == null ||
        fraction == null ||
        !fraction.isFinite ||
        fraction < 0 ||
        fraction > 1) {
      return hold('KOSync indisponível. Posição local preservada.');
    }
    final target = await access.resolve(remote.pointer!);
    final encoded = target == null ? null : await access.encode(target);
    if (target == null ||
        encoded == null ||
        _pointer(encoded) != _pointer(remote.pointer) ||
        !visible(target) ||
        !await current()) {
      return hold('KOSync: não foi possível localizar a posição exata.');
    }
    if (target != local && !await confirmMove(fraction)) return hold(null);
    if (!await current()) return hold('KOSync: posição local preservada.');
    return KoSyncViewportDecision(target, remote, null);
  } catch (_) {
    return hold('KOSync indisponível. Posição local preservada.');
  }
}

String? _pointer(String? value) => value?.replaceAll('[1]', '');

typedef KoSyncViewportFinish = ({KoSyncPreview? confirmed, String? notice});

/// One online attempt against the marker observed on open. Stock servers
/// still have a race between the GET and the unconditional PUT.
Future<KoSyncViewportFinish> finishKoSyncViewport({
  required KoSyncViewportAccess access,
  required KoSyncPreview opening,
  required EpubAnchor anchor,
  required double fraction,
  required Future<bool> Function() markerCurrent,
  required bool Function() sessionActive,
}) async {
  const held = (confirmed: null, notice: 'KOSync: posição local preservada.');
  bool active() => sessionActive() && access.active();
  Future<bool> current() async =>
      active() && await access.current() && await markerCurrent() && active();
  final send = access.sendOnClose;
  if (send == null || !fraction.isFinite || fraction < 0 || fraction > 1) {
    return held;
  }
  try {
    if (!await current()) return held;
    final pointer = await access.encode(anchor);
    if (pointer == null || !await current()) return held;
    final fresh = await access.fetch();
    if (!await current()) return held;
    if (fresh.status != KoSyncPreviewStatus.found &&
        fresh.status != KoSyncPreviewStatus.empty) {
      return held;
    }
    if (fresh != opening) {
      return (
        confirmed: null,
        notice: 'KOSync: a posição remota mudou. Posição local preservada.',
      );
    }
    if (_pointer(fresh.pointer) == _pointer(pointer)) {
      return (confirmed: fresh, notice: null);
    }

    final status = await send(pointer, fraction, current, active);
    if (status != KoSyncPushStatus.sent &&
        status != KoSyncPushStatus.unconfirmed) {
      return held;
    }
    if (!await current()) return held;
    final received = await access.fetch();
    if (!await current()) return held;
    if (received.status != KoSyncPreviewStatus.found ||
        received.updatedAt == null ||
        _pointer(received.pointer) != _pointer(pointer)) {
      return (
        confirmed: null,
        notice: 'KOSync: envio não confirmado. Posição local preservada.',
      );
    }
    return (confirmed: received, notice: null);
  } catch (_) {
    return held;
  }
}

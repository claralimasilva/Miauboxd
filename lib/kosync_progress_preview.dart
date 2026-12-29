import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'kosync_connection.dart';

enum KoSyncPreviewStatus { found, empty, account, incompatible, unavailable }

typedef KoSyncPreview = ({
  KoSyncPreviewStatus status,
  double? fraction,
  DateTime? updatedAt,
  String? pointer,
});

KoSyncPreview _status(KoSyncPreviewStatus status) =>
    (status: status, fraction: null, updatedAt: null, pointer: null);

/// The standard KOReader file-mode document identifier, not a security
/// boundary or evidence of byte-for-byte equality. Use the same EPUB copy.
String koSyncDocumentId(Uint8List bytes) {
  if (bytes.isEmpty) throw const FormatException('EPUB vazio.');
  final sample = BytesBuilder(copy: false);
  for (final offset in [0, for (var i = 0; i <= 10; i++) 1024 << (2 * i)]) {
    if (offset >= bytes.length) break;
    final end = (offset + 1024).clamp(0, bytes.length);
    sample.add(Uint8List.sublistView(bytes, offset, end));
  }
  return md5.convert(sample.takeBytes()).toString();
}

class KoSyncProgressPreview {
  const KoSyncProgressPreview(this.client);
  final http.Client client;

  Future<KoSyncPreview> fetch(
    KoSyncCredentials credentials,
    String document, {
    bool fresh = false,
  }) async {
    final server = normalizeKoSyncServer(credentials.server.toString());
    final hex = RegExp(r'^[a-f0-9]{32}$');
    if (server == null ||
        !hex.hasMatch(document) ||
        !hex.hasMatch(credentials.key) ||
        credentials.user.isEmpty ||
        credentials.user.length > 128 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(credentials.user)) {
      return _status(KoSyncPreviewStatus.incompatible);
    }
    Future<KoSyncPreview> decode(Stream<List<int>> stream) async {
      final bytes = <int>[];
      await for (final chunk in stream) {
        if (bytes.length + chunk.length > 8192) {
          return _status(KoSyncPreviewStatus.incompatible);
        }
        bytes.addAll(chunk);
      }
      final payload = jsonDecode(utf8.decode(bytes));
      if (payload is! Map<String, dynamic>) {
        return _status(KoSyncPreviewStatus.incompatible);
      }
      if (payload.isEmpty) return _status(KoSyncPreviewStatus.empty);
      final fraction = payload['percentage'];
      final stamp = payload['timestamp'];
      if (payload['document'] != document ||
          fraction is! num ||
          !fraction.isFinite ||
          fraction < 0 ||
          fraction > 1 ||
          stamp is! int ||
          stamp <= 0 ||
          stamp > 253402300799) {
        return _status(KoSyncPreviewStatus.incompatible);
      }
      final pointer = payload['progress'];
      return (
        pointer: pointer is String && pointer.length <= 2048 ? pointer : null,
        status: KoSyncPreviewStatus.found,
        fraction: fraction.toDouble(),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(
          stamp * 1000,
          isUtc: true,
        ),
      );
    }

    try {
      final request =
          http.Request('GET', server.resolve('syncs/progress/$document'))
            ..followRedirects = false
            ..headers.addAll(credentials.headers);
      if (fresh) request.headers['Cache-Control'] = 'no-cache, no-store';
      const timeout = Duration(seconds: 10);
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        final status = response.statusCode;
        return _status(switch (status) {
          401 || 403 => KoSyncPreviewStatus.account,
          >= 300 && < 400 || 404 || 405 => KoSyncPreviewStatus.incompatible,
          _ => KoSyncPreviewStatus.unavailable,
        });
      }
      return await decode(response.stream).timeout(timeout);
    } on FormatException {
      return _status(KoSyncPreviewStatus.incompatible);
    } on Exception {
      return _status(KoSyncPreviewStatus.unavailable);
    }
  }
}

enum KoSyncPushStatus { sent, account, incompatible, stale, unconfirmed }

/// A single explicit upload. The caller must first confirm the current local
/// bookmark and any conflicting remote progress. KOSync has no CAS operation.
class KoSyncProgressPush {
  const KoSyncProgressPush(this.client);
  final http.Client client;

  Future<KoSyncPushStatus> send(
    KoSyncCredentials credentials,
    String document, {
    required String pointer,
    required double fraction,
    required String deviceId,
    bool allowApproximate = false,
    required bool Function() stillValid,
  }) async {
    final server = normalizeKoSyncServer(credentials.server.toString());
    final hex = RegExp(r'^[a-f0-9]{32}$');
    final path = RegExp(
      r'^/body(?:\[1\])?/DocFragment(?:\[[1-9]\d{0,3}\])?/body(?:\[1\])?'
      r'(?:/[a-zA-Z][a-zA-Z0-9_-]{0,63}(?:\[[1-9]\d{0,5}\])?){1,64}'
      r'/text\(\)(?:\[[1-9]\d{0,5}\])?\.\d{1,8}$',
    );
    if (server == null ||
        !hex.hasMatch(document) ||
        !hex.hasMatch(credentials.key) ||
        !hex.hasMatch(deviceId) ||
        credentials.user.isEmpty ||
        credentials.user.length > 128 ||
        RegExp(r'[\x00-\x1f\x7f:]').hasMatch(credentials.user) ||
        !fraction.isFinite ||
        fraction < 0 ||
        fraction > 1 ||
        pointer.length > 2048 ||
        (pointer.isEmpty ? !allowApproximate : !path.hasMatch(pointer))) {
      return KoSyncPushStatus.incompatible;
    }
    if (!stillValid()) return KoSyncPushStatus.stale;
    try {
      final request = http.Request('PUT', server.resolve('syncs/progress'))
        ..followRedirects = false
        ..headers.addAll(credentials.headers)
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({
          'document': document,
          'progress': pointer,
          'percentage': fraction,
          'device': 'Miauboxd',
          'device_id': deviceId,
        });
      if (!stillValid()) {
        return KoSyncPushStatus.stale;
      }
      const timeout = Duration(seconds: 10);
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        return switch (response.statusCode) {
          401 || 403 => KoSyncPushStatus.account,
          >= 300 && < 400 || 400 || 404 || 405 => KoSyncPushStatus.incompatible,
          _ => KoSyncPushStatus.unconfirmed,
        };
      }
      Future<bool> verify() async {
        final bytes = <int>[];
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > 8192) return false;
          bytes.addAll(chunk);
        }
        final payload = jsonDecode(utf8.decode(bytes));
        if (payload is! Map<String, dynamic>) return false;
        final stamp = payload['timestamp'];
        return payload['document'] == document &&
            stamp is int &&
            stamp > 0 &&
            stamp <= 253402300799;
      }

      final verified = await verify().timeout(timeout);
      return verified && stillValid()
          ? KoSyncPushStatus.sent
          : KoSyncPushStatus.unconfirmed;
    } on Exception {
      // A timeout or invalid response is not proof that the PUT failed. Do not
      // auto-retry; a fresh GET is needed before another user-confirmed write.
      return KoSyncPushStatus.unconfirmed;
    }
  }
}

typedef KoSyncSendDraft = ({
  bool exact,
  KoSyncPreview remote,
  Future<KoSyncPushStatus> Function(bool allowApproximate) submit,
});

/// Shared orchestration for EpubShelf and tests. The injected readers retain
/// ownership of local state; no network is performed until eligibility has
/// been checked. A draft represents one explicit confirmation only.
Future<KoSyncSendDraft?> prepareKoSyncProgressSend({
  required KoSyncCredentials credentials,
  required String document,
  required String? pointer,
  required double fraction,
  required bool Function() stillValid,
  required Future<bool> Function() attachmentValid,
  required Future<KoSyncCredentials?> Function() readCredentials,
  required Future<String> Function() readDeviceId,
  required http.Client Function() openClient,
}) async {
  Future<bool> eligible() async {
    if (!stillValid() || !await attachmentValid() || !stillValid()) {
      return false;
    }
    final fresh = await readCredentials();
    return fresh != null &&
        fresh.server == credentials.server &&
        fresh.user == credentials.user &&
        fresh.key == credentials.key &&
        stillValid();
  }

  if (!await eligible()) return null;
  final client = openClient();
  final KoSyncPreview remote;
  try {
    remote = await KoSyncProgressPreview(client).fetch(credentials, document);
  } finally {
    client.close();
  }
  if (!await eligible()) return null;
  if (remote.status != KoSyncPreviewStatus.found &&
      remote.status != KoSyncPreviewStatus.empty) {
    return null;
  }
  var submitted = false;
  return (
    exact: pointer != null,
    remote: remote,
    submit: (bool allowApproximate) async {
      if (submitted) return KoSyncPushStatus.stale;
      submitted = true;
      if (!await eligible()) return KoSyncPushStatus.stale;
      final deviceId = await readDeviceId();
      if (!await eligible()) return KoSyncPushStatus.stale;
      final client = openClient();
      try {
        // The server has no CAS: re-read the remote snapshot just before
        // the confirmed write. Never knowingly replace a changed marker.
        final fresh = await KoSyncProgressPreview(client)
            .fetch(credentials, document);
        if (fresh != remote || !await eligible()) {
          return KoSyncPushStatus.stale;
        }
        return await KoSyncProgressPush(client).send(
          credentials,
          document,
          pointer: pointer ?? '',
          fraction: fraction,
          deviceId: deviceId,
          allowApproximate: allowApproximate,
          stillValid: stillValid,
        );
      } finally {
        client.close();
      }
    },
  );
}

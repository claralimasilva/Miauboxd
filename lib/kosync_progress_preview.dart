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
    String document,
  ) async {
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

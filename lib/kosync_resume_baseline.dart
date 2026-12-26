import 'dart:convert';

import 'kosync_progress_preview.dart';

/// A local clean marker from an exact, confirmed server position. The token
/// is a random preference epoch, not an authentication credential.
class KoSyncResumeBaseline {
  const KoSyncResumeBaseline({
    required this.token,
    required this.document,
    required this.location,
    required this.pointer,
    required this.fraction,
    required this.updatedAt,
  });

  final String token;
  final String document;
  final String location;
  final String pointer;
  final double fraction;
  final DateTime updatedAt;

  static KoSyncResumeBaseline? capture({
    required String token,
    required String document,
    required String location,
    required KoSyncPreview preview,
  }) {
    final pointer = preview.pointer;
    final fraction = preview.fraction;
    final updatedAt = preview.updatedAt;
    final hex = RegExp(r'^[a-f0-9]{32}$');
    if (!hex.hasMatch(token) ||
        !hex.hasMatch(document) ||
        !RegExp(r'^epub-v1:[0-9]{1,8}$').hasMatch(location) ||
        preview.status != KoSyncPreviewStatus.found ||
        pointer == null ||
        pointer.isEmpty ||
        pointer.length > 2048 ||
        fraction == null ||
        !fraction.isFinite ||
        fraction < 0 ||
        fraction > 1 ||
        updatedAt == null ||
        updatedAt.millisecondsSinceEpoch <= 0) {
      return null;
    }
    return KoSyncResumeBaseline(
      token: token,
      document: document,
      location: location,
      pointer: pointer,
      fraction: fraction,
      updatedAt: updatedAt,
    );
  }

  String encode() => jsonEncode({
    'v': 1,
    'token': token,
    'document': document,
    'location': location,
    'pointer': pointer,
    'fraction': fraction,
    'stamp': updatedAt.millisecondsSinceEpoch,
  });

  static KoSyncResumeBaseline? decode(String? raw) {
    if (raw == null || raw.length > 4096) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic> ||
          value['v'] != 1 ||
          value['stamp'] is! int ||
          value['fraction'] is! num) {
        return null;
      }
      return capture(
        token: value['token'] as String,
        document: value['document'] as String,
        location: value['location'] as String,
        preview: (
          status: KoSyncPreviewStatus.found,
          pointer: value['pointer'] as String,
          fraction: (value['fraction'] as num).toDouble(),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            value['stamp'] as int,
            isUtc: true,
          ),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  bool agreesWith(KoSyncPreview preview) =>
      preview.status == KoSyncPreviewStatus.found &&
      pointer == preview.pointer &&
      fraction == preview.fraction &&
      updatedAt == preview.updatedAt;
}

/// Only the last server-accepted marker is ordered here. No local wall clock
/// comparison, percentage monotonicity, or offline device-use timestamp.
bool canResumeKoSyncAutomatically({
  required String? localLocation,
  required String token,
  required String document,
  required KoSyncResumeBaseline? baseline,
  required KoSyncPreview fresh,
}) {
  final observed = KoSyncResumeBaseline.capture(
    token: token,
    document: document,
    location: localLocation ?? 'epub-v1:0',
    preview: fresh,
  );
  if (observed == null) return false;
  if (localLocation == null && baseline == null) return true;
  if (baseline == null ||
      baseline.token != token ||
      baseline.document != document ||
      baseline.location != localLocation) {
    return false;
  }
  // Equal timestamp with a different marker is ambiguous (seconds resolution).
  return baseline.agreesWith(fresh) ||
      fresh.updatedAt!.isAfter(baseline.updatedAt);
}

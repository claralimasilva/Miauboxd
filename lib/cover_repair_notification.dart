import 'package:flutter/services.dart';

import 'app_updater.dart';
import 'platform_support.dart';

typedef CoverNotificationInvoker = Future<Object?> Function(
  String method, [
  Map<String, Object?>? arguments,
]);

/// Coordinates discreet Android progress notifications during batch book cover
/// recovery. Updates are rate-limited and deduplicated; no-op outside Android
/// or when notification permission is not granted.
class CoverRepairNotification {
  CoverRepairNotification({
    bool? enabled,
    CoverNotificationInvoker? invoke,
    DateTime Function()? now,
    this.minUpdateInterval = const Duration(seconds: 2),
  }) : _enabled = enabled ?? isAndroidNative,
       _invoke = invoke ?? _defaultInvoke,
       _now = now ?? DateTime.now;

  static Future<Object?> _defaultInvoke(
    String method, [
    Map<String, Object?>? arguments,
  ]) => androidServices.invokeMethod<Object?>(method, arguments);

  final bool _enabled;
  final CoverNotificationInvoker _invoke;
  final DateTime Function() _now;
  final Duration minUpdateInterval;

  DateTime? _lastUpdate;
  int? _lastDone;
  int? _lastTotal;
  String? _lastDetail;
  bool _active = false;

  static String formatSummary({
    required int updated,
    required int ambiguous,
    required int unrecognized,
    required int failed,
    int notConsulted = 0,
  }) {
    final parts = <String>[
      if (updated > 0)
        '$updated ${updated == 1 ? 'capa atualizada' : 'capas atualizadas'}',
      if (ambiguous > 0) '$ambiguous para revisar',
      if (unrecognized > 0) '$unrecognized sem reconhecimento',
      if (failed > 0) '$failed com consulta pendente',
      if (notConsulted > 0)
        '$notConsulted ${notConsulted == 1 ? 'ainda não consultado' : 'ainda não consultados'}',
    ];
    return parts.join(' · ');
  }

  Future<void> updateProgress({
    required int done,
    required int total,
    bool force = false,
    String? detail,
  }) async {
    if (!_enabled || total <= 0) return;
    final clampedDone = done.clamp(0, total);
    final normalizedDetail = detail?.trim();
    final hasDetail = normalizedDetail != null && normalizedDetail.isNotEmpty;
    if (!force &&
        clampedDone == _lastDone &&
        total == _lastTotal &&
        normalizedDetail == _lastDetail) {
      return;
    }
    final now = _now();
    if (!force &&
        _lastUpdate != null &&
        clampedDone < total &&
        now.difference(_lastUpdate!) < minUpdateInterval) {
      return;
    }
    _lastUpdate = now;
    _lastDone = clampedDone;
    _lastTotal = total;
    _lastDetail = normalizedDetail;
    _active = true;
    try {
      await _invoke('showCoverProgress', {
        'done': clampedDone,
        'total': total,
        if (hasDetail) 'detail': normalizedDetail,
      });
    } on MissingPluginException {
      // Native channel unavailable.
    } catch (_) {
      // Respect permission denial or OS notification throttling silently.
    }
  }

  Future<void> finish({
    required int updated,
    required int ambiguous,
    required int unrecognized,
    required int failed,
    required bool canceled,
    int notConsulted = 0,
    bool paused = false,
  }) async {
    if (!_enabled) return;
    final hadActive = _active;
    _reset();
    final summary = canceled
        ? ''
        : formatSummary(
            updated: updated,
            ambiguous: ambiguous,
            unrecognized: unrecognized,
            failed: failed,
            notConsulted: paused ? notConsulted : 0,
          );
    if (!hadActive && summary.isEmpty) return;
    try {
      await _invoke('finishCoverProgress', {
        'updated': updated,
        'ambiguous': ambiguous,
        'unrecognized': unrecognized,
        'failed': failed,
        'canceled': canceled,
        'summary': summary,
        if (paused) 'paused': true,
      });
    } on MissingPluginException {
      // Native channel unavailable.
    } catch (_) {
      // Ignore notification delivery errors.
    }
  }

  Future<void> cancel() async {
    if (!_enabled) return;
    final hadActive = _active;
    _reset();
    if (!hadActive) return;
    try {
      await _invoke('cancelCoverProgress');
    } on MissingPluginException {
      // Native channel unavailable.
    } catch (_) {
      // Ignore notification cancellation errors.
    }
  }

  static Future<bool> consumeOpenResults({
    bool? enabled,
    CoverNotificationInvoker? invoke,
  }) async {
    if (!(enabled ?? isAndroidNative)) return false;
    try {
      final result = await (invoke ?? _defaultInvoke)('consumeCoverResults');
      return result == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  void _reset() {
    _lastUpdate = null;
    _lastDone = null;
    _lastTotal = null;
    _lastDetail = null;
    _active = false;
  }
}

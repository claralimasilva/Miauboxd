import 'dart:async';

/// Preserve one revision-first intent when normal save triggers arrive before
/// the scheduled foreground check. Ordinary zero-delay route-close requests
/// may accelerate it; a later default debounce must not postpone it.
class CloudBackupSchedulePriority {
  bool _revisionFirst = false;

  bool get revisionFirst => _revisionFirst;

  void preferRevision() => _revisionFirst = true;

  bool shouldSchedule({
    required bool revisionCheckFirst,
    required bool timerActive,
    required Duration delay,
  }) {
    _revisionFirst = _revisionFirst || revisionCheckFirst;
    return !(_revisionFirst &&
        timerActive &&
        !revisionCheckFirst &&
        delay > Duration.zero);
  }

  bool consume() {
    final previous = _revisionFirst;
    _revisionFirst = false;
    return previous;
  }

  void clear() => _revisionFirst = false;
}

/// At most one foreground reconciliation per lifecycle/account generation.
/// If another generation returns during a request, retain only the latest.
/// The caller supplies the existing revision/CAS sync and eligibility guards.
class ForegroundCloudRefresh {
  Object? _lastKey;
  _ForegroundRequest? _pending;
  Completer<void>? _flight;

  bool get isRunning => _flight != null;

  Future<void> request({
    required Object key,
    required bool Function() current,
    required bool Function() canCheck,
    required Future<void> Function() check,
    required void Function() defer,
    required void Function() startIntegrations,
  }) {
    if (_lastKey == key) return _flight?.future ?? Future<void>.value();
    _lastKey = key;
    _pending = (
      current: current,
      canCheck: canCheck,
      check: check,
      defer: defer,
      startIntegrations: startIntegrations,
    );
    final existing = _flight;
    if (existing != null) return existing.future;
    final flight = Completer<void>();
    _flight = flight;
    unawaited(_drain(flight));
    return flight.future;
  }

  Future<void> _drain(Completer<void> flight) async {
    try {
      while (_pending != null) {
        final request = _pending!;
        _pending = null;
        if (!request.current()) continue;
        try {
          if (request.canCheck()) {
            await request.check();
          } else {
            request.defer();
          }
        } catch (_) {
          // The existing sync manages account-scoped errors/backoff. Do not
          // start another cloud attempt here or block unrelated integrations.
        }
        if (request.current()) request.startIntegrations();
      }
    } finally {
      _flight = null;
      flight.complete();
    }
  }
}

typedef _ForegroundRequest = ({
  bool Function() current,
  bool Function() canCheck,
  Future<void> Function() check,
  void Function() defer,
  void Function() startIntegrations,
});

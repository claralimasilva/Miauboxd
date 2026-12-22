import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';
import 'friends_work.dart';
import 'library.dart';

typedef FriendsWorkAutoSend = Future<bool> Function(
  String owner,
  String group,
  String generation,
  FriendsWorkProgress progress,
  bool Function() stillAllowed,
);

/// Explicit per-device, per-account, per-group consent. No payload is persisted.
class FriendsWorkAutoSync {
  FriendsWorkAutoSync(
    this.prefs, {
    FriendsWorkAutoSend? send,
    this.canRetryNow,
    this.retryStillCurrent,
    this.retryDelays = const [
      Duration(seconds: 30),
      Duration(seconds: 90),
      Duration(minutes: 5),
    ],
  }) : _send = send ?? _defaultSend {
    MiauCloud.localAccountRevision.addListener(_clear);
  }

  final SharedPreferences prefs;
  final FriendsWorkAutoSend _send;
  final List<Duration> retryDelays;
  final bool Function()? canRetryNow;
  final bool Function(String workKey, FriendsWorkProgress progress)?
  retryStillCurrent;
  final _pending =
      <(String, String), (String, String, int, FriendsWorkProgress)>{};
  final _retry =
      <(String, String), (String, String, int, FriendsWorkProgress)>{};
  final _lastSent = <(String, String), String>{};
  final _version = <(String, String), int>{};
  final _retryAttempts = <(String, String), int>{};
  Timer? _timer, _retryTimer;
  bool _foreground = true;
  bool _sending = false;
  bool _disposed = false;

  String _pref(String owner) => 'miauboxd_friends_work_auto_v1:$owner';

  bool canEnable(String owner) => prefs.getString(cloudLocalOwnerKey) == owner;

  bool enabled(String owner, String group, String key, String generation) =>
      prefs.getStringList(_pref(owner))?.contains('$group|$key|$generation') ??
      false;

  Future<bool> setEnabled(
    String owner,
    String group,
    String key,
    String generation,
    bool value,
  ) async {
    if (value && (!canEnable(owner) || generation.isEmpty)) return false;
    final items =
        (prefs.getStringList(_pref(owner)) ?? const <String>[]).toSet()
          ..removeWhere((entry) => entry.startsWith('$group|'));
    if (value) items.add('$group|$key|$generation');
    invalidate(owner, group);
    return prefs.setStringList(_pref(owner), items.toList());
  }

  void invalidate(String owner, String group) {
    final target = (owner, group);
    _pending.remove(target);
    _retry.remove(target);
    _retryAttempts.remove(target);
    _version[target] = (_version[target] ?? 0) + 1;
    _lastSent.remove(target);
  }

  void enqueue({
    required String? owner,
    required int revision,
    required MediaEntry before,
    required MediaEntry after,
    required Iterable<MediaEntry> library,
  }) {
    if (_disposed ||
        owner == null ||
        revision != MiauCloud.localAccountRevision.value ||
        prefs.getString(cloudLocalOwnerKey) != owner) {
      return;
    }
    final consents = prefs.getStringList(_pref(owner));
    if (consents == null || consents.isEmpty) return;
    final oldRef = FriendsWorkReference.fromEntry(before);
    if (oldRef == null) return;
    final ref = FriendsWorkReference.fromEntry(after);
    final groups = [
      for (final entry in consents)
        if (entry.split('|') case [final group, final key, final generation]
            when key == oldRef.key && generation.isNotEmpty)
          (group, generation),
    ];
    if (groups.isEmpty) return;
    final progress = FriendsWorkProgress.forAutoSync(after);
    if (ref == null ||
        oldRef.key != ref.key ||
        progress == null ||
        library
                .where(
                  (entry) =>
                      FriendsWorkReference.fromEntry(entry)?.key == ref.key ||
                      sameCatalogWork(entry, after),
                )
                .take(2)
                .length !=
            1) {
      for (final (group, _) in groups) {
        invalidate(owner, group);
      }
      return;
    }
    final payload = jsonEncode(progress.toJson());
    if (payload ==
        jsonEncode(FriendsWorkProgress.forAutoSync(before)?.toJson())) {
      return;
    }
    for (final (group, generation) in groups) {
      final target = (owner, group);
      _version[target] = (_version[target] ?? 0) + 1;
      _retry.remove(target);
      _retryAttempts.remove(target);
      _pending[target] = (ref.key, generation, revision, progress);
    }
    if (_pending.isNotEmpty && !_sending) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_foreground || _disposed) return;
    _timer = Timer(const Duration(milliseconds: 450), () => unawaited(flush()));
  }

  void pause() {
    _foreground = false;
    _timer?.cancel();
    _retryTimer?.cancel();
  }

  void retryAfterResume() {
    if (_disposed) return;
    _foreground = true;
    if (_retry.isNotEmpty) _scheduleRetry();
    if (_pending.isNotEmpty && !_sending) _schedule();
  }

  void _scheduleRetry() {
    if (!_foreground ||
        _disposed ||
        _retry.isEmpty ||
        _retryTimer?.isActive == true) {
      return;
    }
    final attempts = _retry.keys
        .map((target) => _retryAttempts[target] ?? 0)
        .reduce((a, b) => a > b ? a : b);
    if (attempts >= retryDelays.length) return;
    _retryTimer = Timer(retryDelays[attempts], () {
      if (!_foreground || _disposed) return;
      // Let a local write finish before checking the latest snapshot.
      if (canRetryNow?.call() == false) {
        _scheduleRetry();
        return;
      }
      for (final entry in _retry.entries) {
        final previous = _retryAttempts[entry.key] ?? 0;
        if (previous >= retryDelays.length) continue;
        _retryAttempts[entry.key] = previous + 1;
        _pending.putIfAbsent(entry.key, () => entry.value);
      }
      _retry.clear();
      if (!_sending) unawaited(flush());
    });
  }

  Future<void> flush() async {
    if (_disposed || _sending || !_foreground) return;
    _timer?.cancel();
    _sending = true;
    try {
      while (_pending.isNotEmpty && !_disposed && _foreground) {
        final target = _pending.keys.first;
        final (owner, group) = target;
        final queued = _pending.remove(target)!;
        final (workKey, generation, revision, progress) = queued;
        final version = _version[target];
        bool allowed() =>
            !_disposed &&
            _version[target] == version &&
            revision == MiauCloud.localAccountRevision.value &&
            prefs.getString(cloudLocalOwnerKey) == owner &&
            enabled(owner, group, workKey, generation) &&
            ((_retryAttempts[target] ?? 0) == 0 ||
                (retryStillCurrent?.call(workKey, progress) ?? true));
        final payload = jsonEncode(progress.toJson());
        if (!allowed() || _lastSent[target] == payload) continue;
        try {
          final sent = await _send(owner, group, generation, progress, allowed);
          if (!sent && allowed()) {
            await setEnabled(owner, group, workKey, generation, false);
          }
          if (sent &&
              !_disposed &&
              revision == MiauCloud.localAccountRevision.value &&
              enabled(owner, group, workKey, generation)) {
            _lastSent[target] = payload;
            _retryAttempts.remove(target);
          }
        } catch (error) {
          if (allowed() &&
              (_retryAttempts[target] ?? 0) < retryDelays.length &&
              (error is TimeoutException || error is http.ClientException)) {
            _retry[target] = queued;
          }
          // Retry only transient failures in this session, never persist or
          // poll with a progress payload. New updates supersede failed ones.
        }
      }
    } finally {
      _sending = false;
      _scheduleRetry();
    }
  }

  static Future<bool> _defaultSend(
    String owner,
    String group,
    String generation,
    FriendsWorkProgress progress,
    bool Function() stillAllowed,
  ) async {
    final client = http.Client();
    try {
      return await FriendsWorkService(MiauCloud(client))
          .autoProgress(owner, group, generation, progress, stillAllowed);
    } finally {
      client.close();
    }
  }

  void _clear() {
    _timer?.cancel();
    _retryTimer?.cancel();
    _retryAttempts.clear();
    _pending.clear();
    _retry.clear();
    _lastSent.clear();
    _version.clear();
  }

  void dispose() {
    _disposed = true;
    MiauCloud.localAccountRevision.removeListener(_clear);
    _clear();
  }
}

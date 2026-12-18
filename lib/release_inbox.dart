import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart' show cloudLocalOwnerKey;
import 'library.dart';
import 'releases.dart';

class ReleaseNotice {
  const ReleaseNotice(this.release, {this.seen = false});
  final EpisodeRelease release;
  final bool seen;
  String get id => '${release.key}:${release.at.millisecondsSinceEpoch}';

  Map<String, Object> toJson() => {'release': release.toJson(), 'seen': seen};

  factory ReleaseNotice.fromJson(Map<String, dynamic> json) => ReleaseNotice(
    EpisodeRelease.fromJson(Map<String, dynamic>.from(json['release'] as Map)),
    seen: json['seen'] == true,
  );
}

/// Device-local inbox. Only dates previously observed in the future may
/// become notices, even if the app was closed when their time arrived.
class ReleaseInbox extends ChangeNotifier {
  ReleaseInbox(this.prefs) {
    _restore();
  }

  static const storageKey = 'release_inbox_v1';
  static const retention = Duration(days: 30);
  final SharedPreferences prefs;
  String? _loadedScope;
  final _pending = <String, EpisodeRelease>{};
  final _upcoming = <EpisodeRelease>[];
  final _notices = <String, ReleaseNotice>{};
  bool _disposed = false;
  Future<void> _writes = Future.value();

  String get scope => prefs.getString(cloudLocalOwnerKey) ?? 'local';
  List<ReleaseNotice> get notices {
    if (_loadedScope != scope) return const [];
    return _notices.values.toList()
      ..sort((a, b) => b.release.at.compareTo(a.release.at));
  }

  bool get unread => notices.any((notice) => !notice.seen);

  /// Calendar preview, independent of alarm preferences and unread state.
  List<EpisodeRelease> upcoming({DateTime? now}) {
    if (_loadedScope != scope) return const [];
    final at = now ?? DateTime.now();
    return _upcoming.where((release) => release.at.isAfter(at)).toList();
  }

  void _restore() {
    _loadedScope = scope;
    _upcoming.clear();
    _pending.clear();
    _notices.clear();
    try {
      final row = jsonDecode(prefs.getString(storageKey) ?? '{}') as Map;
      if (row['owner'] != _loadedScope) return;
      for (final raw in (row['pending'] as List).take(500)) {
        final release = EpisodeRelease.fromJson(
          Map<String, dynamic>.from(raw as Map),
        );
        _pending[release.key] = release;
      }
      for (final raw in (row['notices'] as List).take(100)) {
        final notice = ReleaseNotice.fromJson(
          Map<String, dynamic>.from(raw as Map),
        );
        _notices[notice.release.key] = notice;
      }
    } catch (_) {
      _pending.clear();
      _notices.clear();
    }
  }

  String _encode() => jsonEncode({
    'owner': _loadedScope,
    'pending': _pending.values.map((r) => r.toJson()).toList(),
    'notices': _notices.values.map((n) => n.toJson()).toList(),
  });

  Future<void> _save() {
    final data = _encode();
    final owner = _loadedScope;
    final work = _writes.then((_) async {
      if (_disposed || owner != scope) return;
      if (prefs.getString(storageKey) != data) {
        await prefs.setString(storageKey, data);
      }
    });
    _writes = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  Future<void> reconcile(
    Iterable<EpisodeRelease> releases,
    Iterable<MediaEntry> entries, {
    required DateTime now,
    required bool enabled,
    required Set<String> muted,
    int reminderHour = 18,
  }) async {
    if (_disposed) return;
    final changedOwner = _loadedScope != scope;
    if (changedOwner) _restore();
    final before = _encode();
    final beforeUpcoming = jsonEncode(
      _upcoming.map((r) => r.toJson()).toList(),
    );
    final trackedForCalendar = {
      for (final entry in entries)
        if (releaseTracked(entry, now)) entry.id,
    };
    final calendarRows = {
      for (final release in releases)
        if (!release.advance &&
            release.at.isAfter(now) &&
            trackedForCalendar.contains(release.entryId))
          release.key: release,
    }.values.toList()..sort((a, b) => a.at.compareTo(b.at));
    _upcoming
      ..clear()
      ..addAll(calendarRows);
    final tracked = {
      for (final entry in entries)
        if (enabled && releaseTracked(entry, now) && !muted.contains(entry.id))
          entry.id,
    };
    final current = <String, EpisodeRelease>{
      for (final release in releaseNoticeEvents(
        releases,
        reminderHour: reminderHour,
      ))
        if (tracked.contains(release.entryId)) release.key: release,
    };
    bool retained(EpisodeRelease release) =>
        tracked.contains(release.entryId) &&
        !release.at.isAfter(now) &&
        now.difference(release.at) <= retention &&
        (!release.advance ||
            current.containsKey(release.key) ||
            !release.releaseAt!.isAfter(now)) &&
        (current[release.key] == null ||
            current[release.key]!.at.isAtSameMomentAs(release.at));
    _notices.removeWhere((_, notice) => !retained(notice.release));
    for (final release in _pending.values) {
      if (retained(release)) {
        _notices.putIfAbsent(release.key, () => ReleaseNotice(release));
      }
    }
    final newest = _notices.values.toList()
      ..sort((a, b) => b.release.at.compareTo(a.release.at));
    _notices
      ..clear()
      ..addEntries(newest.take(100).map((n) => MapEntry(n.release.key, n)));
    final upcoming = current.values.where((r) => r.at.isAfter(now)).toList()
      ..sort((a, b) => a.at.compareTo(b.at));
    _pending
      ..clear()
      ..addEntries(upcoming.take(500).map((r) => MapEntry(r.key, r)));
    if (changedOwner ||
        before != _encode() ||
        beforeUpcoming !=
            jsonEncode(_upcoming.map((r) => r.toJson()).toList())) {
      notifyListeners();
    }
    // Retry a failed local write even if the model did not change.
    await _save();
  }

  Future<void> mark(String id, {required String expectedScope}) async {
    if (_disposed || expectedScope != scope || _loadedScope != scope) return;
    for (final entry in _notices.entries.toList()) {
      if (entry.value.id == id && !entry.value.seen) {
        _notices[entry.key] = ReleaseNotice(entry.value.release, seen: true);
        notifyListeners();
        break;
      }
    }
    await _save();
  }

  Future<void> markAll({required String expectedScope}) async {
    if (_disposed || expectedScope != scope || _loadedScope != scope) return;
    if (unread) {
      _notices.updateAll((_, n) => ReleaseNotice(n.release, seen: true));
      notifyListeners();
    }
    await _save();
  }

  Future<void> clear() async {
    _upcoming.clear();
    _pending.clear();
    _notices.clear();
    _loadedScope = scope;
    if (!_disposed) notifyListeners();
    await _writes;
    await prefs.remove(storageKey);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';

const spoilerProtectionKey = 'miau_spoiler_protection_v1';
const hapticFeedbackKey = 'miau_haptic_feedback_v1';

bool hideEpisodeSpoilers(SharedPreferences? prefs, bool watched) =>
    !watched && (prefs?.getBool(spoilerProtectionKey) ?? false);

Future<void> miauHaptic(SharedPreferences? prefs) async {
  if (prefs == null || !(prefs.getBool(hapticFeedbackKey) ?? true)) return;
  try {
    await HapticFeedback.selectionClick();
  } catch (_) {
    // Feedback is optional, including on unsupported platforms.
  }
}

/// Tracks one committed change, without ever overwriting a newer snapshot.
class EpisodeUndoSession {
  EpisodeUndoSession(this.read, this.restore);
  final MediaEntry? Function() read;
  final Future<bool> Function(MediaEntry) restore;
  MediaEntry? _previous;
  String? _expected;

  bool get available => _previous != null;

  Future<bool> record(Future<bool> Function() action) async {
    final current = read();
    final before = current == null
        ? null
        : MediaEntry.fromJson(current.toJson());
    final success = await action();
    final after = read();
    if (success &&
        before != null &&
        after != null &&
        encodeLibrary([before]) != encodeLibrary([after])) {
      _previous = before;
      _expected = encodeLibrary([after]);
    }
    return success;
  }

  Future<MediaEntry?> undo() async {
    final previous = _previous;
    final current = read();
    if (previous == null ||
        current == null ||
        encodeLibrary([current]) != _expected) {
      _previous = null;
      return null;
    }
    if (!await restore(previous)) return null;
    _previous = null;
    _expected = null;
    return previous;
  }
}

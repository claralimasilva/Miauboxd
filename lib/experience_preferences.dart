import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

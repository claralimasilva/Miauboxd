import 'package:flutter/widgets.dart';

/// One Android notification prompt at a time, and only for real openings.
class NotificationOpeningGate {
  bool _paused = false;
  bool _prompting = false;
  bool _openingSettings = false;

  bool beginPrompt() {
    if (_prompting) return false;
    _prompting = true;
    return true;
  }

  void endPrompt() => _prompting = false;

  void openingSettings() => _openingSettings = true;

  void settingsFailed() => _openingSettings = false;

  bool onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !_prompting) {
      _paused = true;
    }
    if (state != AppLifecycleState.resumed) return false;
    final newOpening = _paused && !_prompting && !_openingSettings;
    _paused = false;
    _openingSettings = false;
    return newOpening;
  }
}

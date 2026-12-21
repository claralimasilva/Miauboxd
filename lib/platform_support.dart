import 'package:flutter/foundation.dart';

import 'platform_native.dart'
    if (dart.library.js_interop) 'platform_browser.dart'
    as platform;

/// Preserve native platform detection (including VM tests) and never run
/// Android-only services in an Android browser.
bool get isAndroidNative => !kIsWeb && platform.isAndroidNative;

/// True for browser builds, regardless of the device's OS.
bool get isWebRuntime => kIsWeb;

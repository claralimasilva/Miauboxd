import 'package:flutter/foundation.dart';

/// Native Android features must never execute in the browser, including
/// browsers running on Android.
bool get isAndroidNative => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

import 'package:flutter/foundation.dart' show kIsWeb;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'adaptive_library_sidebar.dart';

bool useDesktopWorkDetails(double width, {bool web = kIsWeb}) =>
    useSideNavigation(width, web: web);

bool animateWorkDetailsCover({
  required double width,
  required bool hasCover,
  required bool reduceMotion,
  bool web = kIsWeb,
}) => hasCover && !reduceMotion && !useDesktopWorkDetails(width, web: web);

SystemUiOverlayStyle workDetailsSystemUiStyle(Color background) {
  final brightness = ThemeData.estimateBrightnessForColor(background);
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarBrightness: brightness,
    statusBarIconBrightness: brightness == Brightness.light
        ? Brightness.dark
        : Brightness.light,
  );
}

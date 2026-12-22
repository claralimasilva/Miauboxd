// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/work_details_presentation.dart';

void main() {
  test(
    'desktop uses the original centered dialog and mobile keeps hero route',
    () {
      expect(useDesktopWorkDetails(1440, web: true), isTrue);
      expect(useDesktopWorkDetails(390, web: true), isFalse);
      expect(
        animateWorkDetailsCover(
          width: 1440,
          hasCover: true,
          reduceMotion: false,
          web: true,
        ),
        isFalse,
      );
      expect(
        animateWorkDetailsCover(
          width: 390,
          hasCover: true,
          reduceMotion: false,
          web: true,
        ),
        isTrue,
      );
      expect(
        animateWorkDetailsCover(
          width: 390,
          hasCover: true,
          reduceMotion: false,
          web: false,
        ),
        isTrue,
      );
      expect(
        animateWorkDetailsCover(
          width: 390,
          hasCover: true,
          reduceMotion: true,
          web: false,
        ),
        isFalse,
      );
      expect(
        animateWorkDetailsCover(
          width: 390,
          hasCover: false,
          reduceMotion: false,
          web: false,
        ),
        isFalse,
      );
    },
  );

  test('status bar icons contrast with the actual detail background', () {
    final light = workDetailsSystemUiStyle(const Color(0xFFFFF3F7));
    expect(light.statusBarColor, Colors.transparent);
    expect(light.statusBarIconBrightness, Brightness.dark);
    expect(light.statusBarBrightness, Brightness.light);
    final dark = workDetailsSystemUiStyle(const Color(0xFF191419));
    expect(dark.statusBarIconBrightness, Brightness.light);
    expect(dark.statusBarBrightness, Brightness.dark);
    expect(light.systemNavigationBarColor, isNull);
    expect(dark.systemNavigationBarColor, isNull);
  });
}

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // Largest use in the app at 4x density, or in a 1080 px exported card.
  const widths = {
    'star': 128,
    'star_half': 128,
    'emotion_angry': 256,
    'emotion_happy': 256,
    'emotion_love': 256,
    'emotion_sad': 256,
    'emotion_scared': 256,
    'emotion_shocked': 256,
    'icon': 512,
    'notification': 512,
    'logo': 1086,
  };
  for (final MapEntry(key: name, value: width) in widths.entries) {
    test('$name.png is transparent and no larger than its uses', () {
      final bytes = File('assets/$name.png').readAsBytesSync();
      final header = ByteData.sublistView(bytes);
      expect(header.getUint32(16), width);
      expect(header.getUint32(20), name == 'logo' ? 362 : width);
      expect(bytes[25], 6, reason: 'RGBA');
    });
  }
}

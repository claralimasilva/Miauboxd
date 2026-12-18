import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/social_profile_photo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rejects missing, malformed, oversized and wrong-dimension photos', () {
    expect(decodeProfilePhoto(null), isNull);
    expect(decodeProfilePhoto('not an image'), isNull);
    expect(decodeProfilePhoto(List.filled(52004, 'A').join()), isNull);
    expect(decodeProfilePhoto(base64Encode(Uint8List(32))), isNull);
  });

  test(
    'selected pixels are cropped and re-encoded to a bounded square',
    () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xfff1c4d7), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final source = await picture.toImage(192, 96);
      try {
        final png = await source.toByteData(format: ui.ImageByteFormat.png);
        final output = await makeProfilePhoto(
          png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
        expect(output.length, lessThanOrEqualTo(profilePhotoMaxEncoded));
        final decoded = decodeProfilePhoto(output);
        expect(decoded, isNotNull);
        final codec = await ui.instantiateImageCodec(decoded!);
        try {
          final frame = await codec.getNextFrame();
          try {
            expect(frame.image.width, profilePhotoSize);
            expect(frame.image.height, profilePhotoSize);
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        source.dispose();
        picture.dispose();
      }
    },
  );

  test('rejects an input larger than the chosen file limit', () async {
    await expectLater(
      makeProfilePhoto(Uint8List(profilePhotoMaxInput + 1)),
      throwsFormatException,
    );
  });
}

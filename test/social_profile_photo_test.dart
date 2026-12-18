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

  test('off-center crop and zoom use the selected pixels in the PNG', () async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffff0000), ui.BlendMode.src);
    canvas.drawRect(
      const ui.Rect.fromLTWH(96, 0, 96, 96),
      ui.Paint()..color = const ui.Color(0xff0000ff),
    );
    final picture = recorder.endRecording();
    final source = await picture.toImage(192, 96);
    try {
      const crop = ProfilePhotoCrop(x: 1, y: 1, zoom: 2);
      expect(crop.sourceRect(source), const ui.Rect.fromLTWH(144, 48, 48, 48));
      final encoded = await encodeCroppedProfilePhoto(source, crop);
      final codec = await ui.instantiateImageCodec(
        decodeProfilePhoto(encoded)!,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final pixels = await frame.image.toByteData();
          expect(pixels!.buffer.asUint8List(pixels.offsetInBytes, 4), [
            0,
            0,
            255,
            255,
          ]);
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
  });

  test('rejects an input larger than the chosen file limit', () async {
    await expectLater(
      makeProfilePhoto(Uint8List(profilePhotoMaxInput + 1)),
      throwsFormatException,
    );
  });
}

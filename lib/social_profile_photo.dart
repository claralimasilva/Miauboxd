import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

const profilePhotoSize = 96;
const profilePhotoMaxEncoded = 52000;
const profilePhotoMaxInput = 8 * 1024 * 1024;
const _pngHeader = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
  0, 0, 0, 96, 0, 0, 0, 96,
];

/// Reject unbounded or unexpected payloads before handing them to an image decoder.
Uint8List? decodeProfilePhoto(String? value) {
  if (value == null ||
      value.length < 32 ||
      value.length > profilePhotoMaxEncoded ||
      value.length % 4 != 0 ||
      !RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(value)) {
    return null;
  }
  try {
    final bytes = base64Decode(value);
    if (bytes.length < _pngHeader.length) return null;
    for (var i = 0; i < _pngHeader.length; i++) {
      if (bytes[i] != _pngHeader[i]) return null;
    }
    return bytes;
  } on FormatException {
    return null;
  }
}

/// Center-crop a selected image, re-encode only its pixels and discard metadata.
/// The original file is never uploaded.
Future<String> makeProfilePhoto(Uint8List input) async {
  if (input.isEmpty || input.length > profilePhotoMaxInput) {
    throw const FormatException('Escolha uma imagem de até 8 MB.');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(input);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? source;
  ui.Picture? picture;
  ui.Image? thumbnail;
  try {
    final image = descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (image.width <= 0 ||
        image.height <= 0 ||
        image.width * image.height > 40000000) {
      throw const FormatException('Dimensões da imagem muito grandes.');
    }
    final scale = image.width > image.height
        ? 512 / image.width
        : 512 / image.height;
    codec = await image.instantiateCodec(
      targetWidth: (image.width * scale).round().clamp(1, image.width).toInt(),
      targetHeight: (image.height * scale).round().clamp(1, image.height).toInt(),
    );
    source = (await codec.getNextFrame()).image;
    final side = (source.width < source.height
            ? source.width
            : source.height)
        .toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    canvas.drawImageRect(
      source,
      ui.Rect.fromLTWH(
        (source.width - side) / 2,
        (source.height - side) / 2,
        side,
        side,
      ),
      const ui.Rect.fromLTWH(0, 0, 96, 96),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    picture = recorder.endRecording();
    thumbnail = await picture.toImage(profilePhotoSize, profilePhotoSize);
    final data = await thumbnail.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException('Imagem inválida.');
    final encoded = base64Encode(data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    ));
    if (decodeProfilePhoto(encoded) == null) {
      throw const FormatException('Não foi possível preparar a foto.');
    }
    return encoded;
  } finally {
    thumbnail?.dispose();
    picture?.dispose();
    source?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

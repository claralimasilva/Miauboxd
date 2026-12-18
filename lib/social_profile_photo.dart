import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

const profilePhotoSize = 96;
const profilePhotoMaxEncoded = 52000;
const profilePhotoMaxInput = 8 * 1024 * 1024;
const _pngHeader = <int>[
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  0,
  0,
  0,
  13,
  0x49,
  0x48,
  0x44,
  0x52,
  0,
  0,
  0,
  96,
  0,
  0,
  0,
  96,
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

/// Normalized crop center within the available movement at the chosen zoom.
class ProfilePhotoCrop {
  const ProfilePhotoCrop({this.x = .5, this.y = .5, this.zoom = 1});

  final double x;
  final double y;
  final double zoom;

  ui.Rect sourceRect(ui.Image image) {
    final width = image.width.toDouble();
    final height = image.height.toDouble();
    final side = (width < height ? width : height) / zoom.clamp(1, 4);
    return ui.Rect.fromLTWH(
      (width - side) * x.clamp(0, 1),
      (height - side) * y.clamp(0, 1),
      side,
      side,
    );
  }
}

/// Prepare a bounded preview. The caller owns the returned image.
Future<ui.Image> prepareProfilePhoto(Uint8List input) async {
  if (input.isEmpty || input.length > profilePhotoMaxInput) {
    throw const FormatException('Escolha uma imagem de até 8 MB.');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(input);
  ui.Codec? codec;
  try {
    codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        if (width <= 0 || height <= 0 || width * height > 40000000) {
          throw const FormatException('Dimensões da imagem muito grandes.');
        }
        final scale = width > height ? 512 / width : 512 / height;
        return ui.TargetImageSize(
          width: (width * scale).round().clamp(1, width).toInt(),
          height: (height * scale).round().clamp(1, height).toInt(),
        );
      },
    );
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
  }
}

/// Re-encode only selected pixels; the original file is never uploaded.
Future<String> makeProfilePhoto(Uint8List input) async {
  final image = await prepareProfilePhoto(input);
  try {
    return await encodeCroppedProfilePhoto(image, const ProfilePhotoCrop());
  } finally {
    image.dispose();
  }
}

Future<String> encodeCroppedProfilePhoto(
  ui.Image source,
  ProfilePhotoCrop crop,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  canvas.drawImageRect(
    source,
    crop.sourceRect(source),
    const ui.Rect.fromLTWH(0, 0, 96, 96),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  ui.Image? thumbnail;
  try {
    thumbnail = await picture.toImage(profilePhotoSize, profilePhotoSize);
    final data = await thumbnail.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException('Imagem inválida.');
    final encoded = base64Encode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    if (decodeProfilePhoto(encoded) == null) {
      throw const FormatException('Não foi possível preparar a foto.');
    }
    return encoded;
  } finally {
    thumbnail?.dispose();
    picture.dispose();
  }
}

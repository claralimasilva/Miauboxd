part of 'local_comic_import.dart';

Never _invalidImage() => throw const FormatException(
  'Página inválida, animada ou acima dos limites de imagem.',
);

LocalComicImageFormat _imageFormat(String name) {
  final base = name.split('/').last.toLowerCase();
  final dot = base.lastIndexOf('.');
  final suffix = dot <= 0 ? '' : base.substring(dot + 1);
  return switch (suffix) {
    'jpeg' || 'jpg' => LocalComicImageFormat.jpeg,
    'png' => LocalComicImageFormat.png,
    'webp' => LocalComicImageFormat.webp,
    _ => throw const FormatException(
      'O ZIP contém um arquivo interno não permitido.',
    ),
  };
}

void _checkImageSize(int width, int height, int remainingPixels) {
  if (width <= 0 ||
      height <= 0 ||
      width > _maxSide ||
      height > _maxSide ||
      width * height > _maxPagePixels ||
      width * height > remainingPixels) {
    _invalidImage();
  }
}

// Inspect every page before allocating decoded pixels for any of them.
(int, int) _inspectImage(Uint8List bytes, LocalComicImageFormat format) =>
    switch (format) {
      LocalComicImageFormat.jpeg => _checkJpeg(bytes, _maxPagePixels),
      LocalComicImageFormat.png => _pngHeaderSize(bytes, _maxPagePixels),
      LocalComicImageFormat.webp => _checkWebP(bytes, _maxPagePixels),
    };

Future<(int, int)> _verifyImage(
  Uint8List bytes,
  LocalComicImageFormat format,
  (int, int) headerSize,
) async {
  if (format == LocalComicImageFormat.png) {
    _checkPng(bytes, _maxPagePixels);
  }
  // JPEG/WebP bitstream validity additionally depends on the platform codec;
  // the container checks are not a separate full entropy decoder.

  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    _checkImageSize(width, height, _maxPagePixels);
    // EXIF orientation can swap dimensions, but cannot exceed the preflight
    // pixel budget or substitute a different-sized frame.
    if ((width, height) != headerSize && (height, width) != headerSize) {
      _invalidImage();
    }
    codec = await descriptor.instantiateCodec();
    if (codec.frameCount != 1) {
      _invalidImage();
    }
    image = (await codec.getNextFrame()).image;
    if (image.width != width || image.height != height) {
      _invalidImage();
    }
    return (width, height);
  } on Exception {
    _invalidImage();
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

(int, int) _checkJpeg(Uint8List bytes, int remainingPixels) {
  if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) {
    _invalidImage();
  }
  final data = ByteData.sublistView(bytes);
  var offset = 2;
  var inScan = false;
  var sawScan = false;
  (int, int)? frameSize;
  while (offset < bytes.length) {
    if (inScan) {
      while (offset < bytes.length && bytes[offset] != 0xff) {
        offset++;
      }
    }
    if (offset >= bytes.length || bytes[offset++] != 0xff) {
      _invalidImage();
    }
    while (offset < bytes.length && bytes[offset] == 0xff) {
      offset++;
    }
    if (offset == bytes.length) {
      _invalidImage();
    }
    final marker = bytes[offset++];
    if (inScan && (marker == 0 || (marker >= 0xd0 && marker <= 0xd7))) {
      continue;
    }
    if (marker == 0xd9 &&
        sawScan &&
        offset == bytes.length &&
        frameSize != null) {
      return frameSize;
    }
    if (marker < 0xc0 ||
        (marker >= 0xd0 && marker <= 0xd9) ||
        offset + 2 > bytes.length) {
      _invalidImage();
    }
    final length = data.getUint16(offset);
    if (length < 2 || offset + length > bytes.length) {
      _invalidImage();
    }
    const frameMarkers = {
      0xc0,
      0xc1,
      0xc2,
      0xc3,
      0xc5,
      0xc6,
      0xc7,
      0xc9,
      0xca,
      0xcb,
      0xcd,
      0xce,
      0xcf,
    };
    if (frameMarkers.contains(marker)) {
      if (frameSize != null || length < 8) {
        _invalidImage();
      }
      frameSize = (data.getUint16(offset + 5), data.getUint16(offset + 3));
      _checkImageSize(frameSize.$1, frameSize.$2, remainingPixels);
    }
    inScan = marker == 0xda;
    if (inScan && (frameSize == null || length < 6)) {
      _invalidImage();
    }
    sawScan |= inScan;
    offset += length;
  }
  _invalidImage();
}

(int, int) _pngHeaderSize(Uint8List bytes, int remainingPixels) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 33 ||
      data.getUint32(0) != 0x89504e47 ||
      data.getUint32(4) != 0x0d0a1a0a ||
      data.getUint32(8) != 13 ||
      data.getUint32(12) != 0x49484452) {
    _invalidImage();
  }
  final width = data.getUint32(16);
  final height = data.getUint32(20);
  _checkImageSize(width, height, remainingPixels);
  return (width, height);
}

const _maxImageChunks = 8192;

void _checkPng(Uint8List bytes, int remainingPixels) {
  final (width, height) = _pngHeaderSize(bytes, remainingPixels);
  final data = ByteData.sublistView(bytes);
  final depth = bytes[24];
  final channels = switch (bytes[25]) {
    0 when const {1, 2, 4, 8, 16}.contains(depth) => 1,
    2 when depth == 8 || depth == 16 => 3,
    3 when const {1, 2, 4, 8}.contains(depth) => 1,
    4 when depth == 8 || depth == 16 => 2,
    6 when depth == 8 || depth == 16 => 4,
    _ => _invalidImage(),
  };
  final interlace = bytes[28];
  if (bytes[26] != 0 || bytes[27] != 0 || interlace > 1) {
    _invalidImage();
  }

  final compressed = BytesBuilder(copy: false);
  var sawImageData = false;
  var closedImageData = false;
  var sawPalette = false;
  var chunks = 0;
  var offset = 8;
  while (offset + 12 <= bytes.length) {
    if (++chunks > _maxImageChunks) {
      _invalidImage();
    }
    final length = data.getUint32(offset);
    final kind = data.getUint32(offset + 4);
    final payload = offset + 8;
    final crcOffset = payload + length;
    if (crcOffset + 4 > bytes.length ||
        getCrc32(Uint8List.sublistView(bytes, offset + 4, crcOffset)) !=
            data.getUint32(crcOffset)) {
      _invalidImage();
    }

    // PNG chunk names are ASCII letters; the third letter is reserved.
    for (var i = offset + 4; i < payload; i++) {
      final letter = bytes[i];
      if (!((letter >= 65 && letter <= 90) ||
          (letter >= 97 && letter <= 122))) {
        _invalidImage();
      }
    }
    if ((bytes[offset + 6] & 32) != 0) {
      _invalidImage();
    }
    if (sawImageData && kind != 0x49444154) {
      closedImageData = true;
    }

    switch (kind) {
      case 0x49484452: // IHDR
        if (offset != 8) {
          _invalidImage();
        }
      case 0x6163544c || 0x6663544c || 0x66644154: // APNG
      case 0x69434350 || 0x7a545874 || 0x69545874: // Compressed metadata
        _invalidImage();
      case 0x504c5445: // PLTE
        if (sawPalette ||
            sawImageData ||
            bytes[25] == 0 ||
            bytes[25] == 4 ||
            length == 0 ||
            length % 3 != 0 ||
            length > 768 ||
            (bytes[25] == 3 && length ~/ 3 > (1 << depth))) {
          _invalidImage();
        }
        sawPalette = true;
      case 0x49444154: // IDAT
        if (closedImageData || (bytes[25] == 3 && !sawPalette)) {
          _invalidImage();
        }
        sawImageData = true;
        compressed.add(Uint8List.sublistView(bytes, payload, crcOffset));
      case 0x49454e44: // IEND
        if (!sawImageData || length != 0 || crcOffset + 4 != bytes.length) {
          _invalidImage();
        }
        _checkPngPixels(
          compressed.takeBytes(),
          width,
          height,
          channels * depth,
          interlace,
        );
        return;
      default:
        // Unknown critical chunks cannot be safely interpreted.
        if ((bytes[offset + 4] & 32) == 0) {
          _invalidImage();
        }
    }
    offset = crcOffset + 4;
  }
  _invalidImage();
}

void _checkPngPixels(
  Uint8List zlib,
  int width,
  int height,
  int bits,
  int interlace,
) {
  if (zlib.length < 7 ||
      (zlib[0] & 15) != 8 ||
      zlib[0] >> 4 > 7 ||
      ((zlib[0] << 8) | zlib[1]) % 31 != 0 ||
      (zlib[1] & 0x20) != 0) {
    _invalidImage();
  }
  final passes = interlace == 0
      ? const [(0, 0, 1, 1)]
      : const [
          (0, 0, 8, 8),
          (4, 0, 8, 8),
          (0, 4, 4, 8),
          (2, 0, 4, 4),
          (0, 2, 2, 4),
          (1, 0, 2, 2),
          (0, 1, 1, 2),
        ];
  final rows = <(int, int)>[];
  var expected = 0;
  for (final (x, y, dx, dy) in passes) {
    if (x < width && y < height) {
      final columns = (width - x + dx - 1) ~/ dx;
      final count = (height - y + dy - 1) ~/ dy;
      final stride = 1 + (columns * bits + 7) ~/ 8;
      rows.add((count, stride));
      expected += count * stride;
    }
  }
  if (expected > 48 * 1024 * 1024) {
    _invalidImage();
  }
  final checksum = zlib.length - 4;
  final raw = _inflatePage(Uint8List.sublistView(zlib, 2, checksum), expected);
  if (getAdler32(raw) != ByteData.sublistView(zlib).getUint32(checksum)) {
    _invalidImage();
  }
  var offset = 0;
  for (final (count, stride) in rows) {
    for (var row = 0; row < count; row++) {
      if (raw[offset] > 4) {
        _invalidImage();
      }
      offset += stride;
    }
  }
}

(int, int) _checkWebP(Uint8List bytes, int remainingPixels) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 20 ||
      data.getUint32(0) != 0x52494646 || // RIFF
      data.getUint32(4, Endian.little) != bytes.length - 8 ||
      data.getUint32(8) != 0x57454250) {
    // WEBP
    _invalidImage();
  }
  var offset = 12;
  (int, int)? canvasSize;
  (int, int)? frameSize;
  var sawIcc = false;
  var sawAlpha = false;
  var chunks = 0;
  int u24(int start) =>
      bytes[start] | (bytes[start + 1] << 8) | (bytes[start + 2] << 16);
  while (offset + 8 <= bytes.length) {
    if (++chunks > _maxImageChunks) {
      _invalidImage();
    }
    final kind = data.getUint32(offset);
    final length = data.getUint32(offset + 4, Endian.little);
    final payload = offset + 8;
    final end = payload + length;
    final next = end + (length & 1);
    if (next > bytes.length || (next != end && bytes[end] != 0)) {
      _invalidImage();
    }
    switch (kind) {
      case 0x414e494d || 0x414e4d46: // ANIM, ANMF
        _invalidImage();
      case 0x56503858: // VP8X
        if (offset != 12 || length != 10 || (bytes[payload] & 2) != 0) {
          _invalidImage();
        }
        canvasSize = (u24(payload + 4) + 1, u24(payload + 7) + 1);
      case 0x49434350: // ICCP
        // Reconstruction/color correction chunks have ordered placement,
        // unlike metadata and unknown chunks (WebP RIFF specification).
        if (canvasSize == null || sawIcc || sawAlpha || frameSize != null) {
          _invalidImage();
        }
        sawIcc = true;
      case 0x414c5048: // ALPH
        if (canvasSize == null || sawAlpha || frameSize != null || length < 1) {
          _invalidImage();
        }
        sawAlpha = true;
      case 0x56503820: // VP8 lossy key frame
        if (frameSize != null ||
            length < 10 ||
            (bytes[payload] & 1) != 0 ||
            u24(payload + 3) != 0x2a019d) {
          _invalidImage();
        }
        frameSize = (
          data.getUint16(payload + 6, Endian.little) & 0x3fff,
          data.getUint16(payload + 8, Endian.little) & 0x3fff,
        );
      case 0x5650384c: // VP8L lossless frame
        if (frameSize != null ||
            sawAlpha ||
            length < 5 ||
            bytes[payload] != 0x2f) {
          _invalidImage();
        }
        final header = data.getUint32(payload + 1, Endian.little);
        // VP8L bitstream version must be zero. VP8X reserved fields are
        // intentionally ignored, as required for readers by the RIFF spec.
        if ((header >> 29) != 0) {
          _invalidImage();
        }
        frameSize = ((header & 0x3fff) + 1, ((header >> 14) & 0x3fff) + 1);
    }
    offset = next;
  }
  if (offset != bytes.length ||
      frameSize == null ||
      (canvasSize != null && canvasSize != frameSize)) {
    _invalidImage();
  }
  _checkImageSize(frameSize.$1, frameSize.$2, remainingPixels);
  return frameSize;
}

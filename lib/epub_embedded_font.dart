import 'dart:typed_data';

// This is a bounded header/embedding-permission gate, not a font decoder.
// Flutter's normal font loader still decides whether a font can be used.
bool isEmbeddableEpubFont(Uint8List bytes, {required bool openType}) {
  final flags = epubFontEmbeddingPermission(bytes, openType: openType);
  return flags == 0 || flags == 8;
}

/// Expected SFNT type, bounds and required tables must all be valid before
/// returning a permissions value. The caller chooses a supported policy.
int? epubFontEmbeddingPermission(Uint8List bytes, {required bool openType}) {
  if (bytes.length < 12 || bytes.length > 1024 * 1024) return null;
  final data = ByteData.sublistView(bytes);
  final signature = data.getUint32(0);
  if (signature != (openType ? 0x4f54544f : 0x00010000)) return null;
  final count = data.getUint16(4);
  final tableEnd = 12 + count * 16;
  if (count < 6 || count > 64 || tableEnd > data.lengthInBytes) return null;
  final tables = <int>{};
  final occupied = <(int, int)>[];
  int? flags;
  for (var i = 0; i < count; i++) {
    final entry = 12 + i * 16;
    final tag = data.getUint32(entry);
    final offset = data.getUint32(entry + 8);
    final size = data.getUint32(entry + 12);
    if (!tables.add(tag) ||
        offset % 4 != 0 ||
        offset < tableEnd ||
        offset > bytes.length ||
        size > bytes.length - offset) {
      return null;
    }
    if (size > 0) occupied.add((offset, offset + size));
    // Skip font formats carrying SVG and variation tables for this first pass.
    if (tag == 0x53564720 || tag == 0x66766172) return null;
    if (tag == 0x4f532f32) {
      if (size < 10) return null;
      flags = data.getUint16(offset + 8);
    }
  }
  occupied.sort((a, b) => a.$1.compareTo(b.$1));
  for (var i = 1; i < occupied.length; i++) {
    if (occupied[i].$1 < occupied[i - 1].$2) return null;
  }
  final required = {
    0x636d6170,
    0x68656164,
    0x68686561,
    0x686d7478,
    0x6d617870,
    0x6e616d65,
    if (openType) 0x43464620 else ...{0x676c7966, 0x6c6f6361},
  };
  return tables.containsAll(required) ? flags : null;
}

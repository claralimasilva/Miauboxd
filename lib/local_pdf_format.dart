import 'dart:typed_data';

bool isLocalPdfName(String name) => name.trim().toLowerCase().endsWith('.pdf');

bool hasLocalPdfHeader(Uint8List bytes) =>
    bytes.length > 8 &&
    bytes[0] == 0x25 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x44 &&
    bytes[3] == 0x46 &&
    bytes[4] == 0x2D;

int localPdfPageAt(String? saved) {
  final match = RegExp(r'^pdf:([1-9][0-9]{0,3})$').firstMatch(saved ?? '');
  return int.tryParse(match?.group(1) ?? '') ?? 1;
}

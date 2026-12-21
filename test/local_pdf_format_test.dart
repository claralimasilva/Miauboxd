import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/local_pdf_format.dart';

void main() {
  test('detects local PDF without trusting just its filename', () {
    expect(isLocalPdfName('obra.PDF'), isTrue);
    expect(isLocalPdfName('obra.pdf.html'), isFalse);
    expect(
      hasLocalPdfHeader(Uint8List.fromList(ascii.encode('%PDF-1.7\n'))),
      isTrue,
    );
    expect(
      hasLocalPdfHeader(Uint8List.fromList(ascii.encode('<html>teste</html>'))),
      isFalse,
    );
    expect(hasLocalPdfHeader(Uint8List(0)), isFalse);
  });

  test('restores only valid PDF locators, never EPUB or HTML positions', () {
    expect(localPdfPageAt('pdf:24'), 24);
    expect(localPdfPageAt('pdf:0'), 1);
    expect(localPdfPageAt('pdf:01'), 1);
    expect(localPdfPageAt('pdf:999999'), 1);
    expect(localPdfPageAt('{"chapter":2,"page":3}'), 1);
    expect(localPdfPageAt(null), 1);
  });
}

import 'package:flutter_test/flutter_test.dart';
import '../lib/social_attachment_picker.dart';

void main() {
  test('reads a GIF split across stream boundaries', () async {
    final draft = await readSocialAttachment(
      Stream.fromIterable([
        'GIF'.codeUnits,
        '89a'.codeUnits,
      ]),
      6,
    );
    expect(draft.mimeType, 'image/gif');
    expect(draft.bytes, 'GIF89a'.codeUnits);
  });

  test('rejects a mismatched length or unsupported format', () async {
    final bytes = 'GIF89a'.codeUnits;
    await expectLater(
      readSocialAttachment(Stream.value(bytes), 5),
      throwsFormatException,
    );
    await expectLater(
      readSocialAttachment(Stream.value(bytes), 7),
      throwsFormatException,
    );
    await expectLater(
      readSocialAttachment(Stream.value('<svg>'.codeUnits), 5),
      throwsFormatException,
    );
  });

  test('rejects an oversized selection before subscribing', () async {
    var read = false;
    Stream<List<int>> input() async* {
      read = true;
      yield [1];
    }

    await expectLater(
      readSocialAttachment(input(), socialAttachmentMaxBytes + 1),
      throwsFormatException,
    );
    expect(read, isFalse);
  });
}

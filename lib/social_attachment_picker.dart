import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

const socialAttachmentMaxBytes = 7 * 512 * 1024;

class SocialAttachmentDraft {
  const SocialAttachmentDraft(
    this.bytes,
    this.mimeType, {
    this.isThumbnail = false,
  }) : giphyId = null,
       giphyPreview = null,
       giphyCredit = null;
  SocialAttachmentDraft.giphy(String id, String preview, {this.giphyCredit})
    : bytes = Uint8List(0),
      mimeType = 'image/gif',
      isThumbnail = false,
      giphyId = id,
      giphyPreview = preview;

  final Uint8List bytes;
  final String mimeType;
  final bool isThumbnail;
  final String? giphyId, giphyPreview, giphyCredit;
}

String? detectSocialAttachmentMime(List<int> bytes) {
  bool signature(int offset, List<int> expected) {
    if (bytes.length < offset + expected.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (bytes[offset + i] != expected[i]) return false;
    }
    return true;
  }

  if (signature(0, const [255, 216, 255])) return 'image/jpeg';
  if (signature(0, const [137, 80, 78, 71, 13, 10, 26, 10])) {
    return 'image/png';
  }
  if (signature(0, 'GIF87a'.codeUnits) || signature(0, 'GIF89a'.codeUnits)) {
    return 'image/gif';
  }
  if (signature(0, 'RIFF'.codeUnits) && signature(8, 'WEBP'.codeUnits)) {
    return 'image/webp';
  }
  return null;
}

Future<SocialAttachmentDraft> readSocialAttachment(
  Stream<List<int>> stream,
  int size,
) async {
  if (size <= 0 || size > socialAttachmentMaxBytes) {
    throw const FormatException('Escolha uma imagem ou GIF de até 3,5 MiB.');
  }
  final buffer = BytesBuilder(copy: true);
  await for (final chunk in stream) {
    if (chunk.length > size - buffer.length) {
      throw const FormatException(
        'O tamanho do anexo mudou. Selecione de novo.',
      );
    }
    buffer.add(chunk);
  }
  if (buffer.length != size) {
    throw const FormatException('Não foi possível ler o arquivo inteiro.');
  }
  final bytes = buffer.takeBytes();
  final mime = detectSocialAttachmentMime(bytes);
  if (mime == null) {
    throw const FormatException('Use uma imagem JPG, PNG, WebP ou GIF.');
  }
  return SocialAttachmentDraft(bytes, mime);
}

Future<SocialAttachmentDraft?> pickSocialAttachment() async {
  final selection = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'gif'],
    withData: false,
    withReadStream: true,
  );
  if (selection == null) return null;
  final file = selection.files.single;
  final stream = file.readStream;
  if (stream == null) {
    throw const FormatException(
      'Não foi possível acessar o anexo selecionado.',
    );
  }
  return readSocialAttachment(stream, file.size);
}

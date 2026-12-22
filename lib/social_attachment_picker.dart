import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

const socialAttachmentMaxBytes = 5 * 1024 * 1024;

class SocialAttachmentDraft {
  const SocialAttachmentDraft(this.bytes, this.mimeType);

  final Uint8List bytes;
  final String mimeType;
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
  if (signature(0, 'GIF87a'.codeUnits) ||
      signature(0, 'GIF89a'.codeUnits)) {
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
    throw const FormatException('Escolha uma imagem ou GIF de até 5 MB.');
  }
  final buffer = BytesBuilder(copy: true);
  await for (final chunk in stream) {
    if (chunk.length > size - buffer.length) {
      throw const FormatException('O tamanho do anexo mudou. Selecione de novo.');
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
    throw const FormatException('Não foi possível acessar o anexo selecionado.');
  }
  return readSocialAttachment(stream, file.size);
}

/// Preview only. The parent owns the draft and is responsible for publishing it
/// atomically with its post; selection does not trigger any network requests.
class SocialAttachmentPicker extends StatefulWidget {
  const SocialAttachmentPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.pick = pickSocialAttachment,
  });

  final SocialAttachmentDraft? value;
  final ValueChanged<SocialAttachmentDraft?> onChanged;
  final bool enabled;
  final Future<SocialAttachmentDraft?> Function() pick;

  @override
  State<SocialAttachmentPicker> createState() => _SocialAttachmentPickerState();
}

class _SocialAttachmentPickerState extends State<SocialAttachmentPicker> {
  bool _picking = false;
  String? _error;

  Future<void> _choose() async {
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final draft = await widget.pick();
      if (mounted && widget.enabled && draft != null) {
        widget.onChanged(draft);
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Não foi possível abrir o anexo.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = widget.value;
    final canEdit = widget.enabled && !_picking;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (draft != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              draft.bytes,
              height: 128,
              cacheWidth: 384,
              fit: BoxFit.contain,
              semanticLabel: 'Prévia do anexo',
              errorBuilder: (context, error, stackTrace) =>
                  const Text('Não foi possível mostrar a prévia.'),
            ),
          ),
        Wrap(
          children: [
            TextButton.icon(
              onPressed: canEdit ? _choose : null,
              icon: const Icon(Icons.attach_file_rounded),
              label: Text(
                _picking
                    ? 'Abrindo arquivos…'
                    : draft == null
                    ? 'Anexar imagem ou GIF'
                    : 'Trocar anexo',
              ),
            ),
            if (draft != null)
              TextButton(
                onPressed: canEdit ? () => widget.onChanged(null) : null,
                child: const Text('Remover anexo'),
              ),
          ],
        ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}

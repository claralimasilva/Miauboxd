import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cloud_backup.dart';
import 'local_epub_reader.dart';
import 'local_epub_store.dart';

/// Local-only ordinary-book gallery covers. Entries keep their catalog poster;
/// neither raw photos nor local filesystem paths reach library/social backups.
class GalleryBookCovers {
  static const maxInputBytes = 8 * 1024 * 1024;
  static int _revision = -1;
  static Set<String> _known = {};
  static int _generation = 0;

  static void _ensureScope() {
    final revision = MiauCloud.localAccountRevision.value;
    if (_revision != revision) {
      _revision = revision;
      _known = {};
      _generation++;
    }
  }

  static bool hasKnown(String id) {
    _ensureScope();
    return _known.contains(id);
  }

  static Future<bool> hasStored(String id) async {
    _ensureScope();
    final revision = _revision;
    try {
      final key = await EpubShelf.key(id);
      final ids = await EpubShelf.store.existingBookCovers([key]);
      if (revision != MiauCloud.localAccountRevision.value) return false;
      if (ids.contains(key)) {
        _known.add(id);
        return true;
      }
      _known.remove(id);
    } catch (_) {
      // Preserve known-positive state when the private database is temporarily
      // unavailable. Catalog covers do not replace local image bytes anyway.
      return revision == MiauCloud.localAccountRevision.value && hasKnown(id);
    }
    return false;
  }

  /// Restore only account-scoped presence. No image bytes are read in bulk.
  static Future<Set<String>?> refresh(Iterable<String> ids) async {
    _ensureScope();
    final revision = _revision;
    final generation = ++_generation;
    try {
      final byKey = <String, String>{};
      for (final id in ids.toSet()) {
        final key = await EpubShelf.key(id);
        if (revision != MiauCloud.localAccountRevision.value) return null;
        byKey[key] = id;
      }
      final found = await EpubShelf.store.existingBookCovers(byKey.keys);
      if (revision != MiauCloud.localAccountRevision.value ||
          generation != _generation) {
        return null;
      }
      final result = {
        for (final key in found) ?byKey[key],
      };
      _known = result;
      return Set.unmodifiable(result);
    } catch (_) {
      return null;
    }
  }

  static bool _isSupported(Uint8List bytes) {
    if (bytes.length < 12) return false;
    const png = [137, 80, 78, 71, 13, 10, 26, 10];
    return List.generate(8, (i) => bytes[i]).join(',') == png.join(',') ||
        (bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255) ||
        (String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
            String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP');
  }

  static Future<Uint8List?> _preview(Uint8List original) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      if (!_isSupported(original)) return null;
      buffer = await ui.ImmutableBuffer.fromUint8List(original);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width <= 0 || height <= 0 || width * height > 16000000) return null;
      codec = await descriptor.instantiateCodec(
        targetWidth: width >= height && width > 420 ? 420 : null,
        targetHeight: height > width && height > 420 ? 420 : null,
      );
      if (codec.frameCount != 1) return null;
      image = (await codec.getNextFrame()).image;
      // Re-encode decoded pixels; original metadata and file name are not kept.
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null || data.lengthInBytes > LocalEpubStore.maxCoverBytes) {
        return null;
      }
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  static Future<bool> edit(
    BuildContext context,
    String bookId, {
    required bool Function() stillCurrent,
    bool remove = false,
  }) async {
    _ensureScope();
    final revision = _revision;
    bool active() =>
        context.mounted &&
        stillCurrent() &&
        revision == MiauCloud.localAccountRevision.value;
    try {
      final key = await EpubShelf.key(bookId, fresh: true);
      if (!active()) return false;
      Uint8List? image;
      if (remove) {
        if (await EpubShelf.store.readBookCover(key) == null || !active()) {
          return false;
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
          withData: false,
          withReadStream: true,
        );
        final file = result?.files.single;
        if (!active() || file == null) return false;
        final stream = file.readStream;
        if (stream == null || file.size <= 0 || file.size > maxInputBytes) {
          throw const FormatException(
            'Escolha um JPG, PNG ou WebP de até 8 MiB.',
          );
        }
        final input = BytesBuilder(copy: false);
        await for (final chunk in stream) {
          if (!active()) return false;
          if (chunk.length > maxInputBytes - input.length) {
            throw const FormatException('A imagem ultrapassa 8 MiB.');
          }
          input.add(chunk);
        }
        image = await _preview(input.takeBytes());
        if (image == null) {
          throw const FormatException('Não foi possível preparar esta imagem.');
        }
      }
      if (!context.mounted || !active()) return false;
      final preview = image;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(remove ? 'Remover capa da galeria?' : 'Prévia da capa'),
          content: preview == null
              ? const Text('A obra e o arquivo de leitura não serão alterados.')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.memory(preview, height: 180, fit: BoxFit.contain),
                    const Text(
                      'A capa fica só neste dispositivo, nesta conta.',
                    ),
                  ],
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(remove ? 'Remover capa' : 'Aplicar'),
            ),
          ],
        ),
      );
      if (confirmed != true ||
          !active() ||
          await EpubShelf.key(bookId, fresh: true) != key ||
          !active()) {
        return false;
      }
      await EpubShelf.store.writeBookCover(key, preview);
      if (!active()) return false;
      _generation++;
      if (remove) {
        _known.remove(bookId);
      } else {
        _known.add(bookId);
      }
      EpubShelf.revision.value++;
      return true;
    } catch (error) {
      if (context.mounted && active()) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              error is FormatException
                  ? error.message.toString()
                  : 'Não foi possível salvar a capa neste dispositivo.',
            ),
          ),
        );
      }
      return false;
    }
  }
}

/// The saved book details can expose this action explicitly. Removal touches
/// only the gallery image, not the library record, ebook or public cover.
class GalleryBookCoverActions extends StatefulWidget {
  const GalleryBookCoverActions({super.key, required this.bookId});
  final String bookId;

  @override
  State<GalleryBookCoverActions> createState() =>
      _GalleryBookCoverActionsState();
}

class _GalleryBookCoverActionsState extends State<GalleryBookCoverActions> {
  bool _busy = false;
  late Future<bool> _presence = _load();

  Future<bool> _load() async {
    try {
      final key = await EpubShelf.key(widget.bookId);
      return (await EpubShelf.store.existingBookCovers([key])).contains(key);
    } catch (_) {
      return false;
    }
  }

  void _refresh() {
    if (mounted) setState(() => _presence = _load());
  }

  @override
  void initState() {
    super.initState();
    EpubShelf.revision.addListener(_refresh);
    MiauCloud.localAccountRevision.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant GalleryBookCoverActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId) _refresh();
  }

  @override
  void dispose() {
    EpubShelf.revision.removeListener(_refresh);
    MiauCloud.localAccountRevision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _edit({bool remove = false}) async {
    if (_busy) return;
    final id = widget.bookId;
    setState(() => _busy = true);
    try {
      await GalleryBookCovers.edit(
        context,
        id,
        remove: remove,
        stillCurrent: () => mounted && widget.bookId == id,
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _presence = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _presence,
    builder: (_, snapshot) => Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _edit(),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Capa da galeria'),
        ),
        if (snapshot.connectionState == ConnectionState.done &&
            snapshot.data == true)
          IconButton(
            tooltip: 'Remover capa da galeria',
            onPressed: _busy ? null : () => _edit(remove: true),
            icon: Icon(
              Icons.delete_outline,
              color: Theme.of(context).colorScheme.error,
            ),
          ),
      ],
    ),
  );
}

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import 'cover_clipboard.dart';

import 'cloud_backup.dart';
import 'local_epub_reader.dart';
import 'local_epub_store.dart';
import 'miau_spacing.dart';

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

  /// Exact one-work presence for a missing catalog-cover repair. Unknown
  /// storage/account state is not the same as absence; never reset the known
  /// whole-library cache when checking just one record.
  static Future<bool?> verifiedPresence(String id) async {
    _ensureScope();
    final revision = _revision;
    try {
      final key = await EpubShelf.key(id);
      final ids = await EpubShelf.store.existingBookCovers([key]);
      if (revision != MiauCloud.localAccountRevision.value) return null;
      return ids.contains(key);
    } catch (_) {
      return null;
    }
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
      final result = {for (final key in found) ?byKey[key]};
      _known = result;
      return Set.unmodifiable(result);
    } catch (_) {
      return null;
    }
  }

  static bool _isSupported(Uint8List bytes) {
    if (bytes.length < 12) return false;
    const png = [137, 80, 78, 71, 13, 10, 26, 10];
    return _isAvif(bytes) ||
        List.generate(8, (i) => bytes[i]).join(',') == png.join(',') ||
        (bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255) ||
        (String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
            String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP');
  }

  static bool _isAvif(Uint8List bytes) {
    if (bytes.length < 16 ||
        String.fromCharCodes(bytes.sublist(4, 8)) != 'ftyp') {
      return false;
    }
    final size = ByteData.sublistView(bytes).getUint32(0);
    if (size < 16 || size > bytes.length || size > 4096 || size % 4 != 0) {
      return false;
    }
    bool isBrand(int offset) => const [
      'avif',
      'avis',
    ].contains(String.fromCharCodes(bytes.sublist(offset, offset + 4)));
    if (isBrand(8)) return true;
    for (var i = 16; i + 4 <= size; i += 4) {
      if (isBrand(i)) return true;
    }
    return false;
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
      if (!context.mounted || !active()) return false;
      Uint8List? image;
      if (remove) {
        if (await EpubShelf.store.readBookCover(key) == null || !active()) {
          return false;
        }
      } else {
        image = await showDialog<Uint8List>(
          context: context,
          builder: (_) => _CoverImageSourceDialog(active: active),
        );
        if (!active() || image == null) return false;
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
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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

/// Explicit local image chooser. Native clipboard and browser event handlers
/// exist only while this dialog is the active route.
class _CoverImageSourceDialog extends StatefulWidget {
  const _CoverImageSourceDialog({required this.active});
  final bool Function() active;

  @override
  State<_CoverImageSourceDialog> createState() =>
      _CoverImageSourceDialogState();
}

class _CoverImageSourceDialogState extends State<_CoverImageSourceDialog> {
  final _dropZone = GlobalKey();
  VoidCallback? _stopListening;
  bool _busy = false;
  String? _error;
  bool get _active =>
      mounted && widget.active() && ModalRoute.of(context)?.isCurrent == true;
  bool get _canAccept => _active && !_busy;
  bool get _desktopWeb =>
      kIsWeb &&
      const [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ].contains(defaultTargetPlatform);

  @override
  void initState() {
    super.initState();
    if (_desktopWeb) {
      _stopListening = listenCoverClipboard(
        active: () => _canAccept,
        insideDropZone: (x, y) {
          final box = _dropZone.currentContext?.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return false;
          final point = box.globalToLocal(Offset(x, y));
          return (Offset.zero & box.size).contains(point);
        },
        limit: GalleryBookCovers.maxInputBytes,
        accept: (image) => _choose(() => image),
      );
    }
  }

  @override
  void dispose() {
    _stopListening?.call();
    super.dispose();
  }

  Future<Uint8List?> _pickGallery() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'avif'],
      withData: false,
      withReadStream: true,
    );
    final file = result?.files.single;
    if (!_active || file == null) return null;
    final stream = file.readStream;
    if (stream == null ||
        file.size <= 0 ||
        file.size > GalleryBookCovers.maxInputBytes) {
      throw const FormatException(
        'Escolha um JPG, PNG, WebP ou AVIF de até 8 MiB.',
      );
    }
    final input = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (!_active) return null;
      if (chunk.length > GalleryBookCovers.maxInputBytes - input.length) {
        throw const FormatException('A imagem ultrapassa 8 MiB.');
      }
      input.add(chunk);
    }
    return input.takeBytes();
  }

  Future<void> _choose(Future<Uint8List?> Function() source) async {
    if (!_canAccept) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final input = await source();
      if (!_active || input == null) return;
      if (input.isEmpty || input.length > GalleryBookCovers.maxInputBytes) {
        throw const FormatException('Escolha uma imagem de até 8 MiB.');
      }
      final preview = await GalleryBookCovers._preview(input);
      if (!mounted || !_active) return;
      if (preview == null) {
        throw const FormatException(
          'Não foi possível abrir a imagem. Tente JPG, PNG ou WebP se o AVIF não for compatível.',
        );
      }
      Navigator.pop(context, preview);
    } catch (error) {
      if (_active) {
        setState(() {
          _error = error is FormatException
              ? error.message.toString()
              : 'Não foi possível abrir a imagem.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Adicionar capa'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_desktopWeb)
          Container(
            key: _dropZone,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              border: Border.all(color: Theme.of(context).colorScheme.outline),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.file_upload_outlined),
                SizedBox(height: 8),
                Text('Arraste a imagem até aqui', textAlign: TextAlign.center),
                Text('ou use Ctrl+V', textAlign: TextAlign.center),
              ],
            ),
          ),
        if (_desktopWeb) const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _choose(_pickGallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Escolher da galeria'),
        ),
        if (kIsWeb || defaultTargetPlatform == TargetPlatform.android) ...[
          const SizedBox(height: MiauSpacing.buttonGap),
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => _choose(
                    () => readCoverClipboard(GalleryBookCovers.maxInputBytes),
                  ),
            icon: const Icon(Icons.content_paste),
            label: const Text('Colar imagem'),
          ),
        ],
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
    ],
  );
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
      spacing: MiauSpacing.buttonGap,
      runSpacing: MiauSpacing.buttonGap,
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

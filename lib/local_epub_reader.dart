// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'archive_epub.dart';
import 'cloud_backup.dart';
import 'kosync_connection.dart';
import 'kosync_progress_preview.dart';
import 'local_epub.dart';
import 'local_epub_store.dart';
import 'local_pdf_format.dart';
import 'local_pdf_reader.dart';
import 'reader_volume_keys.dart';

/// A picked file stays in memory until the work is saved.
class LocalReadingAttachment {
  LocalReadingAttachment._(
    this.filename,
    this._bytes,
    this.metadata,
    this._pages,
    this._ownerRevision,
  );

  final String filename;
  final Uint8List _bytes;
  final LocalBookFileMetadata metadata;
  final int? _pages;
  final int _ownerRevision;

  static Future<LocalReadingAttachment?> pick(bool Function() stillOpen) async {
    final ownerRevision = MiauCloud.localAccountRevision.value;
    bool isActive() =>
        stillOpen() && ownerRevision == MiauCloud.localAccountRevision.value;
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'html', 'htm', 'pdf'],
      withData: false,
      withReadStream: true,
    );
    final source = result?.files.single;
    if (source == null || !isActive()) return null;
    final isHtml = LocalEpub.isHtmlFilename(source.name);
    final maxBytes = isHtml
        ? LocalEpub.maxHtmlBytes
        : LocalEpubStore.maxFileBytes;
    final sizeMessage = isHtml
        ? 'Escolha um HTML de até 2 MiB.'
        : 'Escolha um EPUB ou PDF de até 32 MiB.';
    if (source.size <= 0 || source.size > maxBytes) {
      throw FormatException(sizeMessage);
    }
    final stream = source.readStream;
    if (stream == null) {
      throw const FormatException(
        'Não foi possível ler o arquivo selecionado.',
      );
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (!isActive()) return null;
      if (data.length + chunk.length > maxBytes) {
        throw FormatException(sizeMessage);
      }
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    if (isLocalPdfName(source.name)) {
      await validateLocalPdf(bytes);
      if (!isActive()) return null;
      return LocalReadingAttachment._(
        source.name,
        bytes,
        const LocalBookFileMetadata(),
        null,
        ownerRevision,
      );
    }

    final document = await compute(LocalEpub.parseAttachment, (
      source.name,
      bytes,
    ));
    if (!isActive()) return null;
    return LocalReadingAttachment._(
      source.name,
      bytes,
      document.metadata,
      document.numberedPages,
      ownerRevision,
    );
  }

  Future<bool> save(String bookId) async {
    if (_ownerRevision != MiauCloud.localAccountRevision.value) return false;
    final storageKey = await EpubShelf.key(bookId, fresh: true);
    if (_ownerRevision != MiauCloud.localAccountRevision.value) return false;
    await EpubShelf.store.save(
      storageKey,
      _bytes,
      filename: filename,
      numberedPages: _pages ?? 0,
    );
    EpubShelf.revision.value++;
    return true;
  }
}

/// Attachment files and detailed locators are not part of MediaEntry.
class EpubShelf {
  static final store = LocalEpubStore();
  static final revision = ValueNotifier<int>(0);
  static int _scopeRevision = -1;
  static Future<String>? _scope;

  static Future<String> key(String bookId, {bool fresh = false}) async {
    final current = MiauCloud.localAccountRevision.value;
    if (current != _scopeRevision) {
      _scopeRevision = current;
      _scope = null;
    }
    final owner = await (fresh ? _loadOwner() : (_scope ??= _loadOwner()));
    if (current != MiauCloud.localAccountRevision.value) {
      return key(bookId, fresh: fresh);
    }
    return sha256.convert(utf8.encode(jsonEncode([owner, bookId]))).toString();
  }

  static Future<String> _loadOwner() async {
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      return user == null ? 'guest' : 'account:$user';
    } finally {
      client.close();
    }
  }

  static Future<Uint8List?> readCover(String bookId) async {
    try {
      final storageKey = await key(bookId);
      final bytes =
          await store.readFanficCover(storageKey) ??
          await store.readCover(storageKey);
      return await key(bookId) == storageKey ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> contains(String bookId) async {
    try {
      return await store.contains(await key(bookId));
    } catch (_) {
      return false;
    }
  }

  static Future<Uri?> fanficAo3Link(String bookId) async {
    final scopeRevision = MiauCloud.localAccountRevision.value;
    try {
      final storageKey = await key(bookId, fresh: true);
      if (scopeRevision != MiauCloud.localAccountRevision.value) return null;
      final saved = await store.read(storageKey);
      if (saved == null || isLocalPdfName(saved.filename)) return null;
      final book = await compute(LocalEpub.parseAttachment, (
        saved.filename,
        saved.bytes,
      ));
      if (scopeRevision != MiauCloud.localAccountRevision.value) return null;
      return book.metadata.ao3WorkUrl;
    } catch (_) {
      return null;
    }
  }

  // Older attachments did not store derived navigation metadata. Inspect them
  // in an isolate only on their details page, never while building the shelf.
  static Future<({bool hasFile, int? pages, bool isHtml, bool isEpub})>
  pagination(String bookId) async {
    var hasFile = false;
    var isHtml = false;
    var isEpub = false;
    try {
      final storageKey = await key(bookId);
      final info = await store.pagination(storageKey);
      if (info == null) {
        return (hasFile: false, pages: null, isHtml: false, isEpub: false);
      }
      hasFile = true;
      isHtml = LocalEpub.isHtmlFilename(info.filename);
      if (isHtml) {
        return (hasFile: true, pages: null, isHtml: true, isEpub: false);
      }
      if (isLocalPdfName(info.filename)) {
        return (hasFile: true, pages: null, isHtml: false, isEpub: false);
      }
      isEpub = info.filename.toLowerCase().endsWith('.epub');
      final recorded = info.numberedPages;
      if (recorded != null) {
        return (
          hasFile: true,
          pages: recorded > 0 ? recorded : null,
          isHtml: false,
          isEpub: isEpub,
        );
      }
      final saved = await store.read(storageKey);
      if (saved == null) {
        return (hasFile: false, pages: null, isHtml: false, isEpub: false);
      }
      final epub = await compute(LocalEpub.parse, saved.bytes);
      return (
        hasFile: true,
        pages: epub.numberedPages,
        isHtml: false,
        isEpub: isEpub,
      );
    } catch (_) {
      return (hasFile: hasFile, pages: null, isHtml: isHtml, isEpub: isEpub);
    }
  }

  static Future<EpubReadOutcome?> open(
    BuildContext context, {
    required String bookId,
    required String title,
    Future<void> Function(int percent)? onCheckpoint,
  }) async {
    final ownerRevision = MiauCloud.localAccountRevision.value;
    final storageKey = await key(bookId, fresh: true);
    final saved = await store.read(storageKey);
    if (saved == null ||
        !context.mounted ||
        await key(bookId, fresh: true) != storageKey) {
      return null;
    }
    final pdf = isLocalPdfName(saved.filename);
    final epub = pdf
        ? null
        : await compute(LocalEpub.parseAttachment, (
            saved.filename,
            saved.bytes,
          ));
    if (!context.mounted || await key(bookId, fresh: true) != storageKey) {
      return null;
    }
    EpubReadOutcome? outcome;
    Future<void> pending = Future.value();
    Future<void> checkpointChain = Future.value();
    int? lastCheckpoint;
    Future<void> checkpoint() {
      checkpointChain = checkpointChain.catchError((Object _) {}).then((
        _,
      ) async {
        await pending;
        final recorded = outcome?.percent;
        if (recorded == null ||
            recorded == lastCheckpoint ||
            await key(bookId, fresh: true) != storageKey) {
          return;
        }
        await onCheckpoint?.call(recorded);
        lastCheckpoint = recorded;
      });
      return checkpointChain;
    }

    Future<void> remember(String location, int? percent) {
      pending = pending.catchError((Object _) {}).then((_) async {
        if (await key(bookId, fresh: true) != storageKey) return;
        await store.updateLocation(storageKey, location);
        if (percent != null) outcome = EpubReadOutcome(percent);
      });
      return pending;
    }

    final volumeKey = ReaderVolumeKeys.supported
        ? 'reader_volume_keys_v1:${await key('reader-volume-preferences')}'
        : null;
    if (!context.mounted ||
        MiauCloud.localAccountRevision.value != ownerRevision) {
      return null;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => epub == null
            ? LocalPdfReadingPage(
                title: title,
                bytes: saved.bytes,
                sourceId: sha256.convert(saved.bytes).toString(),
                initialLocation: saved.location,
                onBackground: checkpoint,
                onChange: remember,
                volumePreferenceKey: volumeKey,
                volumeOwnerRevision: ownerRevision,
              )
            : EpubReadingPage(
                title: title,
                book: epub,
                initialLocation: saved.location,
                onBackground: checkpoint,
                onChange: remember,
                volumePreferenceKey: volumeKey,
                volumeOwnerRevision: ownerRevision,
              ),
      ),
    );
    await checkpoint();
    return outcome;
  }
}

class EpubReadOutcome {
  const EpubReadOutcome(this.percent);
  final int percent;
}

/// An opted-in EPUB cover; the catalog cover remains the device-independent one.
class EpubLocalCover extends StatefulWidget {
  const EpubLocalCover({super.key, required this.bookId, required this.child});

  final String? bookId;
  final Widget child;

  @override
  State<EpubLocalCover> createState() => _EpubLocalCoverState();
}

class _EpubLocalCoverState extends State<EpubLocalCover> {
  late Future<Uint8List?>? _art = _load();

  Future<Uint8List?>? _load() {
    final id = widget.bookId;
    return id == null ? null : EpubShelf.readCover(id);
  }

  void _refresh() {
    if (mounted) setState(() => _art = _load());
  }

  @override
  void initState() {
    super.initState();
    EpubShelf.revision.addListener(_refresh);
    MiauCloud.localAccountRevision.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant EpubLocalCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bookId != oldWidget.bookId) _art = _load();
  }

  @override
  void dispose() {
    EpubShelf.revision.removeListener(_refresh);
    MiauCloud.localAccountRevision.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _art,
    builder: (context, snapshot) {
      final image = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      if (image == null) return widget.child;
      return Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  image,
                  fit: BoxFit.cover,
                  semanticLabel: 'Capa local do livro',
                  errorBuilder: (context, error, stack) =>
                      const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<Uint8List?> _bookCoverPreview(
  Uint8List original, {
  bool requireStill = false,
}) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(original);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 || height <= 0 || width * height > 16000000) return null;
    codec = await descriptor.instantiateCodec(
      targetWidth: width >= height && width > 420 ? 420 : null,
      targetHeight: height > width && height > 420 ? 420 : null,
    );
    if (requireStill && codec.frameCount != 1) return null;
    image = (await codec.getNextFrame()).image;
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

/// Pick and preview without sending the image or attaching it to MediaEntry.
class FanficLocalCoverActions extends StatefulWidget {
  const FanficLocalCoverActions({super.key, required this.bookId});
  final String bookId;

  @override
  State<FanficLocalCoverActions> createState() =>
      _FanficLocalCoverActionsState();
}

class _FanficLocalCoverActionsState extends State<FanficLocalCoverActions> {
  static const _maxInput = 8 * 1024 * 1024;
  bool _busy = false;

  Future<void> _edit({bool remove = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final bookId = widget.bookId;
    final owner = MiauCloud.localAccountRevision.value;
    bool active() =>
        mounted &&
        widget.bookId == bookId &&
        owner == MiauCloud.localAccountRevision.value;
    try {
      final key = await EpubShelf.key(bookId, fresh: true);
      if (!active()) return;
      Uint8List? preview;
      if (remove) {
        if (await EpubShelf.store.readFanficCover(key) == null || !active()) {
          if (active()) _message('Esta fanfic não tem capa personalizada.');
          return;
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
          withData: false,
          withReadStream: true,
        );
        final file = result?.files.single;
        if (!active() || file == null) return;
        final stream = file.readStream;
        if (stream == null || file.size <= 0 || file.size > _maxInput) {
          throw const FormatException(
            'Escolha um JPG, PNG ou WebP de até 8 MiB.',
          );
        }
        final input = BytesBuilder(copy: false);
        await for (final chunk in stream) {
          if (!active()) return;
          if (chunk.length > _maxInput - input.length) {
            throw const FormatException('A imagem ultrapassa 8 MiB.');
          }
          input.add(chunk);
        }
        final bytes = input.takeBytes();
        if (!_supportedFanficCover(bytes)) {
          throw const FormatException('A imagem precisa ser JPG, PNG ou WebP.');
        }
        preview = await _bookCoverPreview(bytes, requireStill: true);
        if (preview == null) {
          throw const FormatException(
            'Não foi possível preparar esta imagem. Tente uma menor.',
          );
        }
      }
      if (!mounted || !active()) return;
      final image = preview;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            remove ? 'Remover capa personalizada?' : 'Prévia da capa',
          ),
          content: image == null
              ? const Text(
                  'O arquivo de leitura e o progresso não serão alterados.',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.memory(image, height: 180, fit: BoxFit.contain),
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
      if (!active() ||
          confirmed != true ||
          await EpubShelf.key(bookId, fresh: true) != key ||
          !active()) {
        return;
      }
      await EpubShelf.store.writeFanficCover(key, preview);
      if (active()) {
        EpubShelf.revision.value++;
        _message(
          remove ? 'Capa personalizada removida.' : 'Capa personalizada salva.',
        );
      }
    } on FormatException catch (error) {
      if (active()) _message(error.message.toString());
    } catch (_) {
      if (active()) {
        _message('Não foi possível salvar a capa neste dispositivo.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    children: [
      TextButton.icon(
        onPressed: _busy ? null : _edit,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('Escolher capa da fanfic'),
      ),
      TextButton(
        onPressed: _busy ? null : () => _edit(remove: true),
        child: const Text('Remover capa personalizada'),
      ),
    ],
  );
}

bool _supportedFanficCover(Uint8List bytes) {
  bool has(int offset, List<int> signature) =>
      bytes.length >= offset + signature.length &&
      List.generate(
        signature.length,
        (i) => bytes[offset + i],
      ).asMap().entries.every((entry) => entry.value == signature[entry.key]);
  return has(0, const [0xff, 0xd8, 0xff]) ||
      has(0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) ||
      (has(0, const [0x52, 0x49, 0x46, 0x46]) &&
          has(8, const [0x57, 0x45, 0x42, 0x50]));
}

/// A small local-availability badge, with no remote check or EPUB read.
class EpubCoverBadge extends StatefulWidget {
  const EpubCoverBadge({super.key, required this.bookId, required this.child});
  final String bookId;
  final Widget child;

  @override
  State<EpubCoverBadge> createState() => _EpubCoverBadgeState();
}

class _EpubCoverBadgeState extends State<EpubCoverBadge> {
  late Future<bool> _available = EpubShelf.contains(widget.bookId);

  @override
  void initState() {
    super.initState();
    EpubShelf.revision.addListener(_refresh);
    MiauCloud.localAccountRevision.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() => _available = EpubShelf.contains(widget.bookId));
  }

  @override
  void didUpdateWidget(EpubCoverBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId) {
      _available = EpubShelf.contains(widget.bookId);
    }
  }

  @override
  void dispose() {
    EpubShelf.revision.removeListener(_refresh);
    MiauCloud.localAccountRevision.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.topRight,
    children: [
      EpubLocalCover(bookId: widget.bookId, child: widget.child),
      Positioned(
        top: 3,
        right: 3,
        child: FutureBuilder<bool>(
          future: _available,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done ||
                snapshot.data != true) {
              return const SizedBox.shrink();
            }
            final colors = Theme.of(context).colorScheme;
            return Tooltip(
              message: 'Tem ebook neste dispositivo',
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    border: Border.all(color: colors.surface, width: 1.5),
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(
                      Icons.menu_book_rounded,
                      size: 13,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}

class EpubDetailsActions extends StatefulWidget {
  const EpubDetailsActions({
    super.key,
    required this.bookId,
    required this.title,
    required this.saved,
    this.ensureSaved,
    this.archiveSource = '',
    this.onRead,
    this.onMetadata,
    this.fanfic = false,
  });

  final String bookId;
  final String title;
  final bool saved;
  final String archiveSource;
  final Future<bool> Function()? ensureSaved;
  final Future<void> Function(int percent)? onRead;
  final void Function(LocalBookFileMetadata)? onMetadata;
  final bool fanfic;

  @override
  State<EpubDetailsActions> createState() => _EpubDetailsActionsState();
}

class _EpubDetailsActionsState extends State<EpubDetailsActions> {
  late Future<({bool hasFile, int? pages, bool isHtml, bool isEpub})>
  _available = EpubShelf.pagination(widget.bookId);
  late Future<Uri?>? _ao3Link = widget.fanfic
      ? EpubShelf.fanficAo3Link(widget.bookId)
      : null;
  bool _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    EpubShelf.revision.addListener(_refresh);
    MiauCloud.localAccountRevision.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) {
      setState(() {
        _available = EpubShelf.pagination(widget.bookId);
        _ao3Link = widget.fanfic
            ? EpubShelf.fanficAo3Link(widget.bookId)
            : null;
      });
    }
  }

  @override
  void didUpdateWidget(EpubDetailsActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId ||
        oldWidget.fanfic != widget.fanfic ||
        oldWidget.archiveSource != widget.archiveSource) {
      _archiveLink = null;
      _archiveOnly = false;
      _available = EpubShelf.pagination(widget.bookId);
      _ao3Link = widget.fanfic ? EpubShelf.fanficAo3Link(widget.bookId) : null;
    }
  }

  @override
  void dispose() {
    EpubShelf.revision.removeListener(_refresh);
    MiauCloud.localAccountRevision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice = 'Não foi possível acessar o arquivo neste aparelho.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String message, String label) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(label),
            ),
          ],
        ),
      ) ??
      false;

  Uri? _archiveLink;
  bool _archiveOnly = false;
  bool get _archiveDownloadSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<String?> _archiveIdentifier() async {
    final source = ArchiveEpub.identifierFromSource(widget.archiveSource);
    if (source != null) return source;
    var typed = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Colar link do Internet Archive'),
        content: TextField(
          onChanged: (value) => typed = value,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://archive.org/details/identificador',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, typed.trim()),
            child: const Text('Ver edição'),
          ),
        ],
      ),
    );
    if (result == null) return null;
    final identifier = ArchiveEpub.identifierFromSource(result);
    if (identifier == null) {
      throw const FormatException(
        'Use o link oficial da página da edição no archive.org.',
      );
    }
    return identifier;
  }

  Future<void> _fromArchive() => _run(() async {
    final bookId = widget.bookId;
    final owner = MiauCloud.localAccountRevision.value;
    bool active() =>
        mounted &&
        widget.bookId == bookId &&
        widget.saved &&
        !widget.fanfic &&
        owner == MiauCloud.localAccountRevision.value;
    final id = await _archiveIdentifier();
    if (!active() || id == null) return;
    setState(() {
      _archiveLink = ArchiveEpub.source(id);
      _archiveOnly = !_archiveDownloadSupported;
    });
    if (!_archiveDownloadSupported) return;
    final key = await EpubShelf.key(bookId, fresh: true);
    if (!active()) return;
    final client = http.Client();
    try {
      final archive = ArchiveEpub(
        client,
        maxBytes: LocalEpubStore.maxFileBytes,
      );
      final offer = await archive.lookup(id);
      if (!mounted || !active()) return;
      if (offer == null) {
        setState(() => _archiveOnly = true);
        return;
      }
      final replacing = await EpubShelf.store.contains(key);
      if (!mounted || !active()) return;
      final found = [
        offer.title,
        if (offer.author.isNotEmpty) offer.author,
        'Edição: $id',
        'Arquivo: ${offer.filename} (${(offer.size / (1024 * 1024)).toStringAsFixed(1)} MiB)',
        'Licença: ${offer.license}',
        if (replacing)
          'Isto troca o ebook local e reinicia a posição salva neste arquivo.',
        'A cópia fica neste aparelho e não entra no backup.',
      ].join('\n');
      if (!await _confirm(
            replacing
                ? 'Trocar pelo EPUB do Internet Archive?'
                : 'Anexar edição aberta?',
            found,
            replacing ? 'Baixar e trocar' : 'Baixar e anexar',
          ) ||
          !active()) {
        return;
      }
      final bytes = await archive.download(offer);
      if (!active()) return;
      if (bytes == null) {
        setState(() => _archiveOnly = true);
        return;
      }
      final document = await compute(LocalEpub.parseAttachment, (
        offer.filename,
        bytes,
      ));
      final stillInAccount = await EpubShelf.key(bookId, fresh: true) == key;
      if (!active() || !stillInAccount) return;
      if (!replacing && await EpubShelf.store.contains(key)) {
        if (active()) {
          setState(
            () => _notice = 'Já há um ebook anexado. Tente novamente para confirmar a troca.',
          );
        }
        return;
      }
      if (!active()) return;
      await EpubShelf.store.save(
        key,
        bytes,
        filename: offer.filename,
        numberedPages: document.numberedPages,
      );
      EpubShelf.revision.value++;
      if (active()) setState(() => _notice = 'EPUB anexado neste aparelho.');
    } finally {
      client.close();
    }
  });

  Future<void> _choose({required bool replacing}) => _run(() async {
    final bookId = widget.bookId;
    final storageKey = await EpubShelf.key(bookId, fresh: true);
    if (!mounted) return;
    if (replacing &&
        !await _confirm(
          'Trocar ebook?',
          'A posição salva neste arquivo volta ao início.',
          'Trocar',
        )) {
      return;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub', 'html', 'htm', 'pdf'],
      withData: false,
      withReadStream: true,
    );
    final source = result?.files.single;
    if (source == null || !mounted) return;
    final isHtml = LocalEpub.isHtmlFilename(source.name);
    final maxBytes = isHtml
        ? LocalEpub.maxHtmlBytes
        : LocalEpubStore.maxFileBytes;
    final sizeMessage = isHtml
        ? 'Escolha um HTML de até 2 MiB.'
        : 'Escolha um EPUB ou PDF de até 32 MiB.';
    if (source.size <= 0 || source.size > maxBytes) {
      throw FormatException(sizeMessage);
    }
    final stream = source.readStream;
    if (stream == null) {
      throw const FormatException(
        'Não foi possível ler o arquivo selecionado.',
      );
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (!mounted) return;
      if (data.length + chunk.length > maxBytes) {
        throw FormatException(sizeMessage);
      }
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    final pdf = isLocalPdfName(source.name);
    if (pdf) await validateLocalPdf(bytes);
    final document = pdf
        ? null
        : await compute(LocalEpub.parseAttachment, (source.name, bytes));
    if (!mounted || widget.bookId != bookId) return;
    Uint8List? chosenCover;
    if (!isHtml && !pdf) {
      final embedded = await compute(LocalEpub.readEmbeddedCover, bytes);
      final preview = embedded == null
          ? null
          : await _bookCoverPreview(embedded);
      if (!mounted || await EpubShelf.key(bookId, fresh: true) != storageKey) {
        return;
      }
      if (!mounted) return;
      if (preview != null && await _confirmEmbeddedCover(preview)) {
        chosenCover = preview;
      }
    }
    // The owner can change while the cover confirmation is open. Recheck
    // before creating a library entry, not just before writing the local file.
    final stillInAccount =
        await EpubShelf.key(bookId, fresh: true) == storageKey;
    if (!mounted || !stillInAccount || widget.bookId != bookId) return;
    if (!widget.saved && !(await widget.ensureSaved?.call() ?? false)) return;
    if (!mounted || await EpubShelf.key(bookId, fresh: true) != storageKey) {
      return;
    }
    await EpubShelf.store.save(
      storageKey,
      bytes,
      filename: source.name,
      numberedPages: document?.numberedPages ?? 0,
      cover: chosenCover,
    );
    if (mounted &&
        document != null &&
        widget.bookId == bookId &&
        await EpubShelf.key(bookId, fresh: true) == storageKey &&
        mounted) {
      widget.onMetadata?.call(document.metadata);
    }
    EpubShelf.revision.value++;
  });

  Future<bool> _confirmEmbeddedCover(Uint8List preview) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Usar a capa do EPUB?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.memory(
                preview,
                height: 140,
                fit: BoxFit.contain,
                semanticLabel: 'Prévia da capa encontrada no EPUB',
              ),
              const SizedBox(height: 12),
              const Text('A capa fica só neste dispositivo.'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Só anexar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Usar capa'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _read() => _run(() async {
    await EpubShelf.open(
      context,
      bookId: widget.bookId,
      title: widget.title,
      onCheckpoint: widget.onRead,
    );
  });

  Future<void> _lookupKoSync() => _run(() async {
    final id = widget.bookId;
    final accountRevision = MiauCloud.localAccountRevision.value;
    final shelfRevision = EpubShelf.revision.value;
    bool stillCurrent() =>
        mounted &&
        widget.bookId == id &&
        MiauCloud.localAccountRevision.value == accountRevision &&
        EpubShelf.revision.value == shelfRevision;

    final prefs = await SharedPreferences.getInstance();
    final owner = prefs.getString(cloudLocalOwnerKey);
    final credentials = await KoSyncLocalSettings(owner ?? 'device').read();
    if (!stillCurrent()) return;
    if (credentials == null) {
      setState(() => _notice = 'Conecte o KOSync nos ajustes primeiro.');
      return;
    }
    final key = await EpubShelf.key(id, fresh: true);
    final saved = await EpubShelf.store.read(key);
    if (!stillCurrent()) return;
    if (saved == null || !saved.filename.toLowerCase().endsWith('.epub')) {
      setState(() => _notice = 'Anexe o mesmo arquivo EPUB usado no leitor.');
      return;
    }
    await compute(LocalEpub.parse, saved.bytes);
    final document = await compute(koSyncDocumentId, saved.bytes);
    if (!stillCurrent() ||
        prefs.getString(cloudLocalOwnerKey) != owner ||
        await EpubShelf.key(id, fresh: true) != key) {
      return;
    }
    if (!stillCurrent()) return;
    final client = http.Client();
    late final KoSyncPreview preview;
    try {
      preview = await KoSyncProgressPreview(client)
          .fetch(credentials, document);
    } finally {
      client.close();
    }
    if (!mounted || !stillCurrent()) return;
    final date = preview.updatedAt == null
        ? null
        : MaterialLocalizations.of(context)
              .formatMediumDate(preview.updatedAt!.toLocal());
    final message = switch (preview.status) {
      KoSyncPreviewStatus.found =>
        'No KOSync: ${(preview.fraction! * 100).toStringAsFixed(1).replaceAll('.', ',')}%${date == null ? '' : ' ($date)'}. '
            'A ficha e a posição deste aparelho não foram alteradas.',
      KoSyncPreviewStatus.empty => 'Nenhum progresso encontrado. Use a mesma cópia do EPUB e a identificação por conteúdo no leitor.',
      KoSyncPreviewStatus.account =>
        'O KOSync não aceitou o login. Confira a conexão nos ajustes.',
      KoSyncPreviewStatus.incompatible =>
        'O servidor não devolveu um progresso compatível para este EPUB.',
      KoSyncPreviewStatus.unavailable =>
        'Não foi possível consultar o KOSync agora.',
    };
    setState(() => _notice = message);
  });

  Future<void> _remove() => _run(() async {
    final bookId = widget.bookId;
    final storageKey = await EpubShelf.key(bookId, fresh: true);
    if (!mounted ||
        !await _confirm(
          'Remover ebook?',
          'A obra continua na estante. Só a cópia local do arquivo e a posição neste arquivo serão removidas.',
          'Remover',
        )) {
      return;
    }
    if (!mounted || await EpubShelf.key(bookId, fresh: true) != storageKey) {
      return;
    }
    await EpubShelf.store.delete(storageKey);
    EpubShelf.revision.value++;
  });

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<({bool hasFile, int? pages, bool isHtml, bool isEpub})>(
        future: _available,
        builder: (context, snapshot) {
          final hasFile =
              snapshot.connectionState == ConnectionState.done &&
              snapshot.data?.hasFile == true;
          final pages = hasFile ? snapshot.data?.pages : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_archiveOnly && widget.saved && !widget.fanfic)
                Text(
                  !_archiveDownloadSupported
                      ? 'Fora do Android, abra a edição no Internet Archive e anexe manualmente um EPUB aberto.'
                      : 'Não foi encontrado um EPUB com acesso aberto confirmado. Consulte a edição oficial.',
                ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (hasFile)
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _read,
                      icon: const Icon(Icons.menu_book_rounded),
                      label: const Text('Ler ebook'),
                    ),
                  OutlinedButton.icon(
                    onPressed:
                        _busy || (!widget.saved && widget.ensureSaved == null)
                        ? null
                        : () => _choose(replacing: hasFile),
                    icon: const Icon(Icons.attach_file_rounded),
                    label: Text(hasFile ? 'Trocar ebook' : 'Anexar ebook'),
                  ),
                  if (widget.saved && !widget.fanfic)
                    TextButton.icon(
                      onPressed: _busy ? null : _fromArchive,
                      icon: const Icon(Icons.local_library_outlined),
                      label: const Text('Internet Archive'),
                    ),
                  if (widget.saved && !widget.fanfic && _archiveLink != null)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              await launchUrl(
                                _archiveLink!,
                                mode: LaunchMode.externalApplication,
                              );
                            }),
                      child: const Text('Abrir edição oficial'),
                    ),
                  if (hasFile && snapshot.data?.isEpub == true)
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _lookupKoSync,
                      icon: const Icon(Icons.sync_rounded),
                      label: const Text('Buscar progresso no KOSync'),
                    ),
                  if (hasFile && widget.fanfic && _ao3Link != null)
                    FutureBuilder<Uri?>(
                      future: _ao3Link,
                      builder: (context, snapshot) {
                        final url =
                            snapshot.connectionState == ConnectionState.done
                            ? snapshot.data
                            : null;
                        return url == null
                            ? const SizedBox.shrink()
                            : TextButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => _run(() async {
                                        if (!await launchUrl(
                                          url,
                                          mode: LaunchMode.externalApplication,
                                        )) {
                                          throw const FormatException(
                                            'Não foi possível abrir o AO3.',
                                          );
                                        }
                                      }),
                                icon: const Icon(Icons.open_in_new_rounded),
                                label: const Text('Abrir no AO3'),
                              );
                      },
                    ),
                  if (hasFile)
                    IconButton(
                      tooltip: 'Remover ebook deste dispositivo',
                      onPressed: _busy ? null : _remove,
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                ],
              ),
              if (hasFile && snapshot.data?.isEpub == true)
                Text(
                  pages == null
                      ? 'EPUB sem páginas numeradas fixas.'
                      : 'EPUB: $pages páginas numeradas.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (_busy) const LinearProgressIndicator(),
              Text(
                _notice ??
                    'Arquivo só neste dispositivo. Não entra no backup Miau.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          );
        },
      );
}

class EpubReadingPage extends StatefulWidget {
  const EpubReadingPage({
    super.key,
    required this.title,
    required this.book,
    required this.initialLocation,
    required this.onChange,
    this.onBackground,
    this.volumePreferenceKey,
    this.volumeOwnerRevision,
  });

  final String title;
  final LocalEpub book;
  final String? volumePreferenceKey;
  final int? volumeOwnerRevision;
  final String? initialLocation;
  final Future<void> Function(String location, int? percent) onChange;
  final Future<void> Function()? onBackground;

  @override
  State<EpubReadingPage> createState() => _EpubReadingPageState();
}

class _EpubPage {
  const _EpubPage(this.chapter, this.text, [this.parts = const []]);
  final int chapter;
  final String text;
  final List<(String, LocalEpubBlock, Map<String, Object>)> parts;
}

List<_EpubPage> _paginate(LocalEpub book) {
  final pages = <_EpubPage>[];
  const target = 2000;
  for (final (index, chapter) in book.chapters.indexed) {
    var buffer = StringBuffer();
    var parts = <(String, LocalEpubBlock, Map<String, Object>)>[];
    void flush() {
      if (buffer.isNotEmpty) {
        pages.add(_EpubPage(index, buffer.toString().trim(), parts));
      }
      buffer = StringBuffer();
      parts = [];
    }

    void append(String text, LocalEpubBlock style, Map<String, Object> css) {
      if (text.isEmpty) return;
      if (buffer.length + text.length + 2 > target) flush();
      if (buffer.isNotEmpty) buffer.write('\n\n');
      buffer.write(text);
      parts.add((text, style, css));
    }

    for (final (paragraphIndex, paragraph) in chapter.paragraphs.indexed) {
      final runes = paragraph.runes.toList(growable: false);
      for (var offset = 0; offset < runes.length;) {
        var end = (offset + target).clamp(0, runes.length);
        if (end < runes.length) {
          var space = end;
          while (space > end - 80 && runes[space] != 32) {
            space--;
          }
          if (space > end - 80) end = space + 1;
        }
        append(
          String.fromCharCodes(runes.getRange(offset, end)),
          chapter.blocks[paragraphIndex],
          chapter.css[paragraphIndex],
        );
        offset = end;
      }
    }
    flush();
  }
  return pages.isEmpty ? [const _EpubPage(0, '')] : pages;
}

class _EpubReadingPageState extends State<EpubReadingPage>
    with WidgetsBindingObserver {
  late final List<_EpubPage> _pages = _paginate(widget.book);
  late int _page = _start();
  late final PageController _controller = PageController(initialPage: _page);
  int? _indexTarget;
  static const _appearanceKey = 'epub_reader_appearance_v1';
  double _font = 18;
  double _spacing = 1.65;
  String _appearance = 'app';
  bool _bookStyle = true;
  bool _fileColors = true;
  bool _spacingOverride = false;
  String _family = 'auto';
  bool _appearanceTouched = false;
  bool _edgeTurns = true;
  final _selectedSections = <int>{};

  void _selectionChanged(int section, bool selected) {
    if (!mounted) return;
    if (selected) {
      _selectedSections.add(section);
    } else {
      _selectedSections.remove(section);
    }
  }

  Future<void> _loadAppearance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_appearanceKey);
      if (!mounted || _appearanceTouched || raw == null) return;
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic>) return;
      setState(() {
        final appearance = value['appearance'];
        if (appearance is String &&
            const ['app', 'light', 'dark', 'sepia'].contains(appearance)) {
          _appearance = appearance;
        }
        final font = value['font'];
        final spacing = value['spacing'];
        if (font is num) _font = font.toDouble().clamp(14.0, 34.0).toDouble();
        if (spacing is num) {
          _spacing = spacing.toDouble().clamp(1.2, 2.2).toDouble();
        }
        _bookStyle = value['bookStyle'] != false;
        _fileColors = value['fileColors'] != false;
        _edgeTurns = value['edgeTurns'] != false;
        _spacingOverride =
            value['spacingOverride'] == true ||
            (value['spacingOverride'] == null && _spacing != 1.65);
        final family = value['family'];
        if (family is String &&
            const {
              'auto',
              'serif',
              'sans-serif',
              'monospace',
            }.contains(family)) {
          _family = family;
        }
      });
    } catch (_) {
      // A broken local preference must not prevent reading.
    }
  }

  Future<void> _saveAppearance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      await prefs.setString(
        _appearanceKey,
        jsonEncode({
          'appearance': _appearance,
          'font': _font,
          'spacing': _spacing,
          'bookStyle': _bookStyle,
          'fileColors': _fileColors,
          'edgeTurns': _edgeTurns,
          'spacingOverride': _spacingOverride,
          'family': _family,
        }),
      );
    } catch (_) {
      // Reading continues with the current session's appearance.
    }
  }

  void _editAppearance(VoidCallback edit) {
    _appearanceTouched = true;
    setState(edit);
    unawaited(_saveAppearance());
  }

  Future<void> _chooseAppearance() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        void change(VoidCallback edit) {
          if (!mounted) return;
          _editAppearance(edit);
          refresh(() {});
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Aparência da leitura',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                DropdownButton<String>(
                  isExpanded: true,
                  value: _appearance,
                  items: const [
                    DropdownMenuItem(value: 'app', child: Text('Igual ao app')),
                    DropdownMenuItem(value: 'light', child: Text('Claro')),
                    DropdownMenuItem(value: 'dark', child: Text('Escuro')),
                    DropdownMenuItem(value: 'sepia', child: Text('Sépia')),
                  ],
                  onChanged: (value) {
                    if (value != null) change(() => _appearance = value);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Estilo do livro'),
                  subtitle: const Text(
                    'Usa a formatação compatível do arquivo. Desative para ler no estilo do app.',
                  ),
                  value: _bookStyle,
                  onChanged: (value) => change(() => _bookStyle = value),
                ),
                if (_bookStyle)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Cores do arquivo'),
                    subtitle: const Text(
                      'Disponíveis no modo claro quando o contraste é suficiente.',
                    ),
                    value: _fileColors,
                    onChanged: (value) => change(() => _fileColors = value),
                  ),
                DropdownButton<String>(
                  isExpanded: true,
                  value: _family,
                  items: const [
                    DropdownMenuItem(
                      value: 'auto',
                      child: Text('Fonte automática'),
                    ),
                    DropdownMenuItem(value: 'serif', child: Text('Com serifa')),
                    DropdownMenuItem(
                      value: 'sans-serif',
                      child: Text('Sem serifa'),
                    ),
                    DropdownMenuItem(
                      value: 'monospace',
                      child: Text('Monoespaçada'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) change(() => _family = value);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Virar trecho tocando nas laterais'),
                  subtitle: const Text(
                    'Toque na margem esquerda para voltar ou na direita para avançar.',
                  ),
                  value: _edgeTurns,
                  onChanged: (value) => change(() => _edgeTurns = value),
                ),
                Text('Tamanho do texto: ${_font.round()}'),
                Slider(
                  value: _font,
                  min: 14,
                  max: 34,
                  divisions: 10,
                  onChanged: (value) => change(() => _font = value),
                ),
                Text('Espaçamento: ${_spacing.toStringAsFixed(2)}'),
                Slider(
                  value: _spacing,
                  min: 1.2,
                  max: 2.2,
                  divisions: 20,
                  onChanged: (value) => change(() {
                    _spacing = value;
                    _spacingOverride = true;
                  }),
                ),
                if (_spacingOverride)
                  TextButton(
                    onPressed: () => change(() {
                      _spacing = 1.65;
                      _spacingOverride = false;
                    }),
                    child: const Text('Restaurar espaçamento automático'),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );
  bool _saving = false;
  bool _saveError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadAppearance());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final checkpoint = widget.onBackground;
    if (checkpoint == null ||
        (state != AppLifecycleState.hidden &&
            state != AppLifecycleState.paused)) {
      return;
    }
    unawaited(checkpoint().catchError((Object _) {}));
  }

  int _start() {
    final value = widget.initialLocation ?? '';
    final match = RegExp(r'^epub-v1:([0-9]{1,8})$').firstMatch(value);
    return (int.tryParse(match?.group(1) ?? '') ?? 0).clamp(
      0,
      _pages.length - 1,
    );
  }

  Future<void> _write(int? percent) async {
    if (!mounted) return;
    setState(() {
      _saving = true;
      _saveError = false;
    });
    try {
      await widget.onChange('epub-v1:$_page', percent);
    } catch (_) {
      if (mounted) setState(() => _saveError = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _changed(int index) {
    if (index == _page) return;
    final fromIndex = index == _indexTarget;
    _indexTarget = null;
    _selectedSections.clear();
    setState(() => _page = index);
    // Opening a page is not the same as reading it. Record completed pages;
    // 100% requires the explicit Finish button.
    unawaited(_write(fromIndex ? null : (100 * index ~/ _pages.length)));
  }

  void _go(int index) {
    if (index < 0 || index >= _pages.length || index == _page) return;
    _controller.jumpToPage(index);
  }

  Future<void> _chooseChapter() async {
    final first = <int, int>{};
    for (final (index, page) in _pages.indexed) {
      first.putIfAbsent(page.chapter, () => index);
    }
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          children: [
            const ListTile(title: Text('Capítulos')),
            for (final chapter in first.entries)
              ListTile(
                title: Text(widget.book.chapters[chapter.key].title),
                onTap: () => Navigator.pop(context, chapter.value),
              ),
          ],
        ),
      ),
    );
    if (!mounted || chosen == null || chosen == _page) return;
    _indexTarget = chosen;
    _go(chosen);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = Theme.of(context);
    final palette = switch (_appearance) {
      'dark' => (
        Brightness.dark,
        const Color(0xFF151419),
        const Color(0xFFF3EEF5),
      ),
      'light' => (
        Brightness.light,
        const Color(0xFFFFFBFE),
        const Color(0xFF241A22),
      ),
      'sepia' => (
        Brightness.light,
        const Color(0xFFF5E8CB),
        const Color(0xFF392B21),
      ),
      _ => null,
    };
    if (palette == null) return _reader(context);
    final (brightness, surface, foreground) = palette;
    final theme = ThemeData(
      useMaterial3: current.useMaterial3,
      colorScheme: ColorScheme.fromSeed(
        seedColor: current.colorScheme.primary,
        brightness: brightness,
      ).copyWith(surface: surface, onSurface: foreground),
      scaffoldBackgroundColor: surface,
    );
    return Theme(
      data: theme,
      child: Builder(builder: _reader),
    );
  }

  Widget _pageText(BuildContext context, int index) {
    final page = _pages[index];
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyLarge?.copyWith(
      fontSize: _font,
      height: _spacing,
      fontFamily: _family == 'auto' ? null : _family,
    );
    if (!_bookStyle || page.parts.isEmpty) {
      return SelectableText(
        page.text,
        style: style,
        onSelectionChanged: (selection, _) => _selectionChanged(
          index,
          selection.isValid && !selection.isCollapsed,
        ),
      );
    }
    final allowColors =
        _fileColors &&
        theme.brightness == Brightness.light &&
        _appearance != 'sepia' &&
        !MediaQuery.highContrastOf(context);
    return SelectionArea(
      onSelectionChanged: (selection) =>
          _selectionChanged(index, selection?.plainText.isNotEmpty == true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (text, role, css) in page.parts)
            _styledBlock(
              text,
              role,
              css,
              style,
              theme.colorScheme,
              allowColors,
            ),
        ],
      ),
    );
  }

  Widget _styledBlock(
    String text,
    LocalEpubBlock role,
    Map<String, Object> css,
    TextStyle? style,
    ColorScheme scheme,
    bool allowColors,
  ) {
    final ink = css['color'] as int?;
    final paper = css['background-color'] as int?;
    final baseInk = style?.color ?? scheme.onSurface;
    final candidateInk = ink == null ? baseInk : Color(ink);
    final candidatePaper = paper == null ? scheme.surface : Color(paper);
    final honorsColor =
        allowColors &&
        (ink != null || paper != null) &&
        _readable(candidateInk, candidatePaper);
    final alignment = switch (css['text-align']) {
      'left' => TextAlign.left,
      'right' => TextAlign.right,
      'center' => TextAlign.center,
      'justify' => TextAlign.justify,
      'end' => TextAlign.end,
      _ => TextAlign.start,
    };
    final indent = (css['text-indent'] as num?)?.toDouble() ?? 0;
    final textStyle = style?.copyWith(
      color: honorsColor ? candidateInk : null,
      fontSize: role == LocalEpubBlock.heading ? _font * 1.25 : _font,
      fontWeight: role == LocalEpubBlock.heading ? FontWeight.bold : null,
      fontStyle: role == LocalEpubBlock.quotation ? FontStyle.italic : null,
      fontFamily: _family == 'auto'
          ? (css['font-family'] as String?) ??
                (role == LocalEpubBlock.verse ? 'monospace' : null)
          : _family,
      height: _spacingOverride
          ? _spacing
          : (css['line-height'] as num?)?.toDouble() ?? _spacing,
    );
    double margin(String edge, [double fallback = 0]) =>
        (css['margin-$edge'] as num?)?.toDouble() ?? fallback;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        margin('left') + indent,
        margin('top'),
        margin('right'),
        margin('bottom', _font * 0.8),
      ),
      child: ColoredBox(
        color: honorsColor && paper != null
            ? candidatePaper
            : Colors.transparent,
        child: Text(
          role == LocalEpubBlock.listItem ? '• $text' : text,
          style: textStyle,
          textAlign: alignment,
        ),
      ),
    );
  }

  static bool _readable(Color ink, Color paper) {
    final a = ink.computeLuminance();
    final b = paper.computeLuminance();
    return (a >= b ? (a + 0.05) / (b + 0.05) : (b + 0.05) / (a + 0.05)) >= 4.5;
  }

  Widget _reader(BuildContext context) => ReaderVolumeKeys(
    preferenceKey: widget.volumePreferenceKey,
    ownerRevision: widget.volumeOwnerRevision,
    onTurn: (delta) {
      if (_controller.hasClients) _go(_page + delta);
    },
    builder: _readerScaffold,
  );

  Widget _withEdgeTurns(BuildContext context, Widget pages) {
    if (!_edgeTurns) return pages;
    final system = MediaQuery.systemGestureInsetsOf(context);
    final insets = MediaQuery.viewPaddingOf(context);
    final safeLeft = system.left > insets.left ? system.left : insets.left;
    final safeRight = system.right > insets.right ? system.right : insets.right;
    Widget target(int delta, String side) {
      final destination = _page + delta;
      final canTurn = destination >= 0 && destination < _pages.length;
      // Record selection state before tapping outside text can clear it.
      var allowedOnDown = false;
      return GestureDetector(
        key: ValueKey('epub-turn-$side'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true, // The accessible footer is unchanged.
        onTapDown: canTurn
            ? (_) => allowedOnDown = !_selectedSections.contains(_page)
            : null,
        onTapCancel: () => allowedOnDown = false,
        onTap: canTurn
            ? () {
                if (allowedOnDown &&
                    !_selectedSections.contains(_page) &&
                    ModalRoute.of(context)?.isCurrent == true &&
                    _controller.hasClients) {
                  _go(destination);
                }
              }
            : null,
        child: const SizedBox(width: 18),
      );
    }

    // No gesture layer hangs over text. Native back-gesture margins and both
    // scroll views remain independent of these narrow tap targets.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < safeLeft + safeRight + 220) return pages;
        return Padding(
          padding: EdgeInsets.only(left: safeLeft, right: safeRight),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            textDirection: TextDirection.ltr,
            children: [
              target(-1, 'left'),
              Expanded(child: pages),
              target(1, 'right'),
            ],
          ),
        );
      },
    );
  }

  Widget _readerScaffold(BuildContext context, Widget? volumeSettings) {
    final end = _page == _pages.length - 1;
    final chapterIndex = _pages[_page].chapter;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          ?volumeSettings,
          IconButton(
            tooltip: 'Aparência da leitura',
            onPressed: _chooseAppearance,
            icon: const Icon(Icons.text_format_rounded),
          ),
          IconButton(
            tooltip: 'Capítulos',
            onPressed: _chooseChapter,
            icon: const Icon(Icons.format_list_numbered_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_saving) const LinearProgressIndicator(minHeight: 2),
          if (_saveError)
            const Text('Não foi possível salvar a posição neste dispositivo.'),
          if (widget.book.chapters.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                widget.book.chapters[chapterIndex].title,
                style: theme.textTheme.titleSmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          Expanded(
            child: _withEdgeTurns(
              context,
              PageView.builder(
                controller: _controller,
                itemCount: _pages.length,
                onPageChanged: _changed,
                itemBuilder: (context, index) => SingleChildScrollView(
                  key: PageStorageKey('epub-text-$index'),
                  padding: EdgeInsets.fromLTRB(
                    _edgeTurns ? 2 : 18,
                    8,
                    _edgeTurns ? 2 : 18,
                    32,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: _pageText(context, index),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Página anterior',
                    onPressed: _page == 0 ? null : () => _go(_page - 1),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Text(
                      'Trecho ${_page + 1} de ${_pages.length}',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  if (end)
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () async {
                              await _write(100);
                              if (context.mounted && !_saveError) {
                                Navigator.pop(context);
                              }
                            },
                      child: const Text('Concluir leitura'),
                    )
                  else
                    IconButton(
                      tooltip: 'Próxima página',
                      onPressed: () => _go(_page + 1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

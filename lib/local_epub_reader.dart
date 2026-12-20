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
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';
import 'local_epub.dart';
import 'local_epub_store.dart';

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
      final bytes = await store.readCover(storageKey);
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

  // Older attachments did not store derived navigation metadata. Inspect them
  // in an isolate only on their details page, never while building the shelf.
  static Future<({bool hasFile, int? pages, bool isHtml})> pagination(
    String bookId,
  ) async {
    var hasFile = false;
    var isHtml = false;
    try {
      final storageKey = await key(bookId);
      final info = await store.pagination(storageKey);
      if (info == null) return (hasFile: false, pages: null, isHtml: false);
      hasFile = true;
      isHtml = LocalEpub.isHtmlFilename(info.filename);
      if (isHtml) return (hasFile: true, pages: null, isHtml: true);
      final recorded = info.numberedPages;
      if (recorded != null) {
        return (
          hasFile: true,
          pages: recorded > 0 ? recorded : null,
          isHtml: false,
        );
      }
      final saved = await store.read(storageKey);
      if (saved == null) return (hasFile: false, pages: null, isHtml: false);
      final epub = await compute(LocalEpub.parse, saved.bytes);
      return (hasFile: true, pages: epub.numberedPages, isHtml: false);
    } catch (_) {
      return (hasFile: hasFile, pages: null, isHtml: isHtml);
    }
  }

  static Future<EpubReadOutcome?> open(
    BuildContext context, {
    required String bookId,
    required String title,
    Future<void> Function(int percent)? onCheckpoint,
  }) async {
    final storageKey = await key(bookId, fresh: true);
    final saved = await store.read(storageKey);
    if (saved == null ||
        !context.mounted ||
        await key(bookId, fresh: true) != storageKey) {
      return null;
    }
    final epub = await compute(LocalEpub.parseAttachment, (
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

    if (!context.mounted) return null;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => EpubReadingPage(
          title: title,
          book: epub,
          initialLocation: saved.location,
          onBackground: checkpoint,
          onChange: (location, percent) {
            pending = pending.catchError((Object _) {}).then((_) async {
              if (await key(bookId, fresh: true) != storageKey) return;
              await store.updateLocation(storageKey, location);
              if (percent != null) outcome = EpubReadOutcome(percent);
            });
            return pending;
          },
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
                  semanticLabel: 'Capa do EPUB',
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

Future<Uint8List?> _bookCoverPreview(Uint8List original) async {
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
    this.onRead,
  });

  final String bookId;
  final String title;
  final bool saved;
  final Future<bool> Function()? ensureSaved;
  final Future<void> Function(int percent)? onRead;

  @override
  State<EpubDetailsActions> createState() => _EpubDetailsActionsState();
}

class _EpubDetailsActionsState extends State<EpubDetailsActions> {
  late Future<({bool hasFile, int? pages, bool isHtml})> _available =
      EpubShelf.pagination(widget.bookId);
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
      setState(() => _available = EpubShelf.pagination(widget.bookId));
    }
  }

  @override
  void didUpdateWidget(EpubDetailsActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bookId != widget.bookId) {
      _available = EpubShelf.pagination(widget.bookId);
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
      allowedExtensions: const ['epub', 'html', 'htm'],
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
        : 'Escolha um EPUB de até 32 MiB.';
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
    final document = await compute(LocalEpub.parseAttachment, (
      source.name,
      bytes,
    ));
    if (!mounted || widget.bookId != bookId) return;
    Uint8List? chosenCover;
    if (!isHtml) {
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
      numberedPages: document.numberedPages ?? 0,
      cover: chosenCover,
    );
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
      FutureBuilder<({bool hasFile, int? pages, bool isHtml})>(
        future: _available,
        builder: (context, snapshot) {
          final hasFile =
              snapshot.connectionState == ConnectionState.done &&
              snapshot.data?.hasFile == true;
          final pages = hasFile ? snapshot.data?.pages : null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
                  if (hasFile)
                    IconButton(
                      tooltip: 'Remover ebook deste dispositivo',
                      onPressed: _busy ? null : _remove,
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                ],
              ),
              if (hasFile && snapshot.data?.isHtml == false)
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
  });

  final String title;
  final LocalEpub book;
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
  final List<(String, LocalEpubBlock)> parts;
}

List<_EpubPage> _paginate(LocalEpub book) {
  final pages = <_EpubPage>[];
  const target = 2000;
  for (final (index, chapter) in book.chapters.indexed) {
    var buffer = StringBuffer();
    var parts = <(String, LocalEpubBlock)>[];
    void flush() {
      if (buffer.isNotEmpty) {
        pages.add(_EpubPage(index, buffer.toString().trim(), parts));
      }
      buffer = StringBuffer();
      parts = [];
    }

    void append(String text, LocalEpubBlock style) {
      if (text.isEmpty) return;
      if (buffer.length + text.length + 2 > target) flush();
      if (buffer.isNotEmpty) buffer.write('\n\n');
      buffer.write(text);
      parts.add((text, style));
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
  bool _appearanceTouched = false;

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
                    'Destaca títulos, citações, listas e blocos pré-formatados.',
                  ),
                  value: _bookStyle,
                  onChanged: (value) => change(() => _bookStyle = value),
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
                  onChanged: (value) => change(() => _spacing = value),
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

  Widget _pageText(BuildContext context, _EpubPage page) {
    final style = Theme.of(
      context,
    ).textTheme.bodyLarge?.copyWith(fontSize: _font, height: _spacing);
    if (!_bookStyle || page.parts.isEmpty) {
      return SelectableText(page.text, style: style);
    }
    return SelectableText.rich(
      TextSpan(
        children: [
          for (final (index, part) in page.parts.indexed)
            TextSpan(
              text:
                  '${index == 0 ? '' : '\n\n'}${part.$2 == LocalEpubBlock.listItem ? '• ' : ''}${part.$1}',
              style: switch (part.$2) {
                LocalEpubBlock.heading => TextStyle(
                  fontSize: _font * 1.25,
                  fontWeight: FontWeight.bold,
                ),
                LocalEpubBlock.quotation => const TextStyle(
                  fontStyle: FontStyle.italic,
                ),
                LocalEpubBlock.verse => const TextStyle(
                  fontFamily: 'monospace',
                ),
                _ => null,
              },
            ),
        ],
      ),
      style: style,
    );
  }

  Widget _reader(BuildContext context) {
    final end = _page == _pages.length - 1;
    final chapterIndex = _pages[_page].chapter;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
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
            child: PageView.builder(
              controller: _controller,
              itemCount: _pages.length,
              onPageChanged: _changed,
              itemBuilder: (context, index) => SingleChildScrollView(
                key: PageStorageKey('epub-text-$index'),
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: _pageText(context, _pages[index]),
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

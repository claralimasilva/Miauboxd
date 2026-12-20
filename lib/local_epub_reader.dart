// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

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

  static Future<bool> contains(String bookId) async {
    try {
      return await store.contains(await key(bookId));
    } catch (_) {
      return false;
    }
  }

  // Older attachments did not store derived navigation metadata. Inspect them
  // in an isolate only on their details page, never while building the shelf.
  static Future<({bool hasFile, int? pages})> pagination(String bookId) async {
    var hasFile = false;
    try {
      final storageKey = await key(bookId);
      final info = await store.pagination(storageKey);
      if (info == null) return (hasFile: false, pages: null);
      hasFile = true;
      final recorded = info.numberedPages;
      if (recorded != null) {
        return (hasFile: true, pages: recorded > 0 ? recorded : null);
      }
      final saved = await store.read(storageKey);
      if (saved == null) return (hasFile: false, pages: null);
      final epub = await compute(LocalEpub.parse, saved.bytes);
      return (hasFile: true, pages: epub.numberedPages);
    } catch (_) {
      return (hasFile: hasFile, pages: null);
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
    final epub = await compute(LocalEpub.parse, saved.bytes);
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
      widget.child,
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
              message: 'Tem EPUB neste dispositivo',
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
  late Future<({bool hasFile, int? pages})> _available = EpubShelf.pagination(
    widget.bookId,
  );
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
          () => _notice = 'Não foi possível acessar o EPUB neste aparelho.',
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
          'Trocar EPUB?',
          'A posição salva neste arquivo volta ao início.',
          'Trocar',
        )) {
      return;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['epub'],
      withData: false,
      withReadStream: true,
    );
    final source = result?.files.single;
    if (source == null || !mounted) return;
    if (source.size <= 0 || source.size > LocalEpubStore.maxFileBytes) {
      throw const FormatException('Escolha um EPUB de até 32 MB.');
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
      if (data.length + chunk.length > LocalEpubStore.maxFileBytes) {
        throw const FormatException('O EPUB deve ter até 32 MB.');
      }
      data.add(chunk);
    }
    final bytes = data.takeBytes();
    final document = await compute(LocalEpub.parse, bytes);
    if (!mounted || widget.bookId != bookId) return;
    if (!widget.saved && !(await widget.ensureSaved?.call() ?? false)) return;
    if (!mounted || await EpubShelf.key(bookId, fresh: true) != storageKey) {
      return;
    }
    await EpubShelf.store.save(
      storageKey,
      bytes,
      filename: source.name,
      numberedPages: document.numberedPages ?? 0,
    );
    EpubShelf.revision.value++;
  });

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
          'Remover EPUB?',
          'A obra continua na estante. Só a cópia local do EPUB e a posição neste arquivo serão removidas.',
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
      FutureBuilder<({bool hasFile, int? pages})>(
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
                      label: const Text('Ler EPUB'),
                    ),
                  OutlinedButton.icon(
                    onPressed:
                        _busy || (!widget.saved && widget.ensureSaved == null)
                        ? null
                        : () => _choose(replacing: hasFile),
                    icon: const Icon(Icons.attach_file_rounded),
                    label: Text(hasFile ? 'Trocar EPUB' : 'Anexar EPUB'),
                  ),
                  if (hasFile)
                    IconButton(
                      tooltip: 'Remover EPUB deste dispositivo',
                      onPressed: _busy ? null : _remove,
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                ],
              ),
              if (hasFile)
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
  const _EpubPage(this.chapter, this.text);
  final int chapter;
  final String text;
}

List<_EpubPage> _paginate(LocalEpub book) {
  final pages = <_EpubPage>[];
  const target = 2000;
  for (final (index, chapter) in book.chapters.indexed) {
    var buffer = StringBuffer();
    void flush() {
      if (buffer.isNotEmpty) {
        pages.add(_EpubPage(index, buffer.toString().trim()));
      }
      buffer = StringBuffer();
    }

    void append(String text) {
      if (text.isEmpty) return;
      if (buffer.length + text.length + 2 > target) flush();
      if (buffer.isNotEmpty) buffer.write('\n\n');
      buffer.write(text);
    }

    for (final paragraph in chapter.paragraphs) {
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
        append(String.fromCharCodes(runes.getRange(offset, end)));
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
  double _font = 18;
  bool _saving = false;
  bool _saveError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    final end = _page == _pages.length - 1;
    final chapterIndex = _pages[_page].chapter;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Diminuir texto',
            onPressed: _font <= 14 ? null : () => setState(() => _font -= 2),
            icon: const Icon(Icons.remove_circle_outline_rounded),
          ),
          IconButton(
            tooltip: 'Aumentar texto',
            onPressed: _font >= 34 ? null : () => setState(() => _font += 2),
            icon: const Icon(Icons.add_circle_outline_rounded),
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
                      child: SelectableText(
                        _pages[index].text,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontSize: _font,
                          height: 1.65,
                        ),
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

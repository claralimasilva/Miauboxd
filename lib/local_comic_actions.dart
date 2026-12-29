import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'local_comic_attachment.dart';
import 'local_comic_reader.dart';
import 'local_comic_store.dart';
import 'miau_spacing.dart';

class LocalComicActions extends StatefulWidget {
  const LocalComicActions({
    super.key,
    required this.store,
    required this.changes,
    required this.contextCurrent,
    required this.scope,
    required this.authorize,
    required this.prepare,
    this.picker,
  });

  final LocalComicStore store;
  final Listenable changes;
  final bool Function() contextCurrent;
  final ComicAttachmentScope? Function() scope;
  final Future<bool> Function() authorize;
  final Future<ComicAttachmentScope?> Function() prepare;
  final ComicChapterFilePicker? picker;

  @override
  State<LocalComicActions> createState() => _LocalComicActionsState();
}

class _LocalComicActionsState extends State<LocalComicActions> {
  List<StoredComicChapter> _chapters = [];
  bool _authorizing = true;
  bool _authorized = false;
  bool _unavailable = false;
  bool _failed = false;
  bool _busy = false;
  bool _importing = false;

  bool get _current => mounted && !_unavailable && widget.contextCurrent();

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_contextChanged);
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(LocalComicActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.changes != widget.changes) {
      oldWidget.changes.removeListener(_contextChanged);
      widget.changes.addListener(_contextChanged);
    }
    _contextChanged();
  }

  void _contextChanged() {
    if (!_unavailable && !widget.contextCurrent()) {
      _unavailable = true;
      _chapters = [];
      scheduleMicrotask(() {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    widget.changes.removeListener(_contextChanged);
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final allowed = await widget.authorize();
      if (!_current) return;
      final scope = widget.scope();
      final chapters = allowed && scope != null
          ? await widget.store.chapters(scope)
          : <StoredComicChapter>[];
      if (!_current) return;
      setState(() {
        _authorized = allowed;
        _chapters = chapters;
        _failed = false;
      });
    } catch (_) {
      if (_current) setState(() => _failed = true);
    } finally {
      if (_current) setState(() => _authorizing = false);
    }
  }

  Future<void> _import({StoredComicChapter? replacing}) async {
    if (!_current || !_authorized || _busy) return;
    setState(() => _busy = true);
    try {
      final label = replacing?.title ?? await _askTitle();
      if (label == null || !_current) return;
      setState(() => _importing = true);
      var scope = widget.scope();
      var picker = widget.picker;
      if (scope == null) {
        final selected = await (picker ?? pickComicChapterFile)();
        if (selected == null || !_current) return;
        scope = await widget.prepare();
        picker = () async => selected;
      }
      if (!_current || scope == null) {
        if (_current) _message('A obra mudou. Abra a ficha novamente.');
        return;
      }
      final saved = await widget.store.pickAndSave(
        scope,
        title: label,
        current: () => _current && widget.scope() == scope,
        replacing: replacing,
        picker: picker,
      );
      if (!saved || !_current) return;
      await _refresh();
      if (_current) _message('Capítulo salvo neste dispositivo.');
    } on FormatException catch (error) {
      if (_current) _message(error.message);
    } catch (_) {
      if (_current) _message('Não foi possível salvar o capítulo.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _importing = false;
        });
      }
    }
  }

  Future<String?> _askTitle() async {
    var label = '';
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Importar capítulo'),
          content: TextField(
            autofocus: true,
            maxLength: 80,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Nome do capítulo',
              hintText: 'Capítulo 12',
            ),
            onChanged: (value) => setDialogState(() => label = value.trim()),
            onSubmitted: (_) {
              if (label.isNotEmpty) Navigator.of(context).pop(label);
            },
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: label.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(label),
              child: const Text('Escolher ZIP ou CBZ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseChapter() async {
    if (!_current || _busy) return;
    final action =
        await showDialog<({StoredComicChapter chapter, bool replace})>(
          context: context,
          builder: (dialogContext) => SimpleDialog(
            title: const Text('Capítulos neste dispositivo'),
            children: [
              for (final chapter in _chapters)
                ListTile(
                  title: Text(chapter.title),
                  subtitle: Text(
                    chapter.pages == 1
                        ? '1 página'
                        : '${chapter.pages} páginas',
                  ),
                  onTap: () =>
                      Navigator.of(dialogContext)
                          .pop((chapter: chapter, replace: false)),
                  trailing: PopupMenuButton<bool>(
                    tooltip: 'Opções do capítulo',
                    onSelected: (_) =>
                        Navigator.of(dialogContext)
                            .pop((chapter: chapter, replace: true)),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: true,
                        child: Text('Substituir arquivo'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
    if (!mounted || action == null || !_current) return;
    if (action.replace) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Substituir arquivo?'),
          content: const Text(
            'A posição de leitura deste capítulo será reiniciada.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Escolher arquivo'),
            ),
          ],
        ),
      );
      if (confirmed == true && _current) {
        await _import(replacing: action.chapter);
      }
    } else {
      await _read(action.chapter);
    }
  }

  Future<void> _read(StoredComicChapter chapter) async {
    final scope = widget.scope();
    if (scope == null || _busy) return;
    setState(() => _busy = true);
    try {
      await openStoredComicReader(
        context,
        store: widget.store,
        scope: scope,
        chapter: chapter,
        changes: widget.changes,
        current: () => _current && widget.scope() == scope,
      );
    } catch (_) {
      if (_current) _message('Não foi possível abrir o capítulo salvo.');
    } finally {
      if (_current) {
        setState(() => _busy = false);
        await _refresh();
      }
    }
  }

  void _message(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    if (_unavailable || (_authorizing && !_failed)) {
      return const SizedBox.shrink();
    }
    if (_failed) {
      return TextButton.icon(
        onPressed: _busy ? null : _refresh,
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Recarregar capítulos locais'),
      );
    }
    if (!_authorized) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: MiauSpacing.buttonGap,
      runSpacing: MiauSpacing.buttonGap,
      children: [
        if (_chapters.isNotEmpty)
          FilledButton.icon(
            onPressed: _busy ? null : _chooseChapter,
            icon: const Icon(Icons.chrome_reader_mode_outlined),
            label: const Text('Ler capítulos'),
          ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _import,
          icon: _importing
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.upload_file_outlined),
          label: Text(
            _importing ? 'Importando capítulo…' : 'Importar capítulo',
          ),
        ),
      ],
    );
  }
}

Future<void> openStoredComicReader(
  BuildContext context, {
  required LocalComicStore store,
  required ComicAttachmentScope scope,
  required StoredComicChapter chapter,
  required Listenable changes,
  required bool Function() current,
  void Function(ComicPageMemoryCache)? onCache,
}) async {
  final source = await store.openChapter(scope, chapter, current: current);
  if (!context.mounted || !current()) return;
  if (source == null || store.replaced.value == chapter.token) {
    throw const FormatException('O capítulo mudou. Abra a lista novamente.');
  }
  final navigator = Navigator.of(context);
  final cache = ComicPageMemoryCache(source: source);
  final route = MaterialPageRoute<void>(
    builder: (_) => ComicChapterReadingPage(
      source: source,
      cache: cache,
      markerStore: source,
      onMarkerFlushed: source.release,
    ),
  );
  void invalidate() {
    if (current() && store.replaced.value != chapter.token) return;
    source.revoke();
    cache.invalidate();
    scheduleMicrotask(() {
      if (navigator.mounted && route.isActive) navigator.removeRoute(route);
    });
  }

  changes.addListener(invalidate);
  store.replaced.addListener(invalidate);
  try {
    onCache?.call(cache);
    await navigator.push(route);
    await route.completed;
  } finally {
    changes.removeListener(invalidate);
    store.replaced.removeListener(invalidate);
    cache.dispose();
  }
}

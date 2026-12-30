import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'local_comic_archive_backing.dart';
import 'local_comic_attachment.dart';
import 'local_comic_import_plan.dart';
import 'local_comic_reader.dart';
import 'local_comic_store.dart';
import 'miau_spacing.dart';

/// Scoped to one open work dialog. Only a registered reader may be closed
/// by a newer work handoff; unrelated dialogs or routes are never popped.
class ComicReaderHandoffController {
  ComicReaderHandoffController({this.onAvailable});
  final VoidCallback? onAvailable;
  Object? _token;
  Future<bool> Function(bool Function())? _close;

  VoidCallback attach(Future<bool> Function(bool Function()) close) {
    final token = Object();
    _token = token;
    _close = close;
    return () {
      if (identical(_token, token)) {
        _token = null;
        _close = null;
      }
    };
  }

  void available() => onAvailable?.call();

  Future<bool> closeForHandoff(bool Function() current) async {
    if (!current()) return false;
    final close = _close;
    if (close == null) return true;
    return await close(current) && current();
  }
}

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
    this.handoff,
  });

  final LocalComicStore store;
  final Listenable changes;
  final bool Function() contextCurrent;
  final ComicAttachmentScope? Function() scope;
  final Future<bool> Function() authorize;
  final Future<ComicAttachmentScope?> Function() prepare;
  final ComicChapterFilePicker? picker;
  final ComicReaderHandoffController? handoff;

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
  bool _cancelRequested = false;
  bool _canCancel = false;
  String? _importError;
  String? _importStatus;
  StoredComicChapter? _retryReplacing;
  String? _phase;
  int _done = 0;
  int _total = 0;
  DateTime? _lastProgress;

  void _reportProgress(String phase, int done, int total) {
    if (!_current || _cancelRequested) return;
    final now = DateTime.now();
    if (phase == _phase &&
        done != total &&
        _lastProgress != null &&
        now.difference(_lastProgress!) < const Duration(milliseconds: 150)) {
      return;
    }
    setState(() {
      _phase = phase;
      _done = done;
      _total = total;
      _lastProgress = now;
      _canCancel = phase != 'Salvando páginas';
    });
  }

  void _showImportError(String message, StoredComicChapter? replacing) {
    if (!_current || _cancelRequested) return;
    setState(() {
      _importError = message;
      _retryReplacing = replacing;
    });
  }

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
    setState(() {
      _busy = true;
      _cancelRequested = false;
      _canCancel = false;
      _importError = null;
      _importStatus = null;
      _retryReplacing = null;
      _phase = null;
      _done = 0;
      _total = 0;
      _lastProgress = null;
    });
    bool importCurrent() => _current && !_cancelRequested;
    PreparedComicArchive? prepared;
    try {
      bool saved;
      var scope = widget.scope();
      if (replacing != null) {
        // Replacement remains a separate explicitly confirmed operation.
        final replacementScope = scope;
        if (replacementScope == null) return;
        setState(() {
          _importing = true;
          _canCancel = true;
        });
        saved = await widget.store.pickAndSave(
          replacementScope,
          title: replacing.title,
          current: () => importCurrent() && widget.scope() == replacementScope,
          replacing: replacing,
          picker: widget.picker,
          progress: _reportProgress,
        );
      } else {
        final selected = await (widget.picker ?? pickComicChapterFile)();
        if (selected == null || !importCurrent()) return;
        setState(() {
          _importing = true;
          _canCancel = true;
        });
        final originalScope = scope;
        bool stillReviewing() =>
            importCurrent() &&
            (originalScope == null || widget.scope() == originalScope);
        final archive = await prepareLocalComicArchive(
          selected,
          stillCurrent: stillReviewing,
          progress: _reportProgress,
        );
        prepared = archive;
        if (archive == null || !stillReviewing()) return;
        if (!mounted) return;
        setState(() {
          _importing = false;
          _canCancel = false;
        });
        final plan = await showComicImportPlan(
          context,
          archive: archive,
          changes: widget.changes,
          current: stillReviewing,
        );
        if (plan == null || !stillReviewing()) return;
        setState(() {
          _importing = true;
          _canCancel = false;
          _phase = 'Preparando gravação';
          _total = 0;
        });
        scope ??= await widget.prepare();
        if (!importCurrent() || scope == null) {
          if (importCurrent()) {
            _showImportError(
              'A obra mudou. Abra a ficha novamente.',
              replacing,
            );
          }
          return;
        }
        final confirmedScope = scope;
        saved = await widget.store.saveArchive(
          confirmedScope,
          archive: archive,
          chapters: plan,
          current: () => importCurrent() && widget.scope() == confirmedScope,
          progress: _reportProgress,
        );
      }
      if (!saved || !importCurrent()) return;
      await _refresh();
      if (importCurrent()) {
        setState(() => _importStatus = 'Arquivo salvo neste dispositivo.');
      }
    } on FormatException catch (error) {
      _showImportError(error.message, replacing);
    } catch (_) {
      _showImportError(
        'Não foi possível salvar o arquivo. Os capítulos anteriores foram preservados. Confira o espaço livre e tente novamente.',
        replacing,
      );
    } finally {
      try {
        await prepared?.dispose();
      } finally {
        if (mounted) {
          setState(() {
            if (_cancelRequested && _current) {
              _importStatus = 'Importação cancelada.';
            }
            _busy = false;
            _importing = false;
            _canCancel = false;
          });
        }
      }
    }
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
        handoff: widget.handoff,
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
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
              onPressed: _busy
                  ? null
                  : () => _import(replacing: _retryReplacing),
              icon: const Icon(Icons.upload_file_outlined),
              label: Text(
                _importError != null
                    ? 'Escolher outro arquivo'
                    : 'Importar ZIP ou CBZ',
              ),
            ),
          ],
        ),
        if (_importing) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _total > 0 ? _done / _total : null),
          Semantics(
            liveRegion: true,
            child: Text(
              _cancelRequested
                  ? 'Cancelando importação…'
                  : _phase == 'Copiando arquivo' && _total > 0
                  ? 'Copiando arquivo: ${comicBytesLabel(_done)} de ${comicBytesLabel(_total)}'
                  : _total > 0
                  ? '$_phase: $_done de $_total'
                  : '${_phase ?? 'Importando quadrinhos'}…',
            ),
          ),
          if (_canCancel && !_cancelRequested)
            TextButton(
              onPressed: () => setState(() => _cancelRequested = true),
              child: const Text('Cancelar importação'),
            ),
        ],
        if (_importError != null) ...[
          const SizedBox(height: 8),
          Material(
            color: Theme.of(context).colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _importError!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Fechar aviso',
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _importError = null;
                            _retryReplacing = null;
                          }),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (_importStatus != null)
          Semantics(liveRegion: true, child: Text(_importStatus!)),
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
  ComicReaderHandoffController? handoff,
}) async {
  final source = await store.openChapter(scope, chapter, current: current);
  if (!context.mounted || !current()) return;
  if (source == null || store.replaced.value == chapter.token) {
    throw const FormatException('O capítulo mudou. Abra a lista novamente.');
  }
  final navigator = Navigator.of(context);
  final cache = ComicPageMemoryCache(source: source);
  final markerFlushed = Completer<void>();
  var built = false;
  final route = MaterialPageRoute<void>(
    builder: (_) {
      built = true;
      return ComicChapterReadingPage(
        source: source,
        cache: cache,
        markerStore: source,
        onMarkerFlushed: () {
          source.release();
          if (!markerFlushed.isCompleted) markerFlushed.complete();
        },
      );
    },
  );
  final detach = handoff?.attach((requestCurrent) async {
    if (!requestCurrent() ||
        !current() ||
        !navigator.mounted ||
        !route.isCurrent) {
      return false;
    }
    navigator.pop();
    await route.completed;
    // The reader's normal disposal serializes the final marker save. Wait
    // before closing its parent, since the store lease belongs to that scope.
    if (built) await markerFlushed.future;
    return requestCurrent();
  });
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
    final opened = navigator.push(route);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isCurrent && current()) handoff?.available();
    });
    await opened;
    await route.completed;
    if (built) await markerFlushed.future;
  } finally {
    detach?.call();
    if (!built) source.release();
    changes.removeListener(invalidate);
    store.replaced.removeListener(invalidate);
    cache.dispose();
  }
}

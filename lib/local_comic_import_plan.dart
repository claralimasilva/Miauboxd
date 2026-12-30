import 'dart:async';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'local_comic_attachment.dart';
import 'miau_spacing.dart';

Future<List<ComicArchiveChapter>?> showComicImportPlan(
  BuildContext context, {
  required PreparedComicArchive archive,
  required Listenable changes,
  required bool Function() current,
}) => showDialog<List<ComicArchiveChapter>>(
  context: context,
  builder: (_) => _ComicImportPlanDialog(
    archive: archive,
    changes: changes,
    current: current,
  ),
);

class _ComicImportPlanDialog extends StatefulWidget {
  const _ComicImportPlanDialog({
    required this.archive,
    required this.changes,
    required this.current,
  });
  final PreparedComicArchive archive;
  final Listenable changes;
  final bool Function() current;

  @override
  State<_ComicImportPlanDialog> createState() => _ComicImportPlanDialogState();
}

class _ChapterDraft {
  _ChapterDraft(int start, this.title) : start = start.toString();
  String start;
  String title;
}

class _ComicImportPlanDialogState extends State<_ComicImportPlanDialog> {
  bool? _split;
  String _label = 'Obra completa';
  String? _error;
  late final List<_ChapterDraft> _drafts;
  bool _suggested = false;
  int _previewStart = 1;
  ImageProvider? _previewProvider;
  Future<Uint8List>? _previewFuture;

  void _clearPreviews() {
    _previewProvider?.evict();
    _previewProvider = null;
    _previewFuture = null;
  }

  Widget _imageAt(int page) {
    final future = _previewFuture ??= widget.archive.previewPage(page - 1);
    return FutureBuilder<Uint8List>(
      key: ValueKey(page),
      future: future,
      builder: (context, snapshot) {
        if (!widget.current() || page != _previewStart) {
          return const SizedBox(width: 46, height: 64);
        }
        // Do not render a previous future's snapshot during a page switch.
        if (snapshot.connectionState != ConnectionState.done) {
          return const SizedBox(
            width: 46,
            height: 64,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (!snapshot.hasData) {
          return const SizedBox(
            width: 46,
            height: 64,
            child: Icon(Icons.image_not_supported_outlined),
          );
        }
        final provider = _previewProvider ??= ResizeImage.resizeIfNeeded(
          120,
          null,
          MemoryImage(snapshot.data!),
        );
        return Image(
          image: provider,
          width: 46,
          height: 64,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) =>
              const Icon(Icons.image_not_supported_outlined),
        );
      },
    );
  }

  void _selectPreview(int page) {
    if (!widget.current() || page == _previewStart) return;
    _clearPreviews();
    setState(() => _previewStart = page);
  }

  @override
  void initState() {
    super.initState();
    final suggestions = widget.current()
        ? widget.archive.suggestChapters()
        : const <ComicArchiveChapter>[];
    _suggested = suggestions.isNotEmpty;
    _drafts = [
      for (final item in suggestions) _ChapterDraft(item.start, item.title),
    ];
    if (_drafts.isEmpty) _drafts.add(_ChapterDraft(1, 'Capítulo 1'));
    widget.changes.addListener(_changed);
  }

  void _changed() {
    if (widget.current() || !mounted) return;
    // Invalidation must hide the archive preview immediately, without
    // accidentally popping a different route stacked above this dialog.
    _clearPreviews();
    unawaited(widget.archive.dispose());
    setState(() {});
  }

  @override
  void dispose() {
    widget.changes.removeListener(_changed);
    _clearPreviews();
    super.dispose();
  }

  int get _pages => widget.archive.pageCount;

  void _confirm() {
    if (!widget.current() || _split == null) return;
    try {
      final plan = widget.archive.validateChapters(
        _split!
            ? [
                for (final item in _drafts)
                  (start: int.tryParse(item.start) ?? 0, title: item.title),
              ]
            : [(start: 1, title: _label)],
      );
      if (widget.current()) Navigator.of(context).pop(plan);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Widget _preview(int start, int end) {
    if (start < 1 || start > _pages || end < start || end > _pages) {
      return const Text('Confira as páginas iniciais.');
    }
    return Row(
      children: [
        if (start == _previewStart)
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: _imageAt(start),
          )
        else
          IconButton(
            tooltip: 'Prévia da página $start',
            onPressed: () => _selectPreview(start),
            icon: const Icon(Icons.image_outlined),
          ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'Páginas $start–$end · ${end - start + 1}\n${widget.archive.pageName(start - 1)}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.current()) {
      return AlertDialog(
        title: const Text('A obra mudou'),
        content: const Text('Abra a ficha novamente para importar.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Fechar'),
          ),
        ],
      );
    }
    return AlertDialog(
      title: const Text('Como deseja importar?'),
      content: SizedBox(
        width: 430,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('$_pages páginas no arquivo'),
              const SizedBox(height: 12),
              Wrap(
                spacing: MiauSpacing.buttonGap,
                children: [
                  ChoiceChip(
                    label: const Text('Obra completa'),
                    selected: _split == false,
                    onSelected: (_) => setState(() {
                      _split = false;
                      _clearPreviews();
                      _previewStart = 1;
                      _error = null;
                    }),
                  ),
                  ChoiceChip(
                    label: const Text('Separar em capítulos'),
                    selected: _split == true,
                    onSelected: (_) => setState(() {
                      _split = true;
                      _error = null;
                    }),
                  ),
                ],
              ),
              if (_split == false) ...[
                TextFormField(
                  initialValue: _label,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'Nome da leitura',
                  ),
                  onChanged: (value) => _label = value,
                ),
                _preview(1, _pages),
              ],
              if (_split == true) ...[
                const SizedBox(height: 12),
                Text(
                  _suggested
                      ? 'Confira a divisão sugerida pelos nomes ou pastas.'
                      : 'Não identificamos capítulos. Informe a primeira página de cada capítulo.',
                ),
                for (var i = 0; i < _drafts.length; i++) ...[
                  const SizedBox(height: 12),
                  Row(
                    key: ObjectKey(_drafts[i]),
                    children: [
                      Expanded(
                        child: TextFormField(
                          initialValue: _drafts[i].title,
                          maxLength: 80,
                          decoration: const InputDecoration(
                            labelText: 'Capítulo',
                          ),
                          onChanged: (value) => _drafts[i].title = value,
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 84,
                        child: TextFormField(
                          initialValue: _drafts[i].start,
                          enabled: i != 0,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Página',
                          ),
                          onChanged: (value) => setState(() {
                            _drafts[i].start = value;
                            _error = null;
                            _clearPreviews();
                            _previewStart = 1;
                          }),
                        ),
                      ),
                      if (i != 0)
                        IconButton(
                          color: Theme.of(context).colorScheme.error,
                          tooltip: 'Remover divisão',
                          onPressed: () => setState(() {
                            _drafts.removeAt(i);
                            _error = null;
                            _clearPreviews();
                            _previewStart = 1;
                          }),
                          icon: const Icon(Icons.close),
                        ),
                    ],
                  ),
                  _preview(
                    int.tryParse(_drafts[i].start) ?? 0,
                    i + 1 < _drafts.length
                        ? (int.tryParse(_drafts[i + 1].start) ?? 0) - 1
                        : _pages,
                  ),
                ],
                TextButton.icon(
                  onPressed: _drafts.length >= _pages
                      ? null
                      : () => setState(() {
                          final last = int.tryParse(_drafts.last.start) ?? 1;
                          _drafts.add(
                            _ChapterDraft(
                              (last + 1).clamp(1, _pages).toInt(),
                              'Capítulo ${_drafts.length + 1}',
                            ),
                          );
                          _error = null;
                        }),
                  icon: const Icon(Icons.add),
                  label: const Text('Adicionar divisão'),
                ),
              ],
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _split == null ? null : _confirm,
          child: const Text('Importar'),
        ),
      ],
    );
  }
}

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
// Keep the same Material SDK import as the rest of the app.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'collections.dart';
import 'library.dart';
import 'miau_spacing.dart';
import 'share_image_file.dart';

class CollectionsPage extends StatefulWidget {
  const CollectionsPage({
    super.key,
    required this.prefs,
    required this.entries,
    required this.onOpen,
  });

  final SharedPreferences prefs;
  final List<MediaEntry> Function() entries;
  final Future<void> Function(MediaEntry) onOpen;

  @override
  State<CollectionsPage> createState() => _CollectionsPageState();
}

class _CollectionsPageState extends State<CollectionsPage> {
  static const key = 'media_collections_v1';
  List<MediaCollection> collections = [];
  bool invalid = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    try {
      collections = decodeCollections(widget.prefs.getString(key) ?? '[]');
    } catch (_) {
      invalid = true;
    }
  }

  Future<void> save(List<MediaCollection> next) async {
    if (busy || invalid) return;
    setState(() => busy = true);
    try {
      if (!await widget.prefs.setString(key, encodeCollections(next))) {
        throw StateError('Falha ao salvar');
      }
      if (mounted) setState(() => collections = next);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar as coleções.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([MediaCollection? current]) async {
    final result = await Navigator.of(context).push<MediaCollection>(
      MaterialPageRoute(
        builder: (_) =>
            _CollectionEditor(current: current, entries: widget.entries()),
      ),
    );
    if (!mounted || result == null) return;
    await save([
      for (final collection in collections)
        if (collection.id == result.id) result else collection,
      if (current == null) result,
    ]);
  }

  Future<void> remove(MediaCollection collection) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir coleção?'),
        content: const Text('As obras continuarão na sua biblioteca.'),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await save(
        collections.where((item) => item.id != collection.id).toList(),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Minhas coleções')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: busy || invalid ? null : () => edit(),
      icon: const Icon(Icons.add),
      label: const Text('Nova coleção'),
    ),
    body: invalid
        ? const Center(
            child: Text(
              'Não foi possível ler as coleções. Os dados foram preservados.',
            ),
          )
        : collections.isEmpty
        ? const Center(child: Text('Crie sua primeira coleção!'))
        : ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
            itemCount: collections.length,
            itemBuilder: (_, index) {
              final collection = collections[index];
              final works = collection.works(widget.entries());
              return Card(
                child: ExpansionTile(
                  leading: _CollectionCover(cover: collection.cover, size: 48),
                  title: Text(collection.title),
                  subtitle: Text(
                    '${works.length} obras${collection.franchise ? ' · Franquia' : ''}',
                  ),
                  children: [
                    if (collection.recommended)
                      const ListTile(title: Text('Ordem recomendada')),
                    for (final (i, work) in works.indexed)
                      ListTile(
                        leading: Text('${i + 1}'),
                        title: Text(work.title),
                        onTap: busy
                            ? null
                            : () async {
                                await widget.onOpen(work);
                                if (mounted) setState(() {});
                              },
                      ),
                    Wrap(
                      spacing: MiauSpacing.buttonGap,
                      runSpacing: MiauSpacing.buttonGap,
                      children: [
                        TextButton(
                          onPressed: busy ? null : () => edit(collection),
                          child: const Text('Editar'),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => _CollectionShare(
                                      collection: collection,
                                      works: works,
                                    ),
                                  ),
                                ),
                          child: const Text('Compartilhar'),
                        ),
                        TextButton(
                          onPressed: busy ? null : () => remove(collection),
                          child: const Text('Excluir'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
  );
}

class _CollectionCover extends StatelessWidget {
  const _CollectionCover({required this.cover, required this.size});
  final String cover;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget fallback() => ColoredBox(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: const Center(child: Icon(Icons.collections_bookmark_outlined)),
    );
    Widget image = fallback();
    if (cover.isNotEmpty) {
      try {
        image = Image.memory(
          base64Decode(cover),
          fit: BoxFit.cover,
          cacheWidth: 512,
          errorBuilder: (_, _, _) => fallback(),
        );
      } catch (_) {
        // A damaged image must not make the collection inaccessible.
      }
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(width: size, height: size, child: image),
    );
  }
}

class _CollectionEditor extends StatefulWidget {
  const _CollectionEditor({required this.current, required this.entries});
  final MediaCollection? current;
  final List<MediaEntry> entries;

  @override
  State<_CollectionEditor> createState() => _CollectionEditorState();
}

class _CollectionEditorState extends State<_CollectionEditor> {
  late final title = TextEditingController(text: widget.current?.title ?? '');
  late final ids = [...?widget.current?.ids];
  late String cover = widget.current?.cover ?? '';
  late bool franchise = widget.current?.franchise ?? false;
  late bool recommended = widget.current?.recommended ?? false;
  bool picking = false;

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> pickCover() async {
    if (picking) return;
    setState(() => picking = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result == null || !mounted) return;
      final file = result.files.single;
      if (file.size > 5 * 1024 * 1024 || file.bytes == null) {
        throw const FormatException('Imagem muito grande');
      }
      final bytes = file.bytes!;
      if (bytes.length > 5 * 1024 * 1024) throw const FormatException();
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 384,
        allowUpscaling: false,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (data == null || data.lengthInBytes > 1024 * 1024) {
            throw const FormatException();
          }
          if (mounted) {
            setState(() => cover = base64Encode(data.buffer.asUint8List()));
          }
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível usar a imagem. Escolha uma imagem menor.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> chooseWorks() async {
    final result = await showDialog<Set<String>>(
      context: context,
      builder: (_) =>
          _WorkPicker(entries: widget.entries, selected: ids.toSet()),
    );
    if (result == null || !mounted) return;
    setState(() {
      ids.removeWhere((id) => !result.contains(id));
      ids.addAll(result.where((id) => !ids.contains(id)));
    });
  }

  void save() {
    final name = title.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Informe um nome.')));
      return;
    }
    Navigator.pop(
      context,
      MediaCollection(
        id:
            widget.current?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        title: name,
        cover: cover,
        franchise: franchise,
        recommended: recommended,
        ids: ids,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final index = {for (final item in widget.entries) item.id: item};
    return Scaffold(
      appBar: AppBar(
        title: const Text('Editar coleção'),
        actions: [
          TextButton(
            onPressed: picking ? null : save,
            child: const Text('Salvar'),
          ),
        ],
      ),
      body: ReorderableListView.builder(
        padding: const EdgeInsets.all(12),
        header: Column(
          children: [
            _CollectionCover(cover: cover, size: 100),
            Wrap(
              spacing: MiauSpacing.buttonGap,
              runSpacing: MiauSpacing.buttonGap,
              children: [
                TextButton(
                  onPressed: picking ? null : pickCover,
                  child: const Text('Escolher capa'),
                ),
                if (cover.isNotEmpty)
                  TextButton(
                    onPressed: picking
                        ? null
                        : () => setState(() => cover = ''),
                    child: const Text('Remover capa'),
                  ),
              ],
            ),
            TextField(
              controller: title,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Nome da coleção'),
            ),
            SwitchListTile(
              title: const Text('Organizar como franquia'),
              value: franchise,
              onChanged: (value) => setState(() => franchise = value),
            ),
            SwitchListTile(
              title: const Text('Ordem recomendada para assistir ou jogar'),
              value: recommended,
              onChanged: (value) => setState(() => recommended = value),
            ),
            FilledButton.icon(
              onPressed: chooseWorks,
              icon: const Icon(Icons.add),
              label: const Text('Adicionar ou remover obras'),
            ),
            const ListTile(title: Text('Arraste para reorganizar')),
          ],
        ),
        itemCount: ids.length,
        onReorderItem: (from, to) => setState(() {
          ids.insert(to, ids.removeAt(from));
        }),
        itemBuilder: (_, i) {
          final id = ids[i];
          return ListTile(
            key: ValueKey(id),
            leading: Text('${i + 1}'),
            title: Text(index[id]?.title ?? 'Obra indisponível'),
            trailing: IconButton(
              tooltip: 'Remover da coleção',
              icon: const Icon(Icons.close),
              onPressed: () => setState(() => ids.remove(id)),
            ),
          );
        },
      ),
    );
  }
}

class _WorkPicker extends StatefulWidget {
  const _WorkPicker({required this.entries, required this.selected});
  final List<MediaEntry> entries;
  final Set<String> selected;

  @override
  State<_WorkPicker> createState() => _WorkPickerState();
}

class _WorkPickerState extends State<_WorkPicker> {
  late final selected = {...widget.selected};
  String query = '';

  @override
  Widget build(BuildContext context) {
    final visible = widget.entries
        .where((item) => item.title.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return AlertDialog(
      title: const Text('Obras da coleção'),
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(
          children: [
            TextField(
              onChanged: (value) => setState(() => query = value),
              decoration: const InputDecoration(labelText: 'Buscar obra'),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: visible.length,
                itemBuilder: (_, i) {
                  final item = visible[i];
                  return CheckboxListTile(
                    title: Text(item.title),
                    subtitle: Text(item.kind.name),
                    value: selected.contains(item.id),
                    onChanged: (value) => setState(() {
                      if (value == true) {
                        selected.add(item.id);
                      } else {
                        selected.remove(item.id);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, selected),
          child: const Text('Confirmar'),
        ),
      ],
    );
  }
}

class _CollectionShare extends StatefulWidget {
  const _CollectionShare({required this.collection, required this.works});
  final MediaCollection collection;
  final List<MediaEntry> works;

  @override
  State<_CollectionShare> createState() => _CollectionShareState();
}

class _CollectionShareState extends State<_CollectionShare> {
  final boundary = GlobalKey();
  bool busy = false;

  Future<void> share() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final render =
          boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (render == null || render.size.width <= 0) {
        throw StateError('Card indisponível');
      }
      final image = await render.toImage(pixelRatio: 1080 / render.size.width);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('Imagem indisponível');
        final file = await createShareImage(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          'miauboxd-${DateTime.now().microsecondsSinceEpoch}.png',
        );
        if (!mounted) return;
        await SharePlus.instance.share(ShareParams(files: [file]));
      } finally {
        image.dispose();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível compartilhar o card.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Compartilhar coleção')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: RepaintBoundary(
              key: boundary,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                color: const Color(0xFFFFE8F1),
                child: DefaultTextStyle(
                  style: const TextStyle(
                    color: Color(0xFF56283E),
                    fontFamily: 'Nunito',
                    fontSize: 14,
                  ),
                  child: Column(
                    children: [
                      Image.asset(
                        'assets/logo.png',
                        cacheWidth: 1086,
                        width: 150,
                      ),
                      const SizedBox(height: 12),
                      _CollectionCover(
                        cover: widget.collection.cover,
                        size: 96,
                      ),
                      Text(
                        widget.collection.title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'Quicksand',
                          fontSize: 24,
                        ),
                      ),
                      Text('${widget.works.length} obras'),
                      if (widget.collection.recommended)
                        const Text('Ordem recomendada'),
                      for (final (i, item) in widget.works.take(10).indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(
                            '${i + 1}. ${item.title}',
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      if (widget.works.length > 10)
                        Text('+ ${widget.works.length - 10} obras'),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: FilledButton.icon(
            onPressed: busy ? null : share,
            icon: const Icon(Icons.share),
            label: const Text('Compartilhar imagem'),
          ),
        ),
      ],
    ),
  );
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'discover_comics.dart';
import 'library.dart';
import 'miau_spacing.dart';
import 'social_profile_link.dart';

typedef MangaHandoffSelection = ({MediaEntry entry, bool fromLibrary});

/// A catalog alias can identify several independent local records. A selected
/// row must still identify exactly the same local record at the time of use.
MediaEntry? currentMangaHandoffLocal(
  List<MediaEntry> library,
  MediaEntry selected,
) {
  final matches = library.where((entry) => entry.id == selected.id).toList();
  if (matches.length != 1 || !sameCatalogWork(matches.single, selected)) {
    return null;
  }
  final current = matches.single;
  if (current.incarnationId != selected.incarnationId) return null;
  final identities = catalogIdentifiers(selected);
  if (identities.isNotEmpty) {
    return catalogIdentifiers(current).intersection(identities).isNotEmpty
        ? current
        : null;
  }
  return catalogIdentifiers(current).isEmpty &&
          current.title == selected.title &&
          current.bookAuthor == selected.bookAuthor
      ? current
      : null;
}

/// The guard owns exactly this dialog route. Epoch changes hide its content
/// before the next paint and remove that route (not an unrelated newer route).
Future<T?> _showOwnerScopedMangaDialog<T>({
  required BuildContext context,
  required ValueNotifier<int> revision,
  required int owner,
  required bool Function() active,
  required WidgetBuilder builder,
}) async {
  if (!active() || revision.value != owner || !context.mounted) return null;
  final navigator = Navigator.of(context, rootNavigator: true);
  bool valid() => revision.value == owner && active();
  final route = DialogRoute<T>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder: (_) => ValueListenableBuilder<int>(
      valueListenable: revision,
      builder: (context, value, _) => value == owner && active()
          ? builder(context)
          : const SizedBox.shrink(),
    ),
  );
  void ownerChanged() {
    if (revision.value == owner) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive && navigator.mounted) navigator.removeRoute(route);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  revision.addListener(ownerChanged);
  try {
    final result = await navigator.push<T>(route);
    return valid() ? result : null;
  } finally {
    revision.removeListener(ownerChanged);
  }
}

Future<MediaEntry?> showMangaHandoffChoice({
  required BuildContext context,
  required ValueNotifier<int> revision,
  required int owner,
  required bool Function() active,
  required List<MediaEntry> matches,
}) => _showOwnerScopedMangaDialog<MediaEntry>(
  context: context,
  revision: revision,
  owner: owner,
  active: active,
  builder: (context) => SimpleDialog(
    title: const Text('Escolha a obra da sua biblioteca'),
    children: [
      for (final entry in matches)
        SimpleDialogOption(
          onPressed: () {
            if (revision.value == owner && active()) {
              Navigator.pop(context, entry);
            }
          },
          child: Text(
            [
              entry.title,
              entry.bookAuthor,
              entry.id,
            ].where((value) => value.isNotEmpty).join(' · '),
          ),
        ),
    ],
  ),
);

Future<MangaHandoffSelection?> showMangaHandoffLookup({
  required BuildContext context,
  required ValueNotifier<int> revision,
  required int owner,
  required bool Function() active,
  required String title,
  required MediaEntry? suggestion,
  required List<MediaEntry> Function() library,
  required Future<List<MediaEntry>> Function(String) search,
}) => _showOwnerScopedMangaDialog<MangaHandoffSelection>(
  context: context,
  revision: revision,
  owner: owner,
  active: active,
  builder: (_) => _MangaHandoffLookup(
    title: title,
    suggestion: suggestion,
    library: library,
    search: search,
    active: () => revision.value == owner && active(),
  ),
);

class _MangaHandoffLookup extends StatefulWidget {
  const _MangaHandoffLookup({
    required this.title,
    required this.suggestion,
    required this.library,
    required this.search,
    required this.active,
  });
  final String title;
  final MediaEntry? suggestion;
  final List<MediaEntry> Function() library;
  final Future<List<MediaEntry>> Function(String) search;
  final bool Function() active;

  @override
  State<_MangaHandoffLookup> createState() => _MangaHandoffLookupState();
}

class _MangaHandoffLookupState extends State<_MangaHandoffLookup> {
  late final TextEditingController _query = TextEditingController(
    text: widget.title,
  );
  late List<MangaHandoffSelection> _results = [
    if (widget.suggestion != null)
      (entry: widget.suggestion!, fromLibrary: false),
  ];
  bool _busy = false;
  bool _searched = false;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.title.trim().isNotEmpty && widget.active()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active()) {
          _search();
        }
      });
    }
  }

  @override
  void dispose() {
    _generation++;
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final term = _query.text.trim();
    if (term.isEmpty || !widget.active()) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _failed = false;
      _searched = false;
      _results = [];
    });
    var remote = <MediaEntry>[];
    var failed = false;
    try {
      remote = (await widget.search(term))
          .where(
            (entry) =>
                isDiscoverComic(entry) &&
                catalogIdentifiers(entry).any(isMangaWorkLinkId),
          )
          .toList();
    } catch (_) {
      failed = true;
    }
    if (!mounted || !widget.active() || generation != _generation) return;
    final normalizedTerm = normalizeMangaTitleForMatch(term);
    final local = widget
        .library()
        .where(
          (entry) =>
              (isDiscoverComic(entry) &&
                  (normalizeMangaTitleForMatch(entry.title)
                          .contains(normalizedTerm) ||
                      entry.comicCatalogTitles.any(
                        (alias) =>
                            normalizeMangaTitleForMatch(alias)
                                .contains(normalizedTerm),
                      ))) ||
              remote.any((candidate) => sameCatalogWork(entry, candidate)),
        )
        .toList();
    setState(() {
      _busy = false;
      _searched = true;
      _failed = failed;
      // Deduplicate only remote catalog results. Local IDs stay independent
      // even when their qualified catalog aliases overlap.
      _results = [
        for (final entry in local) (entry: entry, fromLibrary: true),
        for (final entry in uniqueCatalogWorks(remote))
          if (!local.any((saved) => sameCatalogWork(saved, entry)))
            (entry: entry, fromLibrary: false),
      ];
    });
  }

  Widget _coverThumbnail(MediaEntry entry) {
    final theme = Theme.of(context);
    final placeholder = Container(
      width: 40,
      height: 56,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.menu_book_rounded,
        size: 18,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final cover = entry.poster.trim();
    final uri = Uri.tryParse(cover);
    if (cover.isEmpty || uri == null || uri.scheme != 'https') {
      return placeholder;
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.network(
        cover,
        width: 40,
        height: 56,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active()) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return AlertDialog(
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      title: const Text('Encontrar obra no Miauboxd'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _query,
                maxLength: 160,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: 'Título da obra',
                  suffixIcon: IconButton(
                    tooltip: 'Buscar',
                    onPressed: _search,
                    icon: const Icon(Icons.search),
                  ),
                ),
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: LinearProgressIndicator(),
                ),
              if (_failed)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Catálogo temporariamente indisponível.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              if (_searched && _results.isEmpty && !_failed)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Nenhuma obra encontrada. Ajuste o título ou crie personalizado.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              for (final result in _results)
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  leading: _coverThumbnail(result.entry),
                  title: Text(
                    result.entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      result.entry.bookAuthor,
                      result.entry.source,
                      result.fromLibrary ? 'Na biblioteca' : 'Catálogo',
                      if (result.fromLibrary) result.entry.id,
                    ].where((value) => value.isNotEmpty).join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: _busy
                      ? null
                      : () {
                          if (widget.active()) Navigator.pop(context, result);
                        },
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        if (_searched && !_busy)
          TextButton(
            onPressed: () {
              if (!widget.active()) return;
              final title = _query.text.trim();
              if (title.isEmpty) return;
              Navigator.pop(context, (
                entry: MediaEntry(
                  id: DateTime.now().microsecondsSinceEpoch.toString(),
                  title: title,
                  kind: MediaKind.book,
                  platforms: const ['Quadrinhos'],
                ),
                fromLibrary: false,
              ));
            },
            child: const Text('Criar personalizado'),
          ),
      ],
    );
  }
}

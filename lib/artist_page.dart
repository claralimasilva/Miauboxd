import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api_cache.dart';
import 'artist_catalog.dart';
import 'artist_collection_plan.dart';
import 'artist_collection_picker.dart';
import 'artist_favorite_widgets.dart';
import 'artist_feature_cache.dart';
import 'artist_statistics.dart';
import 'artist_filmography.dart';
import 'catalog_screen.dart' show storage;
import 'library.dart';
import 'loading_skeleton.dart';
import 'miau_spacing.dart';

String artistRoleLabel(ArtistRole role) => switch (role) {
  ArtistRole.actor => 'Ator / atriz',
  ArtistRole.voiceActor => 'Dublagem',
  ArtistRole.director => 'Direção',
};

String artistWorkCategory(MediaKind kind) => switch (kind) {
  MediaKind.film => 'Filmes',
  MediaKind.series => 'Séries',
  MediaKind.anime => 'Animes',
  MediaKind.game => 'Jogos',
  MediaKind.book => 'Livros',
};

class ArtistPage extends StatefulWidget {
  const ArtistPage({
    super.key,
    required this.artist,
    this.loadPage,
    this.onOpenWork,
    this.onFavoriteChanged,
    this.onAddToCollection,
  });
  final ArtistCredit artist;
  final Future<ArtistFilmographyPage> Function(int page)? loadPage;
  final Future<void> Function(MediaEntry)? onOpenWork;
  final ArtistCollectionSave? onAddToCollection;
  final VoidCallback? onFavoriteChanged;

  @override
  State<ArtistPage> createState() => _ArtistPageState();
}

class _ArtistPageState extends State<ArtistPage> {
  ApiCacheClient? client;
  final search = TextEditingController();
  List<ArtistWork> works = [];
  int page = 0, limit = 24;
  bool busy = false, more = false, failed = false, partial = false;
  final selected = <String>{};
  bool selecting = false, savingSelection = false;
  MediaKind? category;
  ArtistRole? role;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final next = page + 1;
      final ArtistFilmographyPage result;
      SharedPreferences? creditPrefs;
      if (widget.loadPage != null) {
        result = await widget.loadPage!(next);
      } else {
        final prefs = await SharedPreferences.getInstance();
        creditPrefs = prefs;
        final key = await storage.read(key: 'tmdb') ?? '';
        if (!mounted) return;
        client ??= ApiCacheClient(
          http.Client(),
          prefs,
          isCancelled: () => !mounted,
        );
        result = await ArtistFilmography(client!)
            .load(widget.artist, tmdb: key, page: next);
        partial = client!.usedStaleData;
      }
      if (!mounted) return;
      for (final work in result.works) {
        ArtistFeatureCache.remember(work.entry, [widget.artist.id]);
      }
      if (creditPrefs != null) {
        final artist = widget.artist;
        unawaited(
          ArtistCreditIndex.remember(creditPrefs, [
            for (final work in result.works)
              (
                work.entry,
                [
                  for (final role in work.roles)
                    ArtistCredit(
                      id: artist.id,
                      name: artist.name,
                      role: role,
                      photo: artist.photo,
                    ),
                ],
              ),
          ]),
        );
      }
      setState(() {
        works = mergeArtistWorks([...works, ...result.works]);
        page = next;
        more = result.hasNext;
        limit += next == 1 ? 0 : 24;
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    client?.close();
    search.dispose();
    super.dispose();
  }

  Future<void> openWork(MediaEntry entry) async {
    if (widget.onOpenWork != null) {
      await widget.onOpenWork!(entry);
      return;
    }
    final uri = Uri.tryParse(entry.sourceUrl);
    if (uri == null || uri.scheme != 'https') return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível abrir a obra.')),
      );
    }
  }

  Future<void> addSelection() async {
    final save = widget.onAddToCollection;
    if (save == null || selected.isEmpty || savingSelection) return;
    setState(() => savingSelection = true);
    try {
      final ok = await chooseArtistCollection(context, [
        for (final work in works)
          if (selected.contains(work.entry.id)) work.entry,
      ], save);
      if (mounted && ok) {
        setState(() {
          selected.clear();
          selecting = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Obras adicionadas à coleção.')),
        );
      }
    } finally {
      if (mounted) setState(() => savingSelection = false);
    }
  }

  void toggleWork(String id) {
    if (savingSelection) return;
    setState(() {
      if (!selected.remove(id) && selected.length < 200) selected.add(id);
    });
  }

  Widget portrait(String url, {double width = 84, double height = 110}) {
    final placeholder = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.person_outline_rounded, size: 28)),
    );
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: url.isEmpty
            ? placeholder
            : CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                memCacheWidth: 185,
                placeholder: (_, _) => placeholder,
                errorWidget: (_, _, _) => placeholder,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final artist = widget.artist;
    final roles = {artist.role, for (final work in works) ...work.roles};
    final query = search.text.trim().toLowerCase();
    final filtered = works
        .where(
          (work) =>
              (category == null || work.entry.kind == category) &&
              (role == null || work.roles.contains(role)) &&
              (query.isEmpty ||
                  work.entry.title.toLowerCase().contains(query) ||
                  work.characters.any((c) => c.toLowerCase().contains(query))),
        )
        .toList();
    final visible = filtered.take(limit).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Artista'),
        actions: [
          ArtistFavoriteButton(
            credit: artist,
            onChanged: widget.onFavoriteChanged,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                portrait(artist.photo),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(artist.name, style: theme.textTheme.headlineSmall),
                      const SizedBox(height: 6),
                      Text(roles.map(artistRoleLabel).join(' · ')),
                      if (artist.language.isNotEmpty) Text(artist.language),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text('Filmografia', style: theme.textTheme.titleLarge),
            if (widget.onAddToCollection != null)
              Wrap(
                spacing: MiauSpacing.buttonGap,
                runSpacing: MiauSpacing.buttonGap,
                children: [
                  TextButton.icon(
                    onPressed: savingSelection
                        ? null
                        : () => setState(() {
                            selecting = !selecting;
                            selected.clear();
                          }),
                    icon: Icon(
                      selecting ? Icons.close : Icons.checklist_rounded,
                    ),
                    label: Text(
                      selecting ? 'Cancelar seleção' : 'Selecionar obras',
                    ),
                  ),
                  if (selecting) ...[
                    TextButton(
                      onPressed: savingSelection
                          ? null
                          : () => setState(() {
                              selected.addAll(
                                visible
                                    .map((w) => w.entry.id)
                                    .where((id) => !selected.contains(id))
                                    .take(200 - selected.length)
                                    .toList(),
                              );
                            }),
                      child: const Text('Selecionar visíveis'),
                    ),
                    FilledButton.icon(
                      onPressed: selected.isEmpty || savingSelection
                          ? null
                          : addSelection,
                      icon: const Icon(Icons.collections_bookmark_outlined),
                      label: Text('Adicionar (${selected.length})'),
                    ),
                  ],
                ],
              ),
            const SizedBox(height: 8),
            if (partial)
              const Text('Dados em cache; podem estar desatualizados.'),
            TextField(
              controller: search,
              onChanged: (_) => setState(() => limit = 24),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Buscar nas obras carregadas',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('Todas'),
                  selected: category == null,
                  onSelected: (_) => setState(() {
                    category = null;
                    limit = 24;
                  }),
                ),
                for (final kind in MediaKind.values)
                  if (works.any((w) => w.entry.kind == kind))
                    ChoiceChip(
                      label: Text(artistWorkCategory(kind)),
                      selected: category == kind,
                      onSelected: (_) => setState(() {
                        category = kind;
                        limit = 24;
                      }),
                    ),
              ],
            ),
            if (roles.length > 1)
              Wrap(
                spacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('Todas as funções'),
                    selected: role == null,
                    onSelected: (_) => setState(() {
                      role = null;
                      limit = 24;
                    }),
                  ),
                  for (final value in roles)
                    ChoiceChip(
                      label: Text(artistRoleLabel(value)),
                      selected: role == value,
                      onSelected: (_) => setState(() {
                        role = value;
                        limit = 24;
                      }),
                    ),
                ],
              ),
            Text(
              '${filtered.length} obras carregadas',
              style: theme.textTheme.bodySmall,
            ),
            for (final kind in MediaKind.values)
              if (visible.any((work) => work.entry.kind == kind)) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    artistWorkCategory(kind),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                for (final work in visible.where((w) => w.entry.kind == kind))
                  Card(
                    child: ListTile(
                      leading: portrait(
                        work.entry.poster,
                        width: 44,
                        height: 64,
                      ),
                      title: Text(
                        work.entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (work.entry.releaseYear.isNotEmpty)
                            work.entry.releaseYear,
                          ...work.roles.map(artistRoleLabel),
                          ...work.characters,
                        ].join(' · '),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      selected: selected.contains(work.entry.id),
                      trailing: selecting
                          ? Checkbox(
                              value: selected.contains(work.entry.id),
                              onChanged: savingSelection
                                  ? null
                                  : (_) => toggleWork(work.entry.id),
                            )
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: savingSelection
                          ? null
                          : () => selecting
                                ? toggleWork(work.entry.id)
                                : openWork(work.entry),
                      onLongPress:
                          widget.onAddToCollection == null || savingSelection
                          ? null
                          : () {
                              setState(() => selecting = true);
                              toggleWork(work.entry.id);
                            },
                    ),
                  ),
              ],
            if (visible.length < filtered.length)
              TextButton(
                onPressed: () => setState(() => limit += 24),
                child: const Text('Mostrar mais obras'),
              ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(12),
                child: SkeletonBlock(height: 70),
              ),
            if (failed) ...[
              const Text('Não foi possível carregar a filmografia.'),
              TextButton(
                onPressed: load,
                child: const Text('Tentar novamente'),
              ),
            ] else if (!busy && more)
              TextButton(
                onPressed: load,
                child: const Text('Carregar mais obras'),
              ),
            if (!busy && !failed && filtered.isEmpty)
              Text(
                more
                    ? 'Nenhuma obra corresponde nas páginas carregadas.'
                    : 'Nenhuma obra encontrada.',
              ),
            const SizedBox(height: 8),
            Text(
              'Créditos conforme a fonte. A filmografia pode ser parcial.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

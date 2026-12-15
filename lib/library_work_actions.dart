part of 'main.dart';

extension _LibraryWorkActions on _LibraryScreenState {
  Future<void> refreshMetadata(MediaEntry item) async {
    if (savingProgress) return;
    final client = ApiCacheClient(http.Client(), view.prefs);
    try {
      final details = await Catalog(client).details(
        item,
        omdb: await storage.read(key: 'omdb') ?? '',
        rawg: await storage.read(key: 'rawg') ?? '',
        tmdb: await storage.read(key: 'tmdb') ?? '',
      );
      if (!mounted || !items.contains(item)) return;
      final data = item.toJson();
      final updated = details.toJson();
      for (final key in [
        'synopsis',
        'externalRating',
        'releaseYear',
        'runtimeMinutes',
        'genres',
        'platforms',
        'externalIds',
      ]) {
        final value = updated[key];
        if (value != null &&
            value != '' &&
            (value is! List || value.isNotEmpty)) {
          data[key] = value;
        }
      }
      if (details.total > item.total) data['total'] = details.total;
      items[items.indexOf(item)] = MediaEntry.fromJson(data);
      await save();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível atualizar os metadados.'),
          ),
        );
      }
    } finally {
      client.close();
    }
  }

  Future<void> edit([MediaEntry? entry, MediaKind? customKind]) async {
    if (savingProgress) return;
    final film = entry;
    if (film != null &&
        film.kind == MediaKind.film &&
        film.source.isNotEmpty &&
        (film.runtimeMinutes ?? 0) <= 0) {
      final client = ApiCacheClient(http.Client(), view.prefs);
      try {
        final runtime = await Catalog(client).filmRuntime(
          film,
          tmdb: await storage.read(key: 'tmdb') ?? '',
          omdb: await storage.read(key: 'omdb') ?? '',
        );
        if (!mounted) return;
        if (runtime != null) {
          final index = items.indexWhere((item) => item.id == film.id);
          final current = index < 0 ? film : items[index];
          final enriched = MediaEntry.fromJson({
            ...current.toJson(),
            'runtimeMinutes': runtime,
          });
          if (index < 0) {
            entry = enriched;
          } else if (!savingProgress) {
            savingProgress = true;
            try {
              if (await writeEntry(index, enriched) && mounted) {
                rebuild(() => items[index] = enriched);
                entry = enriched;
              }
            } finally {
              if (mounted) rebuild(() => savingProgress = false);
            }
          }
        }
      } catch (_) {
        // Keep the existing film usable even if metadata is unavailable.
      } finally {
        client.close();
      }
    }
    if (!mounted || savingProgress) return;

    final result = await showDialog<MediaEntry>(
      context: context,
      builder: (context) => EntryDialog(
        kind: entry?.kind ?? customKind ?? (singleCategory(tab) ?? kind),
        entry: entry,
      ),
    );
    if (result == null || !mounted) return;
    final index = items.indexWhere((item) => item.id == result.id);
    if (index < 0) {
      if (items.any((item) => sameCatalogWork(item, result))) return;
      items.add(result);
    } else {
      items[index] = result;
    }
    await save();
  }

  Future<void> toggleFavorite(MediaEntry item) async {
    if (savingProgress) return;
    final index = items.indexOf(item);
    if (index < 0) return;
    final next = MediaEntry.fromJson(item.toJson())..favorite = !item.favorite;
    rebuild(() => savingProgress = true);
    try {
      if (await writeEntry(index, next)) {
        if (mounted) rebuild(() => items[index] = next);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar o favorito.')),
        );
      }
    } finally {
      if (mounted) rebuild(() => savingProgress = false);
    }
  }

  Future<void> addOnline() async {
    if (savingProgress) return;
    final selected = singleCategory(tab);
    final category =
        selected ??
        await showDialog<MediaKind>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Categoria da obra'),
            children: [
              for (final value in MediaKind.values)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, value),
                  child: Text(kinds[value.index]),
                ),
            ],
          ),
        );
    if (category == null || !mounted) return;
    var custom = false;
    final result = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (context) => CatalogScreen(
          kind: category,
          query: '',
          onCustom: () {
            custom = true;
            Navigator.pop(context);
          },
        ),
      ),
    );
    if (custom && mounted) {
      await edit(null, category);
      return;
    }
    if (result == null || !mounted) return;
    final existing = items.where((item) => sameCatalogWork(item, result));
    await edit(existing.isEmpty ? result : existing.first);
  }

  Future<void> remove(MediaEntry item) async {
    if (savingProgress) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir obra?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    rebuild(() => revealedId = null);
    if (confirmed != true) return;
    items.remove(item);
    await save();
  }

  Future<void> showWorkActions(MediaEntry item) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 230),
              reverseDuration: Duration(milliseconds: 180),
            ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ListTile(
                leading: Icon(
                  item.favorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                ),
                title: Text(
                  item.favorite
                      ? 'Remover dos favoritos'
                      : 'Adicionar aos favoritos',
                ),
                onTap: () => Navigator.pop(context, 'favorite'),
              ),
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Editar obra'),
                onTap: () => Navigator.pop(context, 'edit'),
              ),
              if (item.kind == MediaKind.film &&
                  item.status == MediaStatus.completed)
                ListTile(
                  leading: const Icon(Icons.replay_rounded),
                  title: const Text('Registrar nova sessão de filme'),
                  onTap: () => Navigator.pop(context, 'rewatch'),
                ),
              if (hasGameAchievements(item))
                ListTile(
                  leading: const Icon(Icons.emoji_events_outlined),
                  title: const Text('Conquistas e troféus'),
                  onTap: () => Navigator.pop(context, 'achievements'),
                ),
              if (item.source.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('Atualizar metadados'),
                  onTap: () => Navigator.pop(context, 'metadata'),
                ),
              ListTile(
                leading: const Icon(Icons.share_rounded),
                title: const Text('Compartilhar card'),
                onTap: () => Navigator.pop(context, 'share'),
              ),
              ListTile(
                leading: Icon(
                  const UIconsRR().trash,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  'Excluir obra',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'rewatch':
        await advanceEntry(item);
      case 'favorite':
        await toggleFavorite(item);
      case 'edit':
        await edit(item);
      case 'achievements':
        await showGameAchievements(item);
      case 'metadata':
        await refreshMetadata(item);
      case 'share':
        await openShareCard(context, item);
      case 'delete':
        await remove(item);
    }
  }
}

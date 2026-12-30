part of 'main.dart';

extension _LibraryWorkActions on _LibraryScreenState {
  Future<void> deleteWorksInBulk(List<MediaEntry> candidates) async {
    if (!mounted || savingProgress || candidates.isEmpty) return;
    final ownerRevision = MiauCloud.localAccountRevision.value;
    final snapshot = decodeLibrary(encodeLibrary(candidates));
    final result = await Navigator.of(context).push<Object>(
      MaterialPageRoute(
        builder: (_) => BulkDeletePage(entries: snapshot, allowActions: true),
      ),
    );
    if (!mounted ||
        result == null ||
        ownerRevision != MiauCloud.localAccountRevision.value) {
      return;
    }
    final action = result is BulkWorkSelection ? result.action : null;
    final selected = result is BulkWorkSelection
        ? result.ids
        : result is Set<String>
        ? result
        : <String>{};
    final expected = {
      for (final entry in snapshot)
        if (selected.contains(entry.id)) entry.id: encodeLibrary([entry]),
    };
    await applyBulkWorkChanges(
      expected,
      selected,
      action,
      expectedOwnerRevision: ownerRevision,
    );
  }

  /// Shared by Lista and the local owner's Perfil. Remote profile widgets
  /// never receive this callback or its live local library.
  Future<bool> applyBulkWorkChanges(
    Map<String, String> expected,
    Set<String> selected,
    BulkWorkAction? action, {
    required int expectedOwnerRevision,
  }) async {
    if (!mounted ||
        selected.isEmpty ||
        expectedOwnerRevision != MiauCloud.localAccountRevision.value) {
      return false;
    }
    final current = {
      for (final entry in items)
        if (selected.contains(entry.id)) entry.id: encodeLibrary([entry]),
    };
    if (savingProgress ||
        expected.length != selected.length ||
        current.length != expected.length ||
        expected.entries.any((entry) => current[entry.key] != entry.value)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('A biblioteca mudou. Selecione as obras novamente.'),
        ),
      );
      return false;
    }
    if (action?.status != null &&
        items.any((entry) => selected.contains(entry.id) && entry.isSoftware)) {
      return false;
    }
    final count = selected.length;
    if (action == BulkWorkAction.pin || action == BulkWorkAction.unpin) {
      final nextPins = {...pinnedIds};
      if (action == BulkWorkAction.pin) {
        nextPins.addAll(selected);
      } else {
        nextPins.removeAll(selected);
      }
      final saved = await view.prefs.setStringList(
        'library_pinned_ids',
        nextPins.toList(),
      );
      if (!mounted) return saved;
      if (saved) rebuild(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved ? 'Fixados atualizados' : AppFailure.storageMessage,
          ),
        ),
      );
      return saved;
    }
    final ownerRevision = expectedOwnerRevision;
    final priorEntries = items
        .where((entry) => selected.contains(entry.id))
        .toList();
    bool beforeCurrent() =>
        mounted &&
        !savingProgress &&
        ownerRevision == MiauCloud.localAccountRevision.value &&
        items.where((entry) => selected.contains(entry.id)).length ==
            expected.length &&
        items
            .where((entry) => selected.contains(entry.id))
            .every((entry) => expected[entry.id] == encodeLibrary([entry]));
    final deletionTargets = action == null
        ? await chooseLocalEpubCleanup(
            priorEntries,
            removingWorks: true,
            current: beforeCurrent,
          )
        : const <EpubRemovalTarget>[];
    if (!beforeCurrent()) return false;
    final next = <MediaEntry>[
      for (final entry in items)
        if (!selected.contains(entry.id))
          entry
        else if (action != null)
          (MediaEntry.fromJson(entry.toJson())
            ..favorite = action == BulkWorkAction.favorite
                ? true
                : action == BulkWorkAction.unfavorite
                ? false
                : entry.favorite
            ..status = entry.isSoftware
                ? entry.status
                : action.status ?? entry.status),
    ];
    final saved = await commitCollectionChange(
      next,
      explicitNativeRemoval: action == null,
      undoMessage: action == null
          ? (count == 1 ? 'Obra excluída' : '$count obras excluídas')
          : '$count obra(s) atualizada(s)',
      refreshReleases: action == null || action.status != null,
    );
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
    if (saved && mounted) {
      if (action == null) {
        await removeChosenLocalEpubs(
          deletionTargets,
          stillEligible: (target) =>
              ownerRevision == MiauCloud.localAccountRevision.value &&
              !items.any((entry) => entry.id == target.bookId),
        );
      } else if (action.status != null) {
        final previousById = {
          for (final entry in priorEntries) entry.id: entry,
        };
        final changed = next.where((entry) {
          final previous = previousById[entry.id];
          return previous != null &&
              bookStatusOffersLocalCleanup(previous, entry);
        }).toList();
        final savedById = {
          for (final entry in changed) entry.id: encodeLibrary([entry]),
        };
        bool allCurrent() =>
            mounted &&
            ownerRevision == MiauCloud.localAccountRevision.value &&
            changed.every(
              (entry) => items.any(
                (item) =>
                    item.id == entry.id &&
                    encodeLibrary([item]) == savedById[item.id],
              ),
            );
        final targets = await chooseLocalEpubCleanup(
          changed,
          removingWorks: false,
          current: allCurrent,
        );
        await removeChosenLocalEpubs(
          targets,
          stillEligible: (_) => allCurrent(),
        );
      }
    }
    return saved;
  }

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
      items[items.indexOf(item)] = LibraryMutations.mergeMetadata(
        item,
        details,
      );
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

  Future<void> toggleFavorite(MediaEntry item) async {
    if (savingProgress) return;
    final index = items.indexOf(item);
    if (index < 0) return;
    final next = MediaEntry.fromJson(item.toJson())..favorite = !item.favorite;
    final saved = await persistOpenedEntry(
      index,
      next,
      undoMessage: 'Favorito atualizado',
    );
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
  }

  Future<void> addOnline() async {
    if (savingProgress) return;
    final selected = singleCategory(tab);
    var customBook = false;
    final category =
        selected ??
        await showDialog<MediaKind>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Categoria da obra'),
            children: [
              SimpleDialogOption(
                onPressed: () {
                  customBook = true;
                  Navigator.pop(context, MediaKind.book);
                },
                child: const Text('Adicionar livro manualmente'),
              ),
              for (final value in MediaKind.values)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, value),
                  child: Text(kinds[value.index]),
                ),
            ],
          ),
        );
    if (category == null || !mounted) return;
    if (customBook) {
      await edit(null, MediaKind.book);
      return;
    }
    var custom = false;
    final result = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (context) => CatalogScreen(
          kind: category,
          query: '',
          deferDetails: true,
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
    await edit(existing.isEmpty ? result : existing.first, null, null, true);
  }

  Future<void> remove(MediaEntry item) async {
    if (savingProgress) return;
    final ownerRevision = MiauCloud.localAccountRevision.value;
    final expected = encodeLibrary([item]);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir obra?'),
        content: Text(item.title),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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
    bool current() =>
        mounted &&
        !savingProgress &&
        ownerRevision == MiauCloud.localAccountRevision.value &&
        items.contains(item) &&
        encodeLibrary([item]) == expected;
    if (confirmed != true || !current()) return;
    final targets = await chooseLocalEpubCleanup(
      [item],
      removingWorks: true,
      current: current,
    );
    if (!current()) return;
    final saved = await commitCollectionChange(
      [...items]..remove(item),
      explicitNativeRemoval: true,
      undoMessage: 'Obra excluída',
    );
    if (saved) {
      await removeChosenLocalEpubs(
        targets,
        stillEligible: (target) =>
            ownerRevision == MiauCloud.localAccountRevision.value &&
            !items.any((entry) => entry.id == target.bookId),
      );
    }
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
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
              if (priceAlertsEnabled &&
                  item.status == MediaStatus.planned &&
                  steamPriceAppId(item) != null)
                ListTile(
                  leading: const Icon(Icons.notifications_active_outlined),
                  title: const Text('Alertas de preço'),
                  onTap: () => Navigator.pop(context, 'price-alert'),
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
      case 'price-alert':
        final current = items.where((work) => work.id == item.id).firstOrNull;
        if (current != null) await showPriceWatch(context, current);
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

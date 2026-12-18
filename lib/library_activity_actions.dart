part of 'main.dart';

extension _LibraryActivityActions on _LibraryScreenState {
  Future<void> correctActivity(MediaEntry item, ActivityRecord record) async {
    if (savingProgress) return;
    final selected = await showDatePicker(
      context: context,
      initialDate: record.at.toLocal(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now().isBefore(record.at)
          ? record.at.toLocal()
          : DateTime.now(),
    );
    if (selected == null || !mounted) return;
    final index = items.indexOf(item);
    final position = item.history.indexOf(record);
    if (index < 0 || position < 0) return;
    final next = MediaEntry.fromJson(item.toJson());
    final local = record.at.toLocal();
    next.history[position] = ActivityRecord(
      DateTime(
        selected.year,
        selected.month,
        selected.day,
        local.hour,
        local.minute,
      ),
      record.episode,
      record.label,
      minutes: record.minutes,
    );
    if (!mounted ||
        savingProgress ||
        index >= items.length ||
        !identical(items[index], item)) {
      return;
    }
    if (!await persistOpenedEntry(index, next, undoMessage: 'Data corrigida') &&
        mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
  }

  Future<void> editActivity(MediaEntry item, ActivityRecord record) async {
    if (savingProgress) return;
    final option = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Editar atividade'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'date'),
            child: const Text('Corrigir data'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'duration'),
            child: const Text('Registrar duração'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: Text(
              'Excluir registro',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (!mounted || option == null) return;
    if (option == 'date') {
      await correctActivity(item, record);
      return;
    }
    final index = items.indexOf(item);
    final position = item.history.indexOf(record);
    if (index < 0 || position < 0) return;
    final next = MediaEntry.fromJson(item.toJson());
    if (option == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Excluir registro do diário?'),
          content: const Text(
            'A atividade será removida das estatísticas, mas o progresso da obra será mantido.',
          ),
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
      if (!mounted || confirmed != true) return;
      next.history.removeAt(position);
    } else {
      final minutes = await showDurationDialog(context, record.minutes);
      if (!mounted || minutes == null) return;
      next.history[position] = ActivityRecord(
        record.at,
        record.episode,
        record.label,
        minutes: minutes == 0 ? null : minutes,
      );
    }
    if (!mounted ||
        savingProgress ||
        index >= items.length ||
        !identical(items[index], item)) {
      return;
    }
    if (!await persistOpenedEntry(
          index,
          next,
          undoMessage: 'Atividade atualizada',
        ) &&
        mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
  }

  Future<void> registerGameActivity(MediaEntry item) async {
    if (savingProgress) return;
    final choice = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: Duration(milliseconds: 220)),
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
                leading: const Icon(Icons.sports_esports_outlined),
                title: const Text('Registrar sessão'),
                subtitle: const Text('Continuar jogando'),
                onTap: () => Navigator.pop(context, false),
              ),
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('Zerei o jogo'),
                subtitle: const Text('Marcar como concluído'),
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    await advanceEntry(item, gameSession: !choice);
  }

  Future<void> advanceEntry(MediaEntry item, {bool gameSession = false}) async {
    if (savingProgress) return;
    final animate = item.episodic && !MediaQuery.disableAnimationsOf(context);
    int? minutes = item.episodic
        ? episodeRuntimes['${item.id}:${item.nextUnwatched}']
        : null;
    double? filmRating, episodeRating;
    var wantsReview = false;
    var activitySaved = false;
    final canReview = socialCatalogId(item).isNotEmpty;
    void requestReview() => wantsReview = true;
    final episode = item.episodic ? item.nextUnwatched : null;
    final snapshot = encodeLibrary([item]);
    if (item.kind == MediaKind.game) {
      final result = await showDurationDialog(context, null);
      if (!mounted || result == null) return;
      minutes = result == 0 ? null : result;
    } else if (item.kind == MediaKind.film) {
      filmRating = await showFilmExperienceDialog(
        context,
        item.rating,
        onReviewRequested: canReview ? requestReview : null,
      );
      if (!mounted || filmRating == null) return;
      // Record the known runtime automatically; no activity-time prompt.
      minutes = item.runtimeMinutes;
    } else if (episode != null && item.status != MediaStatus.completed) {
      episodeRating = await showFilmExperienceDialog(
        context,
        item.subRatings['episode:$episode'] ?? 0,
        onReviewRequested: canReview ? requestReview : null,
      );
      if (!mounted || episodeRating == null) return;
    }
    if (!mounted || savingProgress || encodeLibrary([item]) != snapshot) return;
    final previous = MediaEntry.fromJson(item.toJson());
    final index = items.indexOf(item);
    if (index < 0) return;
    final next = LibraryMutations.recordActivity(
      item,
      DateTime.now(),
      gameSession: gameSession,
      minutes: minutes,
      quickRating: filmRating ?? episodeRating,
    );
    if (!mounted || savingProgress || !items.contains(item)) return;
    rebuild(() => savingProgress = true);
    try {
      if (!await writeEntry(index, next)) {
        throw StateError('Falha ao salvar');
      }
      if (!mounted) return;
      unawaited(miauHaptic(view.prefs));
      if (animate && next.progress > previous.progress) {
        rebuild(() {
          confirmingEpisodeId = item.id;
          revealedId = null;
        });
        await WidgetsBinding.instance.endOfFrame;
        await Future<void>.delayed(episodeConfirmationDuration);
        if (!mounted) return;
      }
      rebuild(() {
        items[index] = next;
        confirmingEpisodeId = null;
      });
      activitySaved = true;
      await calendar.schedule(items);
      if (!mounted) return;
      refreshCalendar(force: true);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            persist: false,
            showCloseIcon: true,
            duration: const Duration(seconds: 5),
            content: Row(
              children: [
                Expanded(
                  child: Text(
                    gameSession
                        ? 'Sessão de jogo registrada!'
                        : item.episodic
                        ? 'Episódio assistido!'
                        : item.kind == MediaKind.film
                        ? 'Filme assistido!'
                        : 'Progresso salvo!',
                  ),
                ),
                if (next.history.length > previous.history.length)
                  IconButton(
                    tooltip: 'Compartilhar atividade',
                    color: Theme.of(context).colorScheme.onInverseSurface,
                    icon: const Icon(Icons.share_outlined),
                    onPressed: () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      openShareCard(context, next, record: next.history.last);
                    },
                  ),
              ],
            ),
            action: SnackBarAction(
              label: 'Desfazer',
              onPressed: () async {
                if (!mounted || savingProgress || !items.contains(next)) return;
                final position = items.indexOf(next);
                rebuild(() => savingProgress = true);
                try {
                  if (await writeEntry(position, previous) && mounted) {
                    rebuild(() => items[position] = previous);
                    await calendar.schedule(items);
                    refreshCalendar(force: true);
                  }
                } finally {
                  if (mounted) rebuild(() => savingProgress = false);
                }
              },
            ),
          ),
        );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(AppFailure.storageMessage)),
        );
      }
    } finally {
      if (mounted) {
        rebuild(() {
          savingProgress = false;
          confirmingEpisodeId = null;
        });
      }
    }
    if (wantsReview && activitySaved && mounted) {
      final number = episode ?? 0;
      await openCommunityReviewComposer(
        context,
        next,
        episode: number,
        onSyncReview: syncCommunityWork,
        onSaveReview: (_, text, isPrivate) async {
          if (!mounted || savingProgress) return false;
          final position = items.indexWhere((entry) => entry.id == next.id);
          if (position < 0) return false;
          final live = items[position];
          if (number != 0) {
            final key = 'episode:$number';
            return saveEpisodeReaction(
              live.id,
              number,
              live.subRatings[key] ?? 0,
              text,
              live.subEmotions[key] ?? '',
              isPrivate,
            );
          }
          final updated = MediaEntry.fromJson(live.toJson())
            ..review = text
            ..privateReview = isPrivate;
          return persistOpenedEntry(position, updated);
        },
      );
    }
  }
}

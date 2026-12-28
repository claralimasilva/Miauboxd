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
    final canReview =
        socialCatalogId(item).isNotEmpty || localReviewMediaScope() != null;
    void requestReview() => wantsReview = true;
    final episode = item.episodic ? item.nextUnwatched : null;
    // A rating dialog can outlive a refresh of the Home list. Bind it to
    // one local work and exact activity snapshot, never to an old object.
    final accountRevision = MiauCloud.localAccountRevision.value;
    final owner = view.prefs.getString(cloudLocalOwnerKey);
    bool sameAccount() =>
        mounted &&
        owner == view.prefs.getString(cloudLocalOwnerKey) &&
        accountRevision == MiauCloud.localAccountRevision.value;
    String activitySnapshot(MediaEntry entry) {
      final data = entry.toJson();
      if (episode != null) {
        // Presentation-only metadata can be enriched without changing the
        // chosen episode, identity, history or existing personal rating.
        for (final key in const [
          'poster',
          'synopsis',
          'externalRating',
          'releaseYear',
          'runtimeMinutes',
          'genres',
        ]) {
          data.remove(key);
        }
      }
      return jsonEncode(data);
    }

    final snapshot = activitySnapshot(item);
    final startingIndex = items.indexWhere((entry) => entry.id == item.id);
    if (startingIndex < 0 ||
        items.where((entry) => entry.id == item.id).take(2).length != 1 ||
        activitySnapshot(items[startingIndex]) != snapshot) {
      return;
    }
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
      // Reserve the mutation while the modal is open so a background
      // action cannot steal the first confirmed Home action.
      rebuild(() => savingProgress = true);
      try {
        episodeRating = await showFilmExperienceDialog(
          context,
          item.subRatings['episode:$episode'] ?? 0,
          episode: episode,
          workTitle: [
            item.title,
            ?EpisodeCache(view.prefs).seasonLabel(item, episode),
          ].join(' · '),
          onReviewRequested: canReview ? requestReview : null,
        );
      } finally {
        if (mounted) rebuild(() => savingProgress = false);
      }
      if (!mounted || episodeRating == null) return;
    }
    if (!mounted) return;
    final index = items.indexWhere((entry) => entry.id == item.id);
    if (savingProgress ||
        !sameAccount() ||
        index < 0 ||
        items.where((entry) => entry.id == item.id).take(2).length != 1 ||
        activitySnapshot(items[index]) != snapshot) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'A obra mudou enquanto você avaliava. Confira o progresso e tente novamente.',
          ),
        ),
      );
      return;
    }
    final live = items[index];
    final previous = MediaEntry.fromJson(live.toJson());
    final next = LibraryMutations.recordActivity(
      live,
      DateTime.now(),
      gameSession: gameSession,
      minutes: minutes,
      quickRating: filmRating ?? episodeRating,
    );
    if (!mounted || savingProgress || !identical(items[index], live)) return;
    final beforeCommit = encodeLibrary([live]);
    final afterCommit = encodeLibrary([next]);
    // Even a successful writer can outlive a local account switch or list
    // refresh. Never apply a saved snapshot to a stale address or newer work.
    int exactPosition(String expected) {
      if (!sameAccount()) return -1;
      final candidates = items.indexed
          .where((entry) => entry.$2.id == next.id)
          .take(2)
          .toList();
      if (candidates.length != 1) return -1;
      final candidate = candidates.single;
      return encodeLibrary([candidate.$2]) == expected ? candidate.$1 : -1;
    }

    bool compatibleAfterWrite() =>
        exactPosition(beforeCommit) >= 0 || exactPosition(afterCommit) >= 0;

    rebuild(() => savingProgress = true);
    try {
      if (!await writeEntry(index, next)) {
        throw StateError('Falha ao salvar');
      }
      if (!compatibleAfterWrite()) return;
      unawaited(miauHaptic(view.prefs));
      if (animate && next.progress > previous.progress) {
        rebuild(() {
          confirmingEpisodeId = item.id;
          revealedId = null;
        });
        await WidgetsBinding.instance.endOfFrame;
        await Future<void>.delayed(episodeConfirmationDuration);
        if (!compatibleAfterWrite()) return;
      }
      final position = exactPosition(beforeCommit);
      if (position < 0 && exactPosition(afterCommit) < 0) return;
      rebuild(() {
        if (position >= 0) items[position] = next;
        confirmingEpisodeId = null;
      });
      activitySaved = true;
      try {
        await calendar.schedule(items);
        if (exactPosition(afterCommit) >= 0) refreshCalendar(force: true);
      } catch (_) {
        // The progress was saved; calendar failure must not hide confirmation.
      }
      if (exactPosition(afterCommit) < 0 || !mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          miauActionSnackBar(
            context,
            duration: const Duration(seconds: 5),
            message: gameSession
                ? 'Sessão de jogo registrada!'
                : item.episodic
                ? 'Episódio assistido!'
                : item.kind == MediaKind.film
                ? 'Filme assistido!'
                : 'Progresso salvo!',
            onShare: next.history.length > previous.history.length
                ? () {
                    if (exactPosition(afterCommit) < 0 || !mounted) return;
                    unawaited(
                      openShareCard(context, next, record: next.history.last),
                    );
                  }
                : null,
            onUndo: () async {
              if (!mounted || savingProgress) return;
              final position = exactPosition(afterCommit);
              if (position < 0) return;
              rebuild(() => savingProgress = true);
              try {
                if (await writeEntry(position, previous)) {
                  final undoPosition = exactPosition(afterCommit);
                  if (undoPosition < 0 && exactPosition(beforeCommit) < 0) {
                    return;
                  }
                  if (undoPosition >= 0) {
                    rebuild(() => items[undoPosition] = previous);
                  }
                  await calendar.schedule(items);
                  if (exactPosition(beforeCommit) >= 0) {
                    refreshCalendar(force: true);
                  }
                }
              } finally {
                if (mounted) rebuild(() => savingProgress = false);
              }
            },
          ),
        );
    } catch (_) {
      if (sameAccount() && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(AppFailure.storageMessage)),
        );
      }
    } finally {
      if (mounted) {
        rebuild(() {
          savingProgress = false;
          if (confirmingEpisodeId == item.id) confirmingEpisodeId = null;
        });
      }
    }
    if (wantsReview &&
        activitySaved &&
        exactPosition(afterCommit) >= 0 &&
        mounted) {
      final number = episode ?? 0;
      var reviewExpected = afterCommit;
      String? pendingReview;
      bool reviewCurrent() {
        final pending = pendingReview;
        return exactPosition(reviewExpected) >= 0 ||
            (pending != null && exactPosition(pending) >= 0);
      }

      final mediaScope = localReviewMediaScope(route: reviewCurrent);

      Future<bool> saveQuickReview(
        String text,
        bool isPrivate, {
        LocalReviewMediaChange? media,
      }) async {
        if (!mounted || savingProgress || pendingReview != null) return false;
        final position = exactPosition(reviewExpected);
        if (position < 0) return false;
        final live = items[position];
        final MediaEntry? updated;
        if (number != 0) {
          final key = 'episode:$number';
          updated = LibraryMutations.episodeReaction(
            live,
            number,
            live.subRatings[key] ?? 0,
            text,
            live.subEmotions[key] ?? '',
            privateReview: isPrivate,
          );
        } else {
          updated = MediaEntry.fromJson(live.toJson())
            ..review = text
            ..privateReview = isPrivate;
        }
        if (updated == null) return false;
        final savedEntry = updated;
        final expected = encodeLibrary([savedEntry]);
        pendingReview = expected;
        rebuild(() => savingProgress = true);
        try {
          if (!await writeEntry(position, savedEntry, media: media)) {
            return false;
          }
          final oldPosition = exactPosition(reviewExpected);
          if (oldPosition < 0 && exactPosition(expected) < 0) return false;
          if (oldPosition >= 0) {
            rebuild(() => items[oldPosition] = savedEntry);
          }
          reviewExpected = expected;
          return true;
        } finally {
          pendingReview = null;
          if (mounted) rebuild(() => savingProgress = false);
        }
      }

      await openCommunityReviewComposer(
        context,
        next,
        episode: number,
        onSyncReview: (user) =>
            reviewCurrent() ? syncCommunityWork(user) : Future.value(false),
        localMediaScope: mediaScope,
        onSaveLocalMedia: mediaScope == null
            ? null
            : (_, text, isPrivate, _, media) =>
                  saveQuickReview(text, isPrivate, media: media),
        onSaveReview: (_, text, isPrivate) => saveQuickReview(text, isPrivate),
      );
    }
  }
}

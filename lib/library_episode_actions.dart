part of 'main.dart';

extension _LibraryEpisodeActions on _LibraryScreenState {
  Future<void> manageEpisodes(MediaEntry item) async {
    if (savingProgress) return;
    final next = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (_) => EpisodeListPage(
          entry: item,
          prefs: view.prefs,
          onMissingCommunityWork: syncCommunityWork,
        ),
      ),
    );
    if (next == null || !mounted) return;
    final index = items.indexWhere((entry) => entry.id == next.id);
    if (index < 0) return;
    if (!await persistOpenedEntry(
          index,
          next,
          undoMessage: 'Episódios salvos',
        ) &&
        mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
  }

  Future<bool> markOpenedEpisode(
    String id,
    int number,
    int? minutes,
    bool value,
  ) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final current = items[index];
    if (current.watchedEpisodes.contains(number) == value) return true;
    final next = MediaEntry.fromJson(current.toJson());
    next.setEpisodeWatched(
      number,
      value,
      at: DateTime.now(),
      minutes: minutes ?? episodeRuntimes['$id:$number'],
    );
    if (next.watchedEpisodes.contains(number) != value) return false;
    return persistOpenedEntry(index, next, undoMessage: 'Progresso atualizado');
  }

  Future<bool> saveEpisodeFavorite(String id, int number, bool value) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final next = MediaEntry.fromJson(items[index].toJson());
    next.setEpisodeFavorite(number, value);
    if (next.favoriteEpisodes.contains(number) != value) return false;
    return persistOpenedEntry(index, next, undoMessage: 'Favorito atualizado');
  }

  Future<bool> saveEpisodeReaction(
    String id,
    int number,
    double rating,
    String review,
    String emotion,
    bool privateReview, {
    LocalReviewMediaChange? media,
  }) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0 || !items[index].watchedEpisodes.contains(number)) {
      return false;
    }
    final next = LibraryMutations.episodeReaction(
      items[index],
      number,
      rating,
      review,
      emotion,
      privateReview: privateReview,
    );
    if (next == null) return false;
    return persistOpenedEntry(index, next, media: media);
  }

  Future<bool> persistOpenedEntry(
    int index,
    MediaEntry next, {
    String? undoMessage,
    LocalReviewMediaChange? media,
  }) async {
    if (!mounted || savingProgress) return false;
    rebuild(() => savingProgress = true);
    try {
      if (!await writeEntry(index, next, media: media)) {
        return false;
      }
      if (!mounted) return true;
      final previous = items[index];
      rebuild(() => items[index] = next);
      if (undoMessage != null) {
        unawaited(miauHaptic(view.prefs));
        offerEntryUndo(previous, next, undoMessage);
      }
      try {
        if (next.episodic &&
            (previous.status != next.status ||
                previous.progress != next.progress ||
                previous.nextUnwatched != next.nextUnwatched)) {
          await calendar.schedule(items);
          refreshCalendar();
        }
      } catch (_) {
        // The activity was saved even if notification scheduling fails.
      }
      return true;
    } finally {
      if (mounted) rebuild(() => savingProgress = false);
    }
  }

  MediaEntry? readEpisodeEntry(String id) =>
      items.where((entry) => entry.id == id).firstOrNull;

  Future<bool> restoreEpisodeEntry(MediaEntry previous) async {
    final index = items.indexWhere((entry) => entry.id == previous.id);
    if (index < 0) return false;
    return persistOpenedEntry(index, previous);
  }

  /// Lists hold a copy of the library, so the work is read again here.
  Future<void> openActivityEpisode(MediaEntry entry, int episode) async {
    final current = readEpisodeEntry(entry.id);
    if (current == null || !current.episodic || episode <= 0) {
      return edit(current ?? entry);
    }
    await openHomeEpisode(current, initialEpisode: episode);
  }

  Future<void> openHomeEpisode(MediaEntry item, {int? initialEpisode}) async {
    final client = ApiCacheClient(http.Client(), view.prefs);
    Future<EpisodeInfo?> load() async {
      try {
        final key = item.kind == MediaKind.series
            ? await storage.read(key: 'tmdb') ?? ''
            : '';
        final info = await nextEpisode(
          Catalog(client),
          item,
          tmdb: key,
          episodeNumber: initialEpisode,
        );
        if (info?.minutes != null && info!.minutes! > 0) {
          episodeRuntimes['${item.id}:${initialEpisode ?? item.nextUnwatched}'] =
              info.minutes!;
        }
        return info;
      } catch (_) {
        return null;
      }
    }

    try {
      await openEpisodeDetails(
        context,
        item,
        load(),
        initialEpisode: initialEpisode,
        prefs: view.prefs,
        loadEpisode: (number) async {
          try {
            final key = item.kind == MediaKind.series
                ? await storage.read(key: 'tmdb') ?? ''
                : '';
            return await nextEpisode(
              Catalog(client),
              item,
              tmdb: key,
              episodeNumber: number,
            );
          } catch (_) {
            return null;
          }
        },
        onMissingCommunityWork: syncCommunityWork,
        reviewAttachmentsEnabled: true,
        localMediaScope: localReviewMediaScope(),
        onLocalMediaReaction:
            (number, rating, review, emotion, privateReview, media) =>
                saveEpisodeReaction(
                  item.id,
                  number,
                  rating,
                  review,
                  emotion,
                  privateReview,
                  media: media,
                ),
        readCurrent: () => readEpisodeEntry(item.id),
        restoreSnapshot: restoreEpisodeEntry,
        onOpenDetails: () => manageEpisodes(item),
        onWatched: (number, minutes, value) =>
            markOpenedEpisode(item.id, number, minutes, value),
        onFavorite: (number, value) =>
            saveEpisodeFavorite(item.id, number, value),
        onReaction: (number, rating, review, emotion, privateReview) =>
            saveEpisodeReaction(
              item.id,
              number,
              rating,
              review,
              emotion,
              privateReview,
            ),
      );
    } finally {
      client.close();
    }
  }
}

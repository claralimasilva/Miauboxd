part of 'main.dart';

extension _LibraryEpisodeActions on _LibraryScreenState {
  Future<void> manageEpisodes(MediaEntry item) async {
    if (savingProgress) return;
    final next = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (_) => EpisodeListPage(entry: item, prefs: view.prefs),
      ),
    );
    if (next == null || !mounted) return;
    final index = items.indexWhere((entry) => entry.id == next.id);
    if (index < 0) return;
    if (await writeEntry(index, next)) {
      if (mounted) {
        rebuild(() => items[index] = next);
        await calendar.schedule(items);
        refreshCalendar(force: true);
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar os episódios.')),
      );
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
    return persistOpenedEntry(index, next);
  }

  Future<bool> saveEpisodeFavorite(String id, int number, bool value) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final next = MediaEntry.fromJson(items[index].toJson());
    next.setEpisodeFavorite(number, value);
    if (next.favoriteEpisodes.contains(number) != value) return false;
    return persistOpenedEntry(index, next);
  }

  Future<bool> saveEpisodeReaction(
    String id,
    int number,
    double rating,
    String review,
    String emotion,
  ) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0 || !items[index].watchedEpisodes.contains(number)) {
      return false;
    }
    final next = MediaEntry.fromJson(items[index].toJson());
    final key = 'episode:$number';
    if (rating == 0) {
      next.subRatings.remove(key);
    } else {
      next.subRatings[key] = rating;
    }
    if (review.isEmpty) {
      next.subReviews.remove(key);
    } else {
      next.subReviews[key] = review;
    }
    if (emotion.isEmpty) {
      next.subEmotions.remove(key);
    } else {
      next.subEmotions[key] = emotion;
    }
    return persistOpenedEntry(index, next);
  }

  Future<bool> persistOpenedEntry(int index, MediaEntry next) async {
    if (!mounted || savingProgress) return false;
    rebuild(() => savingProgress = true);
    try {
      if (!await writeEntry(index, next)) {
        return false;
      }
      if (!mounted) return true;
      final previous = items[index];
      rebuild(() => items[index] = next);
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
        onOpenDetails: () => manageEpisodes(item),
        onWatched: (number, minutes, value) =>
            markOpenedEpisode(item.id, number, minutes, value),
        onFavorite: (number, value) =>
            saveEpisodeFavorite(item.id, number, value),
        onReaction: (number, rating, review, emotion) =>
            saveEpisodeReaction(item.id, number, rating, review, emotion),
      );
    } finally {
      client.close();
    }
  }
}

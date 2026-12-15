part of 'library.dart';

extension _MediaEpisodeProgress on MediaEntry {
  bool get episodic => kind == MediaKind.series || kind == MediaKind.anime;

  int get nextUnwatched {
    var number = 1;
    while (watchedEpisodes.contains(number)) {
      number++;
    }
    return number;
  }

  void setEpisodeFavorite(int number, bool value) {
    if (!episodic || number < 1) return;
    if (value) {
      if (total > 0 && number > total) return;
      favoriteEpisodes.add(number);
    } else {
      favoriteEpisodes.remove(number);
    }
  }

  void syncEpisodeProgress() {
    progress = watchedEpisodes.length;
    status = total > 0 && progress >= total
        ? MediaStatus.completed
        : MediaStatus.active;
  }

  void setEpisodeWatched(
    int number,
    bool watched, {
    DateTime? at,
    int? minutes,
  }) {
    if (!episodic || number < 1 || (total > 0 && number > total)) return;
    if (watched) {
      if (watchedEpisodes.add(number) && at != null) {
        history.add(
          ActivityRecord(
            at,
            number,
            history.any((record) => record.episode == number)
                ? 'Episódio $number reassistido'
                : 'Episódio $number assistido',
            minutes: minutes != null && minutes > 0 ? minutes : null,
          ),
        );
      }
    } else {
      watchedEpisodes.remove(number);
    }
    syncEpisodeProgress();
  }

  void markEpisodes(Iterable<int> numbers) {
    for (final number in numbers) {
      setEpisodeWatched(number, true);
    }
  }

  /// Clear only the selected episodes, preserving historical activity and feedback.
  void unmarkEpisodes(Iterable<int> numbers) {
    if (!episodic) return;
    final changed = numbers.toSet().intersection(watchedEpisodes);
    if (changed.isEmpty) return;
    watchedEpisodes.removeAll(changed);
    syncEpisodeProgress();
  }

  void startRewatch() {
    if (!episodic) return;
    watchedEpisodes.clear();
    syncEpisodeProgress();
  }

}

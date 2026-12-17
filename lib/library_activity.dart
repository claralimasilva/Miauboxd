part of 'library.dart';

extension _MediaActivity on MediaEntry {
  void advance() {
    if (status == MediaStatus.completed || isSoftware) return;
    if (episodic) {
      setEpisodeWatched(nextUnwatched, true);
    } else {
      status = MediaStatus.completed;
    }
  }

  void recordActivity(DateTime at, {bool gameSession = false}) {
    if (isSoftware) return;
    if (gameSession &&
        kind == MediaKind.game &&
        status != MediaStatus.completed) {
      status = MediaStatus.active;
      history.add(ActivityRecord(at, null, 'Jogou'));
      return;
    }
    if (status == MediaStatus.completed) {
      if (kind == MediaKind.film) {
        history.add(ActivityRecord(at, null, 'Filme reassistido'));
      }
      return;
    }
    if (episodic) {
      setEpisodeWatched(nextUnwatched, true, at: at);
    } else {
      advance();
      history.add(
        ActivityRecord(
          at,
          null,
          kind == MediaKind.game ? 'Jogo concluído' : 'Filme assistido',
        ),
      );
    }
  }
}

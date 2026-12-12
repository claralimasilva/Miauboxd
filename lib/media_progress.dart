class MediaProgress {
  MediaProgress({required this.total, this.watched = 0}) {
    if (total < 0 || watched < 0 || watched > total) {
      throw ArgumentError('Progresso inválido');
    }
  }

  final int total;
  final int watched;

  bool get completed => total > 0 && watched == total;
  double get fraction => total == 0 ? 0 : watched / total;

  MediaProgress advance() => MediaProgress(
    total: total,
    watched: watched < total ? watched + 1 : watched,
  );

  MediaProgress undo() =>
      MediaProgress(total: total, watched: watched > 0 ? watched - 1 : 0);
}

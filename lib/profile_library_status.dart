import 'library.dart';

String profileStatusLabel(MediaStatus? status) => switch (status) {
  MediaStatus.active => 'Em progresso',
  MediaStatus.planned => 'Quero começar',
  MediaStatus.completed => 'Concluído',
  MediaStatus.paused => 'Pausado',
  MediaStatus.dropped => 'Abandonado',
  MediaStatus.notGame => 'Não é um jogo',
  null => 'Favoritos',
};

String? profileCategoryStatus(MediaStatus? status, MediaKind kind) =>
    switch ((status, kind)) {
      (MediaStatus.active, MediaKind.book) => 'Lendo',
      (MediaStatus.active, MediaKind.game) => 'Jogando',
      (MediaStatus.active, _) => 'Assistindo',
      (MediaStatus.planned, MediaKind.book) => 'Quero ler',
      (MediaStatus.planned, MediaKind.game) => 'Quero jogar',
      (MediaStatus.planned, _) => 'Quero assistir',
      (MediaStatus.completed, MediaKind.book) => 'Lido',
      (MediaStatus.completed, MediaKind.game) => 'Jogado',
      (MediaStatus.completed, _) => 'Assistido',
      _ => null,
    };

String profileCategoryCount(MediaStatus? status, MediaKind kind, int total) {
  final label = profileCategoryStatus(status, kind);
  final count = total == 1 ? '1 obra' : '$total obras';
  return label == null ? count : '$label · $count';
}

import 'package:flutter/material.dart';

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

class ProfileMoreFilters extends StatelessWidget {
  const ProfileMoreFilters({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      icon: const Icon(Icons.tune_rounded),
      label: const Text('Mais filtros'),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (context) => FractionallySizedBox(
          heightFactor: .82,
          child: SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Mais filtros da biblioteca',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                ...children,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'library.dart';

class MiauEmptyLibrary extends StatelessWidget {
  const MiauEmptyLibrary({
    super.key,
    this.kind,
    required this.tab,
    this.favorites = false,
  });

  final MediaKind? kind;
  final int tab;
  final bool favorites;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = favorites
        ? Icons.favorite_outline
        : switch (kind) {
            MediaKind.series => Icons.tv_rounded,
            MediaKind.film => Icons.movie_outlined,
            MediaKind.anime => Icons.auto_awesome_outlined,
            MediaKind.game => Icons.sports_esports_outlined,
            null => Icons.video_library_outlined,
          };
    final category = switch (kind) {
      MediaKind.series => 'séries',
      MediaKind.film => 'filmes',
      MediaKind.anime => 'animes',
      MediaKind.game => 'jogos',
      null => 'obras',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            excludeSemantics: true,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 108,
                  height: 108,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.primaryContainer,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Image.asset('assets/icon.png', fit: BoxFit.contain),
                  ),
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: CircleAvatar(
                    backgroundColor: colors.secondaryContainer,
                    foregroundColor: colors.onSecondaryContainer,
                    child: Icon(icon),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Sua lista está vazia.',
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            favorites
                ? 'Favorite suas obras e episódios para encontrá-los aqui.'
                : tab == 3
                ? 'Suas atividades de $category aparecerão aqui.'
                : 'Encontre $category em Descobrir e adicione à sua lista.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

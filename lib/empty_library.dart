// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'library.dart';

/// Category illustrations are bundled with the other assets at the root.
String? emptyLibraryArtwork(MediaKind? kind, {bool favorites = false}) =>
    favorites
    ? null
    : switch (kind) {
        MediaKind.series => 'assets/empty_series.png',
        MediaKind.film => 'assets/empty_films.png',
        MediaKind.anime => 'assets/empty_anime.png',
        MediaKind.game => 'assets/empty_games.png',
        MediaKind.book => null,
        null => null,
      };

class MiauEmptyLibrary extends StatelessWidget {
  const MiauEmptyLibrary({
    super.key,
    this.kind,
    required this.tab,
    this.favorites = false,
    this.categoryLabel,
    this.iconOverride,
  });

  final MediaKind? kind;
  final int tab;
  final bool favorites;
  final String? categoryLabel;
  final IconData? iconOverride;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = favorites
        ? Icons.favorite_outline
        : iconOverride ??
              switch (kind) {
                MediaKind.series => Icons.tv_rounded,
                MediaKind.film => Icons.movie_outlined,
                MediaKind.anime => Icons.auto_awesome_outlined,
                MediaKind.game => Icons.sports_esports_outlined,
                MediaKind.book => Icons.menu_book_outlined,
                null => Icons.video_library_outlined,
              };
    final category =
        categoryLabel ??
        switch (kind) {
          MediaKind.series => 'séries',
          MediaKind.film => 'filmes',
          MediaKind.anime => 'animes',
          MediaKind.game => 'jogos',
          MediaKind.book => 'livros',
          null => 'obras',
        };
    final artwork = emptyLibraryArtwork(kind, favorites: favorites);
    final fallback = Semantics(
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
              child: Image.asset(
                'assets/icon.png',
                cacheWidth: 320,
                fit: BoxFit.contain,
              ),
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
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (artwork != null)
            Image.asset(
              artwork,
              width: 156,
              height: 156,
              fit: BoxFit.contain,
              cacheWidth: 512,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            )
          else
            fallback,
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

part of 'main.dart';

extension _LibraryDiary on _LibraryScreenState {
  Widget smallPoster(MediaEntry item) => SizedBox(
    width: 40,
    height: 56,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: libraryEpubCover(
        item,
        MediaPoster(url: item.poster, height: 56, kind: item.kind),
      ),
    ),
  );

  Widget activityCard(MediaEntry item, ActivityRecord record) => ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    leading: smallPoster(item),
    title: Text(
      item.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleSmall,
    ),
    subtitle: Text(
      '${record.label} · ${MaterialLocalizations.of(context).formatShortDate(record.at.toLocal())}${record is MiauyomiChapterRead
          ? ' · Miauyomi'
          : record.minutes == null
          ? ''
          : ' · ${record.minutes} min'}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: record is MiauyomiChapterRead
        ? null
        : PopupMenuButton<String>(
            tooltip: 'Ações da atividade',
            onSelected: (value) {
              if (value == 'share') {
                openShareCard(context, item, record: record);
              } else if (value == 'achievements') {
                showGameAchievements(item);
              } else {
                editActivity(item, record);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'share',
                child: Text('Compartilhar atividade'),
              ),
              const PopupMenuItem(
                value: 'edit',
                child: Text('Editar atividade'),
              ),
              if (hasGameAchievements(item))
                const PopupMenuItem(
                  value: 'achievements',
                  child: Text('Conquistas e troféus'),
                ),
            ],
          ),
    onTap: () =>
        item.kind == MediaKind.game ? openGameTime(item.id) : edit(item),
    onLongPress: record is MiauyomiChapterRead
        ? null
        : () => editActivity(item, record),
  );

  Widget compactDiaryEntry(MediaEntry item) => _RevealCardBuilder(
    key: ValueKey('reveal-${item.id}'),
    notifier: revealedCard,
    id: item.id,
    builder: (revealed) => TapRegion(
      onTapOutside: (_) {
        if (revealed) revealedId = null;
      },
      child: GestureDetector(
        key: ValueKey('diary-${item.id}'),
        onHorizontalDragStart: (_) => cardDrag = 0,
        onHorizontalDragUpdate: (details) => cardDrag += details.delta.dx,
        onHorizontalDragCancel: () => cardDrag = 0,
        onHorizontalDragEnd: (details) {
          if (savingProgress) return;
          final velocity = details.primaryVelocity ?? 0;
          if (cardDrag < -48 || (cardDrag < -12 && velocity < -300)) {
            revealedId = item.id;
          } else if (cardDrag > 32 || (cardDrag > 12 && velocity > 300)) {
            revealedId = null;
          }
          cardDrag = 0;
        },
        child: Stack(
          clipBehavior: Clip.hardEdge,
          alignment: Alignment.centerRight,
          children: [
            if (revealed)
              IconButton(
                tooltip: 'Excluir obra',
                onPressed: savingProgress ? null : () => remove(item),
                style: IconButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                icon: Icon(const UIconsRR().trash),
              ),
            AnimatedSlide(
              curve: Curves.easeOutCubic,
              offset: revealed ? const Offset(-.20, 0) : Offset.zero,
              duration: Duration(
                milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220,
              ),
              child: Material(
                color:
                    Theme.of(context).cardTheme.color ??
                    Theme.of(context).colorScheme.surface,
                child: ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  leading: smallPoster(item),
                  title: Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (item.episodic)
                        Text(
                          '${item.progress}/${item.total == 0 ? '?' : item.total} episódios',
                        ),
                      if (item.bookProgressLabel case final label?) Text(label),
                      if (item.rating > 0)
                        RatingStars(rating: item.rating, size: 14),
                      if (!item.episodic && item.rating == 0)
                        Text(statusLabel(item.kind, item.status)),
                      if (item.kind == MediaKind.game)
                        GameSourceLabels(entry: item),
                      if (item.playStation.isNotEmpty)
                        Text(
                          playStationSummary(item.playStation.values),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (item.steamMinutes != null)
                        Text(
                          'Steam: ${item.steamMinutes! ~/ 60}h ${item.steamMinutes! % 60}min',
                        ),
                      if (item.steamAchievements != null)
                        Text(
                          '${item.steamUnlocked ?? 0}/${item.steamAchievements} conquistas',
                        ),
                    ],
                  ),
                  onTap: () {
                    if (savingProgress) return;
                    if (revealed) {
                      revealedId = null;
                    } else {
                      if (item.kind == MediaKind.game) {
                        openGameTime(item.id);
                      } else {
                        edit(item);
                      }
                    }
                  },
                  onLongPress: savingProgress
                      ? null
                      : () => showWorkActions(item),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'Ações da obra',
                    enabled: !savingProgress,
                    onSelected: (value) {
                      switch (value) {
                        case 'rewatch':
                          advanceEntry(item);
                        case 'edit':
                          edit(item);
                        case 'metadata':
                          refreshMetadata(item);
                        case 'episodes':
                          manageEpisodes(item);
                        case 'achievements':
                          showGameAchievements(item);
                        case 'favorite':
                          toggleFavorite(item);
                        case 'delete':
                          remove(item);
                        case 'share':
                          openShareCard(context, item);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Detalhes da obra'),
                      ),
                      if (item.kind == MediaKind.film &&
                          item.status == MediaStatus.completed)
                        const PopupMenuItem(
                          value: 'rewatch',
                          child: Text('Registrar nova sessão de filme'),
                        ),
                      if (item.source.isNotEmpty)
                        const PopupMenuItem(
                          value: 'metadata',
                          child: Text('Atualizar metadados'),
                        ),
                      if (hasGameAchievements(item))
                        const PopupMenuItem(
                          value: 'achievements',
                          child: Text('Conquistas e troféus'),
                        ),
                      if (item.episodic)
                        const PopupMenuItem(
                          value: 'episodes',
                          child: Text('Temporadas e episódios'),
                        ),
                      PopupMenuItem(
                        value: 'favorite',
                        child: Text(
                          item.favorite
                              ? 'Remover dos favoritos'
                              : 'Adicionar aos favoritos',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'share',
                        child: Text('Compartilhar card'),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Excluir obra'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget sectionHeading(String label, int count) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 4),
    child: Text(
      '$label ($count)',
      style: Theme.of(context).textTheme.titleMedium,
    ),
  );
}

part of 'main.dart';

extension _LibraryCards on _LibraryScreenState {
  BuildContext get context => viewContext;
  Widget desktopPosterCard(MediaEntry item) => Card(
    key: ValueKey('desktop-work-${item.id}'),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: savingProgress ? null : () => edit(item),
      onLongPress: savingProgress ? null : () => showWorkActions(item),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            libraryEpubCover(
              item,
              MediaPoster(url: item.poster, height: 150, kind: item.kind),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: Text(
                item.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Text(
              statusLabel(item.kind, item.status),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            IconButton(
              tooltip: 'Opções da obra',
              onPressed: savingProgress ? null : () => showWorkActions(item),
              icon: const Icon(Icons.more_horiz_rounded),
            ),
          ],
        ),
      ),
    ),
  );

  Widget entryCard(
    MediaEntry item, {
    bool home = false,
    required int heroScope,
  }) => _RevealCardBuilder(
    key: ValueKey('reveal-${item.id}'),
    notifier: revealedCard,
    id: item.id,
    builder: (revealed) => TapRegion(
      onTapOutside: (_) {
        if (revealed) revealedId = null;
      },
      child: GestureDetector(
        key: ValueKey(item.id),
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
              child: Card(
                margin: const EdgeInsets.only(top: 8),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: savingProgress
                      ? null
                      : () {
                          if (revealed) {
                            revealedId = null;
                          } else if (home && item.kind == MediaKind.book) {
                            openHomeBook(
                              item,
                              'library-cover:$heroScope:${item.id}',
                            );
                          } else if (home &&
                              item.episodic &&
                              item.status == MediaStatus.active) {
                            openHomeEpisode(item);
                          } else if (item.kind == MediaKind.game) {
                            openGameTime(item.id);
                          } else {
                            edit(
                              item,
                              null,
                              'library-cover:$heroScope:${item.id}',
                            );
                          }
                        },
                  onLongPress: savingProgress
                      ? null
                      : () => showWorkActions(item),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 116),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Semantics(
                            label: home && item.kind == MediaKind.book
                                ? 'Abrir ${item.title}'
                                : 'Abrir detalhes de ${item.title}',
                            button: true,
                            enabled: !savingProgress,
                            child: InkWell(
                              onTap: savingProgress
                                  ? null
                                  : () {
                                      final tag =
                                          'library-cover:$heroScope:${item.id}';
                                      if (home && item.kind == MediaKind.book) {
                                        openHomeBook(item, tag);
                                      } else {
                                        edit(item, null, tag);
                                      }
                                    },
                              child: HeroMode(
                                enabled:
                                    heroScope == tab &&
                                    !MediaQuery.disableAnimationsOf(context),
                                child: Hero(
                                  tag: 'library-cover:$heroScope:${item.id}',
                                  child: libraryEpubCover(
                                    item,
                                    MediaPoster(
                                      url: item.poster,
                                      height: 100,
                                      kind: item.kind,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                if (!home)
                                  Text(
                                    statusLabel(item.kind, item.status),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (home &&
                                    item.episodic &&
                                    item.status == MediaStatus.active)
                                  EpisodePreview(
                                    onMissingCommunityWork: syncCommunityWork,
                                    key: ValueKey(item.id),
                                    entry: item,
                                    prefs: view.prefs,
                                    readCurrent: () =>
                                        readEpisodeEntry(item.id),
                                    restoreSnapshot: restoreEpisodeEntry,
                                    onOpenDetails: () => manageEpisodes(item),
                                    onWatched: (number, minutes, value) =>
                                        markOpenedEpisode(
                                          item.id,
                                          number,
                                          minutes,
                                          value,
                                        ),
                                    onFavorite: (number, value) =>
                                        saveEpisodeFavorite(
                                          item.id,
                                          number,
                                          value,
                                        ),
                                    onReaction:
                                        (
                                          number,
                                          rating,
                                          review,
                                          emotion,
                                          privateReview,
                                        ) => saveEpisodeReaction(
                                          item.id,
                                          number,
                                          rating,
                                          review,
                                          emotion,
                                          privateReview,
                                        ),
                                    onRuntime: (number, minutes) {
                                      if (minutes > 0) {
                                        episodeRuntimes['${item.id}:$number'] =
                                            minutes;
                                      }
                                    },
                                  ),
                                if (item.kind == MediaKind.book &&
                                    item.bookProgressPercent != null)
                                  Text(
                                    item.total > 0
                                        ? '${item.progress}/${item.total} páginas'
                                        : '${item.bookProgressPercent}% lido',
                                  ),
                                if (item.episodic && item.total > 0) ...[
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TweenAnimationBuilder<double>(
                                          tween: Tween(
                                            end: (item.progress / item.total)
                                                .clamp(0.0, 1.0)
                                                .toDouble(),
                                          ),
                                          duration: Duration(
                                            milliseconds:
                                                MediaQuery.disableAnimationsOf(
                                                  context,
                                                )
                                                ? 0
                                                : 230,
                                          ),
                                          builder: (context, value, _) =>
                                              LinearProgressIndicator(
                                                value: value,
                                                minHeight: 3,
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '${item.progress}/${item.total}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    ],
                                  ),
                                ],
                                if (item.episodic)
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      padding: EdgeInsets.zero,
                                      minimumSize: const Size(0, 48),
                                      alignment: Alignment.centerLeft,
                                    ),
                                    onPressed: savingProgress
                                        ? null
                                        : () => manageEpisodes(item),
                                    child: const Text(
                                      'Temporadas e episódios',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                if (item.kind == MediaKind.game)
                                  GameSourceLabels(entry: item),
                                if (item.kind == MediaKind.game &&
                                    item.steamMinutes != null)
                                  Text(
                                    'Steam: ${item.steamMinutes! ~/ 60}h ${item.steamMinutes! % 60}min',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (item.kind == MediaKind.game &&
                                    item.status == MediaStatus.planned)
                                  GameEstimatePanel(
                                    key: ValueKey('igdb-${item.id}'),
                                    entry: item,
                                    compact: true,
                                  ),
                                if (!item.episodic) ...[
                                  if (item.releaseYear.isNotEmpty ||
                                      item.runtimeMinutes != null)
                                    Text(
                                      [
                                        if (item.releaseYear.isNotEmpty)
                                          item.releaseYear,
                                        if (item.runtimeMinutes != null)
                                          formatRuntime(item.runtimeMinutes!),
                                      ].join(' · '),
                                    ),
                                  if (item.genres.isNotEmpty)
                                    Text(
                                      item.genres.take(3).join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  if (item.platforms.isNotEmpty)
                                    Text(
                                      item.platforms.take(3).join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  if (item.externalRating.isNotEmpty)
                                    Text(
                                      item.externalRating,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  if (item.kind == MediaKind.game &&
                                      item.playStation.isNotEmpty)
                                    Text(
                                      playStationSummary(
                                        item.playStation.values,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  if (item.kind == MediaKind.game &&
                                      !item.isSoftware &&
                                      (item.steamAppId != null ||
                                          item.playStation.isNotEmpty))
                                    TextButton.icon(
                                      onPressed: () =>
                                          showGameAchievements(item),
                                      icon: const Icon(
                                        Icons.emoji_events_outlined,
                                        size: 16,
                                      ),
                                      label: const Text('Conquistas'),
                                    ),
                                ],
                                if (!home && item.rating > 0)
                                  RatingStars(rating: item.rating, size: 14),
                                if (home &&
                                    item.episodic &&
                                    item.status == MediaStatus.active)
                                  ListenableBuilder(
                                    listenable: calendar,
                                    builder: (context, _) {
                                      final now = DateTime.now();
                                      final release = calendar.releases
                                          .where(
                                            (release) =>
                                                release.entryId == item.id &&
                                                release.at.isAfter(now),
                                          )
                                          .firstOrNull;
                                      if (release == null) {
                                        return const SizedBox.shrink();
                                      }
                                      return Text(
                                        'Estreia: ${releaseCountdown(release.at, now)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ),
                          if (item.status != MediaStatus.completed &&
                              !item.isSoftware)
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (item.kind == MediaKind.game)
                                  IconButton(
                                    tooltip: 'Registrar atividade de jogo',
                                    color: cardActionColor(
                                      Theme.of(context).brightness,
                                    ),
                                    onPressed: savingProgress
                                        ? null
                                        : () => registerGameActivity(item),
                                    icon: const Icon(
                                      Icons.sports_esports_outlined,
                                    ),
                                  )
                                else
                                  IconButton(
                                    tooltip: 'Marcar progresso',
                                    color: cardActionColor(
                                      Theme.of(context).brightness,
                                    ),
                                    onPressed: savingProgress
                                        ? null
                                        : () => advanceEntry(item),
                                    icon: const Icon(
                                      Icons.check_circle_outline,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (confirmingEpisodeId == item.id)
              const Positioned.fill(
                top: 8,
                child: AbsorbPointer(child: EpisodeConfirmation()),
              ),
          ],
        ),
      ),
    ),
  );
}

class _RevealCardBuilder extends StatefulWidget {
  const _RevealCardBuilder({
    super.key,
    required this.notifier,
    required this.id,
    required this.builder,
  });

  final ValueNotifier<String?> notifier;
  final String id;
  final Widget Function(bool revealed) builder;

  @override
  State<_RevealCardBuilder> createState() => _RevealCardBuilderState();
}

class _RevealCardBuilderState extends State<_RevealCardBuilder> {
  late bool revealed;

  @override
  void initState() {
    super.initState();
    revealed = widget.notifier.value == widget.id;
    widget.notifier.addListener(changed);
  }

  @override
  void didUpdateWidget(covariant _RevealCardBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notifier != widget.notifier) {
      oldWidget.notifier.removeListener(changed);
      widget.notifier.addListener(changed);
    }
    revealed = widget.notifier.value == widget.id;
  }

  void changed() {
    final next = widget.notifier.value == widget.id;
    if (next != revealed && mounted) setState(() => revealed = next);
  }

  @override
  void dispose() {
    widget.notifier.removeListener(changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(revealed);
}

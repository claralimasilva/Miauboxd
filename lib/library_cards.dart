part of 'main.dart';

extension _LibraryCards on _LibraryScreenState {
  BuildContext get context => viewContext;
  Widget buildPage(BuildContext context, int tab) {
    if (tab == 1) {
      return DiscoverPage(
        savedIds: items.map((item) => item.id).toSet(),
        onSelect: (entry) async {
          final existing = items.where((item) => sameCatalogWork(item, entry));
          await edit(existing.isEmpty ? entry : existing.first);
        },
      );
    }
    final favorites = favoriteTabs.contains(tab);
    final favoriteCategory = favoriteCategories[tab] ?? 'Todos';
    final selectedKinds = favorites
        ? <MediaKind>{
            if (favoriteCategory == 'Filmes') MediaKind.film,
            if (favoriteCategory == 'Séries') ...[
              MediaKind.series,
              MediaKind.anime,
            ],
            if (favoriteCategory == 'Jogos') MediaKind.game,
          }
        : filtersFor(tab);
    final selectedKind = selectedKinds.length == 1
        ? selectedKinds.single
        : null;
    final favoriteEpisodes = <({MediaEntry item, int number})>[
      if (favorites &&
          (favoriteCategory == 'Todos' || favoriteCategory == 'Episódios'))
        for (final item in items)
          if (item.episodic)
            for (final number in item.favoriteEpisodes.toList()..sort())
              (item: item, number: number),
    ];
    final game = selectedKind == MediaKind.game;
    final platform = game
        ? gamePlatformFilters[tab] ?? GamePlatformFilter.all
        : GamePlatformFilter.all;
    final heading = [
      'Início',
      'Descobrir',
      selectedKind == null
          ? 'Lista'
          : game
          ? 'Quero jogar'
          : 'Quero assistir',
      'Meu diário',
      'Ajustes',
    ][tab];
    final activity = [
      if (tab == 3 && !favorites)
        for (final item in items)
          if ((selectedKinds.isEmpty || selectedKinds.contains(item.kind)) &&
              !favorites &&
              matchesGamePlatform(item, platform))
            for (final record in item.history) (item: item, record: record),
    ]..sort((a, b) => b.record.at.compareTo(a.record.at));
    final visible = items.where((item) {
      if (selectedKinds.isNotEmpty && !selectedKinds.contains(item.kind)) {
        return false;
      }
      if (!matchesGamePlatform(item, platform)) return false;
      if (favorites) return favoriteCategory != 'Episódios' && item.favorite;
      return switch (tab) {
        0 => item.status == MediaStatus.active,
        1 => item.title.toLowerCase().contains(query.toLowerCase()),
        2 => item.status == MediaStatus.planned,
        3 =>
          item.status == MediaStatus.completed ||
              item.status == MediaStatus.paused ||
              item.status == MediaStatus.dropped,
        _ => false,
      };
    }).toList();
    final header = <Widget>[
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              tab == 4
                  ? heading
                  : '$heading (${visible.length + favoriteEpisodes.length})',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if (tab == 0)
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: openCalendar,
                  icon: const Icon(Icons.calendar_month_rounded, size: 18),
                  label: const Text('Lançamentos'),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (tab == 3)
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => StatisticsPage(entries: items)),
          ),
          icon: const Icon(Icons.bar_chart_rounded),
          label: const Text('Minhas estatísticas'),
        ),
      if (tab == 4) ...[
        AndroidServicesPanel(
          prefs: view.prefs,
          active: false,
          onNotificationsChanged: () async {
            await calendar.schedule(items);
            calendarChanged();
          },
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Aparência',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text('Estilo de cores'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final palette in MiauPalette.values)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: palette == MiauPalette.original
                              ? const Color(0xFFC0447B)
                              : const Color(0xFF527A78),
                          radius: 9,
                        ),
                        label: Text(
                          palette == MiauPalette.original
                              ? 'Original'
                              : 'Neutro',
                        ),
                        selected: view.palette == palette,
                        onSelected: (_) =>
                            view.onPaletteChanged?.call(palette),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Modo de exibição'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in ThemeMode.values)
                      ChoiceChip(
                        label: Text(switch (mode) {
                          ThemeMode.system => 'Automático',
                          ThemeMode.light => 'Claro',
                          ThemeMode.dark => 'Escuro',
                        }),
                        avatar: Icon(switch (mode) {
                          ThemeMode.system => Icons.brightness_auto_rounded,
                          ThemeMode.light => Icons.light_mode_rounded,
                          ThemeMode.dark => Icons.dark_mode_rounded,
                        }),
                        selected: view.themeMode == mode,
                        onSelected: (_) => view.onThemeChanged?.call(mode),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Limpar cache de episódios'),
            subtitle: const Text('Preserva favoritos, avaliações e histórico'),
            onTap: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Limpar cache de episódios?'),
                  content: const Text(
                    'Os detalhes serão consultados novamente quando necessário. Seus registros serão preservados.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Limpar'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !context.mounted) return;
              await EpisodeCache.clear(view.prefs);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Cache de episódios limpo.')),
                );
              }
            },
          ),
        ),
        BackupPanel(
          entries: items,
          restore: (next) async {
            if (savingProgress) return false;
            final ok = await writeLibrary(next);
            if (ok && mounted) {
              rebuild(() {
                items.clear();
                items.addAll(next);
              });
              await calendar.schedule(items);
              refreshCalendar(force: true);
            }
            return ok;
          },
        ),
        const CatalogSettings(),
        Card(
          child: Column(
            children: [
              for (final provider in ['Steam', 'PlayStation'])
                ListTile(
                  leading: const Icon(Icons.sync_rounded),
                  title: Text('Sincronizar $provider agora'),
                  subtitle: Text(
                    lastSyncLabel(
                      view.prefs.getInt(
                        provider == 'Steam'
                            ? 'steam_last_sync'
                            : 'psn_last_sync',
                      ),
                    ),
                  ),
                  onTap: syncingSteam || syncingPlayStation
                      ? null
                      : () async {
                          if (provider == 'Steam') {
                            await syncSteamOnOpen(force: true);
                          } else {
                            await syncPlayStationOnOpen(force: true);
                          }
                          if (mounted) rebuild(() {});
                        },
                ),
            ],
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.sports_esports_outlined),
            title: const Text('Integração Steam'),
            subtitle: const Text('Biblioteca, horas e conquistas'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => SteamPage(
                  entries: items,
                  prefs: view.prefs,
                  save: saveSteamLibrary,
                ),
              ),
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.sports_esports_outlined),
            title: const Text('Integração PlayStation'),
            subtitle: const Text('PS4, PS5, horas e troféus'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => PlayStationPage(
                  entries: items,
                  prefs: view.prefs,
                  save: saveSteamLibrary,
                ),
              ),
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: Image.asset('assets/icon.png', width: 48),
            title: const Text('Sobre o Miauboxd'),
            subtitle: const AppVersion(),
          ),
        ),
        Card(
          child: ListTile(
            title: const Text('Ícones por Flaticon'),
            subtitle: const Text('UIcons Regular Rounded'),
            onTap: () => launchUrl(
              Uri.https('www.flaticon.com', '/uicons'),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ),
      ] else ...[
        Wrap(
          spacing: 6,
          children: [
            if (!favorites && (tab == 0 || tab == 2 || tab == 3))
              ChoiceChip(
                label: const Text('Todos'),
                selected: selectedKinds.isEmpty,
                onSelected: (_) => rebuild(selectedKinds.clear),
              ),
            FilterChip(
              avatar: Icon(const UIconsRR().heart, size: 17),
              label: const Text('Favoritos'),
              selected: favoriteTabs.contains(tab),
              onSelected: (value) => rebuild(() {
                if (value) {
                  favoriteTabs.add(tab);
                } else {
                  favoriteTabs.remove(tab);
                }
              }),
            ),
            if (!favorites)
              for (final value in MediaKind.values)
                FilterChip(
                  avatar: Icon(mediaKindIcon(value), size: 17),
                  label: Text(kinds[value.index]),
                  selected: selectedKinds.contains(value),
                  onSelected: (checked) => rebuild(() {
                    if (checked) {
                      selectedKinds.add(value);
                    } else {
                      selectedKinds.remove(value);
                    }
                  }),
                ),
          ],
        ),
        if (favorites) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final category in [
                'Todos',
                'Episódios',
                'Filmes',
                'Séries',
                'Jogos',
              ])
                ChoiceChip(
                  label: Text(category),
                  selected: favoriteCategory == category,
                  onSelected: (_) =>
                      rebuild(() => favoriteCategories[tab] = category),
                ),
            ],
          ),
        ],
        if (game && (tab == 0 || tab == 2 || tab == 3)) ...[
          const SizedBox(height: 8),
          GamePlatformChips(
            selected: platform,
            onChanged: (value) =>
                rebuild(() => gamePlatformFilters[tab] = value),
          ),
        ],
        const SizedBox(height: 12),
        if (tab == 1) ...[
          TextField(
            controller: searchController,
            onChanged: (value) => rebuild(() => query = value),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Buscar na coleção local',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.public),
            label: const Text('Pesquisar catálogo online'),
            onPressed: () async {
              final result = await Navigator.of(context).push<MediaEntry>(
                MaterialPageRoute(
                  builder: (_) => CatalogScreen(kind: kind, query: query),
                ),
              );
              if (result == null || !mounted) return;
              final existing = items.where(
                (item) => sameCatalogWork(item, result),
              );
              await edit(existing.isEmpty ? result : existing.first);
            },
          ),
        ],
        if (tab == 3 && activity.isNotEmpty)
          diarySection(
            'history',
            'Histórico',
            Icons.history_rounded,
            activity.length,
            () => [
              for (final category in MediaKind.values)
                if (activity.any((event) => event.item.kind == category)) ...[
                  if (selectedKind == null)
                    diaryCategory(
                      kinds[category.index],
                      activity
                          .where((event) => event.item.kind == category)
                          .length,
                    ),
                  for (final event
                      in activity
                          .where((event) => event.item.kind == category)
                          .take(
                            diaryHistoryExpanded.contains(category)
                                ? activity.length
                                : 5,
                          ))
                    activityCard(event.item, event.record),
                  if (activity
                          .where((event) => event.item.kind == category)
                          .length >
                      5)
                    TextButton(
                      onPressed: () => rebuild(() {
                        if (!diaryHistoryExpanded.remove(category)) {
                          diaryHistoryExpanded.add(category);
                        }
                      }),
                      child: Text(
                        diaryHistoryExpanded.contains(category)
                            ? 'Ver menos'
                            : 'Ver mais',
                      ),
                    ),
                ],
            ],
          ),
        if (favoriteEpisodes.isNotEmpty) ...[
          sectionHeading('Episódios favoritos', favoriteEpisodes.length),
          for (final episode in favoriteEpisodes)
            Card(
              child: ListTile(
                leading: smallPoster(episode.item),
                title: Text(episode.item.title),
                subtitle: Text('Episódio ${episode.number}'),
                onTap: () => openHomeEpisode(
                  episode.item,
                  initialEpisode: episode.number,
                ),
                trailing: IconButton(
                  tooltip: 'Remover episódio dos favoritos',
                  icon: const Icon(Icons.favorite_rounded),
                  onPressed: savingProgress
                      ? null
                      : () => saveEpisodeFavorite(
                          episode.item.id,
                          episode.number,
                          false,
                        ),
                ),
              ),
            ),
        ],
        if (visible.isEmpty &&
            favoriteEpisodes.isEmpty &&
            (tab != 3 || activity.isEmpty))
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('Sua lista está vazia.')),
          ),
      ],
    ];
    final builders = <Widget Function()>[
      for (final widget in header) () => widget,
    ];
    void addEntry(MediaEntry item) {
      builders.add(
        () => KeyedSubtree(
          key: ValueKey('library-row-${item.id}'),
          child: entryCard(item, home: tab == 0),
        ),
      );
    }

    if (tab == 3) {
      for (final section in diarySections(visible, selectedKind)) {
        builders.add(() => section);
      }
    } else if (tab != 4) {
      if (selectedKind == null) {
        for (final category in MediaKind.values) {
          final group = visible.where((item) => item.kind == category).toList();
          if (group.isEmpty) continue;
          builders.add(
            () => sectionHeading(kinds[category.index], group.length),
          );
          for (final item in group) {
            addEntry(item);
          }
        }
      } else {
        for (final item in visible) {
          addEntry(item);
        }
      }
    }
    return ListView.builder(
      key: PageStorageKey<int>(tab),
      padding: const EdgeInsets.all(16),
      itemCount: builders.length,
      itemBuilder: (_, index) => builders[index](),
    );
  }

  Widget diarySection(
    String id,
    String title,
    IconData icon,
    int count,
    List<Widget> Function() content,
  ) {
    final colors = Theme.of(context).colorScheme;
    final expanded = diaryOpen.contains(id);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: Icon(icon, color: colors.primary),
            title: Text(title, style: Theme.of(context).textTheme.titleMedium),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$count'),
                const SizedBox(width: 8),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
              ],
            ),
            onTap: () {
              rebuild(() {
                if (!diaryOpen.remove(id)) diaryOpen.add(id);
              });
              view.prefs.setStringList(
                'diary_open_sections',
                diaryOpen.toList(),
              );
            },
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Column(children: content()),
            ),
        ],
      ),
    );
  }

  Widget diaryCategory(String name, int count) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
      child: Text(
        '$name ($count)',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );

  Widget smallPoster(MediaEntry item) => SizedBox(
    width: 40,
    height: 56,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: MediaPoster(url: item.poster, height: 56, kind: item.kind),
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
      '${record.label} · ${MaterialLocalizations.of(context).formatShortDate(record.at.toLocal())}${record.minutes == null ? '' : ' · ${record.minutes} min'}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: PopupMenuButton<String>(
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
        const PopupMenuItem(value: 'edit', child: Text('Editar atividade')),
        if (hasGameAchievements(item))
          const PopupMenuItem(
            value: 'achievements',
            child: Text('Conquistas e troféus'),
          ),
      ],
    ),
    onTap: () =>
        item.kind == MediaKind.game ? openGameTime(item.id) : edit(item),
    onLongPress: () => editActivity(item, record),
  );

  Widget compactDiaryEntry(MediaEntry item) => TapRegion(
    onTapOutside: (_) {
      if (revealedId == item.id) rebuild(() => revealedId = null);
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
          rebuild(() => revealedId = item.id);
        } else if (cardDrag > 32 || (cardDrag > 12 && velocity > 300)) {
          rebuild(() => revealedId = null);
        }
        cardDrag = 0;
      },
      child: Stack(
        clipBehavior: Clip.hardEdge,
        alignment: Alignment.centerRight,
        children: [
          if (revealedId == item.id)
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
            offset: revealedId == item.id ? const Offset(-.20, 0) : Offset.zero,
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
                  if (revealedId == item.id) {
                    rebuild(() => revealedId = null);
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
  );

  Widget sectionHeading(String label, int count) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 4),
    child: Text(
      '$label ($count)',
      style: Theme.of(context).textTheme.titleMedium,
    ),
  );

  List<Widget> diarySections(
    List<MediaEntry> entries,
    MediaKind? selectedKind,
  ) => [
    for (final status in [
      MediaStatus.completed,
      MediaStatus.paused,
      MediaStatus.dropped,
      if (favoriteTabs.contains(3)) ...[
        MediaStatus.active,
        MediaStatus.planned,
      ],
    ])
      if (entries.any((item) => item.status == status))
        diarySection(
          status.name,
          switch (status) {
            MediaStatus.completed => 'Finalizadas',
            MediaStatus.paused => 'Pausadas',
            MediaStatus.dropped => 'Abandonadas',
            MediaStatus.active => 'Em andamento',
            MediaStatus.planned => 'Lista',
          },
          switch (status) {
            MediaStatus.completed => Icons.check_circle_outline_rounded,
            MediaStatus.paused => Icons.pause_circle_outline_rounded,
            MediaStatus.dropped => Icons.remove_circle_outline_rounded,
            MediaStatus.active => Icons.play_circle_outline_rounded,
            MediaStatus.planned => Icons.favorite_border_rounded,
          },
          entries.where((item) => item.status == status).length,
          () => [
            for (final category in MediaKind.values)
              if (entries.any(
                (item) => item.status == status && item.kind == category,
              )) ...[
                if (selectedKind == null)
                  diaryCategory(
                    kinds[category.index],
                    entries
                        .where(
                          (item) =>
                              item.status == status && item.kind == category,
                        )
                        .length,
                  ),
                for (final item in entries.where(
                  (item) => item.status == status && item.kind == category,
                ))
                  compactDiaryEntry(item),
              ],
          ],
        ),
  ];

  Widget entryCard(MediaEntry item, {bool home = false}) => TapRegion(
    onTapOutside: (_) {
      if (revealedId == item.id) rebuild(() => revealedId = null);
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
          rebuild(() => revealedId = item.id);
        } else if (cardDrag > 32 || (cardDrag > 12 && velocity > 300)) {
          rebuild(() => revealedId = null);
        }
        cardDrag = 0;
      },
      child: Stack(
        clipBehavior: Clip.hardEdge,
        alignment: Alignment.centerRight,
        children: [
          if (revealedId == item.id)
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
            offset: revealedId == item.id ? const Offset(-.20, 0) : Offset.zero,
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
                        if (revealedId == item.id) {
                          rebuild(() => revealedId = null);
                        } else if (home &&
                            item.episodic &&
                            item.status == MediaStatus.active) {
                          openHomeEpisode(item);
                        } else if (item.kind == MediaKind.game) {
                          openGameTime(item.id);
                        } else {
                          edit(item);
                        }
                      },
                onLongPress: savingProgress
                    ? null
                    : () => showWorkActions(item),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 136),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        MediaPoster(
                          url: item.poster,
                          height: 100,
                          kind: item.kind,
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
                                style: Theme.of(context).textTheme.titleMedium,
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
                                  key: ValueKey(item.id),
                                  entry: item,
                                  prefs: view.prefs,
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
                                      (number, rating, review, emotion) =>
                                          saveEpisodeReaction(
                                            item.id,
                                            number,
                                            rating,
                                            review,
                                            emotion,
                                          ),
                                  onRuntime: (number, minutes) {
                                    if (minutes > 0) {
                                      episodeRuntimes['${item.id}:$number'] =
                                          minutes;
                                    }
                                  },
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
                                      style: Theme.of(
                                        context,
                                      ).textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ],
                              if (item.episodic)
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(0, 34),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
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
                                    playStationSummary(item.playStation.values),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (item.kind == MediaKind.game &&
                                    (item.steamAppId != null ||
                                        item.playStation.isNotEmpty))
                                  TextButton.icon(
                                    onPressed: () => showGameAchievements(item),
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
                                for (final release
                                    in calendar.releases
                                        .where(
                                          (release) =>
                                              release.entryId == item.id &&
                                              release.at.isAfter(
                                                DateTime.now(),
                                              ),
                                        )
                                        .take(1))
                                  Text(
                                    'Estreia: ${releaseCountdown(release.at, DateTime.now())}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelSmall,
                                  ),
                            ],
                          ),
                        ),
                        if (item.status != MediaStatus.completed)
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
                                  icon: const Icon(Icons.check_circle_outline),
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
  );
}

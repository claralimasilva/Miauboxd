part of 'main.dart';

extension _LibraryPages on _LibraryScreenState {
  Widget buildPage(BuildContext context, int tab) {
    if (tab == 1) {
      return DiscoverPage(
        active: this.tab == 1,
        savedIds: libraryIndex.byId.keys.toSet(),
        library: List.of(items),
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
        for (final item in libraryIndex.episodeFavorites)
          if (item.episodic)
            for (final number in item.favoriteEpisodes.toList()..sort())
              (item: item, number: number),
    ];
    final preview = !favorites && selectedKinds.isEmpty;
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
    final index = libraryIndex;
    final historySource = tab == 3 && !favorites
        ? index.candidates(kinds: selectedKinds, platform: platform).toList()
        : const <MediaEntry>[];
    final historyCount = index.historyCount(historySource);
    final activity = diaryOpen.contains('history') && historyCount > 0
        ? index.history(historySource)
        : const <LibraryActivity>[];
    final candidates = tab == 4
        ? const <MediaEntry>[]
        : index.candidates(
            kinds: selectedKinds,
            favorite: favorites,
            platform: platform,
            status: favorites
                ? null
                : switch (tab) {
                    0 => MediaStatus.active,
                    2 => MediaStatus.planned,
                    _ => null,
                  },
          );
    final visible = candidates.where((item) {
      if (favorites) return favoriteCategory != 'Episódios';
      return switch (tab) {
        0 => item.status == MediaStatus.active,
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
      if (tab == 2)
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => CollectionsPage(
                prefs: view.prefs,
                entries: () => List.of(items),
                onOpen: (item) => edit(item),
              ),
            ),
          ),
          icon: const Icon(Icons.collections_bookmark_outlined),
          label: const Text('Minhas coleções'),
        ),
      if (tab == 3)
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) =>
                  MiauRewardsPage(entries: items, prefs: view.prefs),
            ),
          ),
          icon: const Icon(Icons.emoji_events_outlined),
          label: const Text('Conquistas Miauboxd'),
        ),
      if (tab == 3)
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => StatisticsPage(entries: items, store: view.store),
            ),
          ),
          icon: const Icon(Icons.bar_chart_rounded),
          label: const Text('Minhas estatísticas'),
        ),
      if (tab == 4) ...[
        Card(
          child: ExpansionTile(
            maintainState: true,
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Conta e backup'),
            subtitle: const Text('Nuvem, importação e exportação'),
            children: [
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
            ],
          ),
        ),
        Card(
          child: ExpansionTile(
            maintainState: true,
            leading: const Icon(Icons.palette_outlined),
            title: const Text('Aparência'),
            subtitle: const Text('Cores e tema'),
            children: [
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
                                ThemeMode.system =>
                                  Icons.brightness_auto_rounded,
                                ThemeMode.light => Icons.light_mode_rounded,
                                ThemeMode.dark => Icons.dark_mode_rounded,
                              }),
                              selected: view.themeMode == mode,
                              onSelected: (_) =>
                                  view.onThemeChanged?.call(mode),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Card(
          child: ExpansionTile(
            maintainState: true,
            leading: const Icon(Icons.widgets_outlined),
            title: const Text('Widgets e notificações'),
            subtitle: const Text('Tela inicial e lembretes'),
            children: [
              if (Platform.isAndroid)
                HomeWidgetSettings(
                  prefs: view.prefs,
                  onChanged: () =>
                      publishHomeWidgets(items, calendar.releases, view.prefs),
                ),
              AndroidServicesPanel(
                prefs: view.prefs,
                active: false,
                onNotificationsChanged: () async {
                  await calendar.schedule(items);
                  calendarChanged();
                },
              ),
            ],
          ),
        ),
        Card(
          child: ExpansionTile(
            maintainState: true,
            leading: const Icon(Icons.live_tv_rounded),
            title: const Text('Catálogos e disponibilidade'),
            subtitle: const Text('Fontes, região e chaves'),
            children: [
              AvailabilityCountryTile(prefs: view.prefs),
              StreamingPreferencesTile(prefs: view.prefs),
              const CatalogSettings(),
            ],
          ),
        ),
        Card(
          child: ExpansionTile(
            maintainState: true,
            leading: const Icon(Icons.sports_esports_outlined),
            title: const Text('Jogos e integrações'),
            subtitle: const Text('Steam e PlayStation'),
            children: [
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
            ],
          ),
        ),
        Card(
          child: ExpansionTile(
            maintainState: true,
            leading: const Icon(Icons.info_outline),
            title: const Text('Sobre e manutenção'),
            subtitle: const Text('Versão, cache e créditos'),
            children: [
              ListTile(
                leading: const Icon(Icons.help_outline_rounded),
                title: const Text('Ver tutorial novamente'),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => MiauOnboarding(
                      prefs: view.prefs,
                      onFinished: () => Navigator.pop(context),
                    ),
                  ),
                ),
              ),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.cleaning_services_outlined),
                  title: const Text('Limpar cache de episódios'),
                  subtitle: const Text(
                    'Preserva favoritos, avaliações e histórico',
                  ),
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
                        const SnackBar(
                          content: Text('Cache de episódios limpo.'),
                        ),
                      );
                    }
                  },
                ),
              ),
              Card(
                child: ListTile(
                  leading: Image.asset('assets/icon.png', width: 48),
                  title: const Text('Sobre o Miauboxd'),
                  subtitle: const AppVersion(),
                  onTap: () async {
                    final allowed = await requestMiauDev(context);
                    if (!allowed || !context.mounted) return;
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => MiauDevPage(store: view.store),
                      ),
                    );
                  },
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
            ],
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
                onSelected: (_) => rebuild(() {
                  selectedKinds.clear();
                  resetCategoryPreviews(tab);
                }),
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
                    resetCategoryPreviews(tab);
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
            (tab != 3 || historyCount == 0))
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

    if (tab == 0) {
      final pinned = items
          .where((item) => pinnedIds.contains(item.id))
          .toList();
      if (pinned.isNotEmpty) {
        builders.add(() => sectionHeading('Fixados', pinned.length));
        for (final item in pinned) {
          builders.add(
            () => ListTile(
              leading: smallPoster(item),
              title: Text(item.title),
              trailing: const Icon(Icons.push_pin_rounded),
              onTap: () => edit(item),
            ),
          );
        }
      }
    }
    if (tab == 3) {
      if (historyCount > 0) {
        builders.add(
          () => diarySection(
            'history',
            'Histórico',
            Icons.history_rounded,
            historyCount,
          ),
        );
        if (diaryOpen.contains('history')) {
          for (final category in MediaKind.values) {
            final group = activity
                .where((event) => event.item.kind == category)
                .toList();
            if (group.isEmpty) continue;
            if (selectedKind == null) {
              builders.add(
                () => diaryCategory(kinds[category.index], group.length),
              );
            }
            final key = '3:history:${category.name}';
            final limit = categoryPreviewLimit(key, group.length, preview);
            for (final event in group.take(limit)) {
              builders.add(() => activityCard(event.item, event.record));
            }
            if (preview && group.length > 5) {
              builders.add(() => categoryPreviewButton(key, group.length));
            }
          }
        }
      }
      builders.addAll(diarySections(visible, selectedKind, preview: preview));
    } else if (tab != 4) {
      if (selectedKind == null) {
        for (final category in MediaKind.values) {
          final group = visible.where((item) => item.kind == category).toList();
          if (group.isEmpty) continue;
          builders.add(
            () => sectionHeading(kinds[category.index], group.length),
          );
          final key = '$tab:works:${category.name}';
          final limit = categoryPreviewLimit(key, group.length, preview);
          for (final item in group.take(limit)) {
            addEntry(item);
          }
          if (preview && group.length > 5) {
            builders.add(() => categoryPreviewButton(key, group.length));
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
}

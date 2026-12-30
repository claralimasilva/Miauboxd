part of 'main.dart';

extension _LibraryPages on _LibraryScreenState {
  /// Recompute from existing local evidence only when the filter is visible.
  /// Opening work details may have populated this cache since the last filter.
  void _scheduleWishlistStreamingRefresh() {
    final generation = ++_wishlistRefreshGeneration;
    _wishlistRefreshTimer?.cancel();
    if (!mounted ||
        !_coverForeground ||
        tab != 2 ||
        settingsOpen ||
        !wishlistStreamingOnly ||
        favoriteTabs.contains(2)) {
      return;
    }
    _wishlistRefreshTimer = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted || generation != _wishlistRefreshGeneration) return;
      final ownerRevision = MiauCloud.localAccountRevision.value;
      final country = view.prefs.getString('availability_country') ?? 'BR';
      final subscriptions =
          (view.prefs.getStringList(discoverSubscriptionsKey) ?? []).toSet();
      bool current() =>
          mounted &&
          _coverForeground &&
          tab == 2 &&
          !settingsOpen &&
          wishlistStreamingOnly &&
          !favoriteTabs.contains(2) &&
          generation == _wishlistRefreshGeneration &&
          ownerRevision == MiauCloud.localAccountRevision.value &&
          (view.prefs.getString('availability_country') ?? 'BR') == country &&
          (view.prefs.getStringList(discoverSubscriptionsKey) ?? [])
              .toSet()
              .difference(subscriptions)
              .isEmpty &&
          subscriptions
              .difference(
                (view.prefs.getStringList(discoverSubscriptionsKey) ?? [])
                    .toSet(),
              )
              .isEmpty;
      final matches = await cachedWishlistSubscriptions(
        List.of(items),
        view.prefs,
        subscriptions,
        country: country,
        isCancelled: () => !current(),
      );
      if (!current()) return;
      rebuild(() {
        wishlistStreamingMatches = matches;
        wishlistStreamingCountry = country;
        wishlistStreamingSubscriptions = subscriptions;
      });
      _scheduleWishlistExpiry();
    });
  }

  void _scheduleWishlistExpiry() {
    _wishlistRefreshTimer?.cancel();
    if (!mounted ||
        !_coverForeground ||
        tab != 2 ||
        settingsOpen ||
        !wishlistStreamingOnly ||
        favoriteTabs.contains(2) ||
        wishlistStreamingMatches.isEmpty) {
      return;
    }
    final earliest = wishlistStreamingMatches.values.reduce(
      (a, b) => a.isBefore(b) ? a : b,
    );
    final delay = earliest.difference(DateTime.now());
    _wishlistRefreshTimer = Timer(
      (delay.isNegative ? Duration.zero : delay) +
          const Duration(milliseconds: 250),
      _scheduleWishlistStreamingRefresh,
    );
  }

  Future<void> openFriendsWork(
    BuildContext origin, [
    FriendsWorkReference? focus,
  ]) async {
    final client = http.Client();
    final revision = MiauCloud.localAccountRevision.value;
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      if (!mounted ||
          !origin.mounted ||
          revision != MiauCloud.localAccountRevision.value) {
        return;
      }
      final user = cloud.userId;
      if (user == null) {
        ScaffoldMessenger.maybeOf(origin)?.showSnackBar(
          const SnackBar(
            content: Text('Entre na Conta Miau para usar Juntos.'),
          ),
        );
        return;
      }
      await Navigator.of(origin).push<void>(
        MaterialPageRoute(
          builder: (_) => SocialNotificationsPage(
            user: user,
            initialFriends: true,
            friendsFocus: focus,
            library: List.of(items),
            onOpen: (entry) => edit(entry),
            onOpenEpisode: openActivityEpisode,
            badgeCache: _socialBadgeCache,
            releaseInbox: calendar.inbox,
            refreshLocal: () => calendar.syncInbox(items),
            onOpenRelease: (id) async {
              if (!mounted) return;
              final entry = items.where((item) => item.id == id).firstOrNull;
              if (entry != null) await edit(entry);
            },
            autoSync: _friendsWorkAuto,
          ),
        ),
      );
    } on Exception {
      if (origin.mounted) {
        ScaffoldMessenger.maybeOf(origin)?.showSnackBar(
          const SnackBar(content: Text('Não foi possível abrir Juntos.')),
        );
      }
    } finally {
      client.close();
    }
  }

  Future<void> _openDiscoverGame(MediaEntry work) async {
    final owner = MiauCloud.localAccountRevision.value;
    final lookup = discoverGameStoreLookup(work, items);
    var urls = const <String>[];
    if (lookup != null) {
      final client = ApiCacheClient(http.Client(), view.prefs);
      try {
        final stores = await Catalog(client)
            .rawgGameStores(lookup, await storage.read(key: 'rawg') ?? '');
        if (stores.complete) urls = stores.urls;
      } catch (_) {
        // The library can still resolve saved catalog IDs offline.
      } finally {
        client.close();
      }
    }
    if (!mounted || tab != 1 || owner != MiauCloud.localAccountRevision.value) {
      return;
    }

    final matches = discoverGameRecords(work, items, storeLinks: urls);
    if (matches.length <= 1) {
      await edit(matches.firstOrNull ?? work, null, null, true);
      return;
    }

    final id = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Qual ficha você quer abrir?'),
        children: [
          for (final entry in matches)
            ListTile(
              title: Text(entry.title),
              subtitle: Text(
                matchesGamePlatform(entry, GamePlatformFilter.steam)
                    ? 'Steam'
                    : matchesGamePlatform(entry, GamePlatformFilter.playstation)
                    ? 'PlayStation'
                    : 'Minha lista',
              ),
              onTap: () => Navigator.pop(dialogContext, entry.id),
            ),
        ],
      ),
    );
    if (id == null ||
        !mounted ||
        tab != 1 ||
        owner != MiauCloud.localAccountRevision.value) {
      return;
    }
    // A library refresh while the chooser was open may remove or invalidate
    // the association. Revalidate locally; never retry the network lookup.
    final target = discoverGameRecords(
      work,
      items,
      storeLinks: urls,
    ).where((entry) => entry.id == id).firstOrNull;
    if (target != null) await edit(target, null, null, true);
  }

  Widget buildPage(BuildContext context, int tab) {
    if (tab == 4) {
      return MySocialProfileTab(
        active: this.tab == 4 && !settingsOpen,
        entries: items,
        readOwnEntries: () => mounted ? items : const [],
        prefs: view.prefs,
        restoreAccountLibrary: restoreAccountLibrary,
        batchOwner: () => view.prefs.getString(cloudLocalOwnerKey),
        // SocialProfileView validates its previously captured owner revision
        // synchronously before invoking this callback.
        onBatchWorks: (expected, selection) => applyBulkWorkChanges(
          expected,
          selection.ids,
          selection.action,
          expectedOwnerRevision: MiauCloud.localAccountRevision.value,
        ),
        onSocialChanged: () {
          scheduleSocialSync();
          unawaited(AndroidSocialPush.sync());
        },
        onAccountConnected: () {
          unawaited(initializeSocialSync());
          if (_pendingProfileHandle != null) unawaited(openSharedProfile());
        },
        onOpen: (entry) async {
          final exact = items.where((item) => item.id == entry.id).firstOrNull;
          final match =
              exact ??
              items.where((item) => sameCatalogWork(item, entry)).firstOrNull;
          await edit(match ?? entry);
        },
        onOpenEpisode: openActivityEpisode,
        onSettings: () => openTabSettings(page: 4),
      );
    }
    if (tab == 1) {
      return DiscoverPage(
        deferDetails: true,
        settingsRevision: _discoverSettingsRevision,
        active: this.tab == 1,
        consumeReload: consumeDiscoverReload,
        onAccount: () => selectTab(4),
        savedIds: libraryIndex.byId.keys.toSet(),
        onHiddenChanged: scheduleCloudBackup,
        onAddArtistCollection: saveArtistCollection,
        onOpenEpisode: openActivityEpisode,
        library: List.of(items),
        onSelect: (entry) async {
          if (entry.kind == MediaKind.game) {
            await _openDiscoverGame(entry);
            return;
          }
          final existing = items.where((item) => sameCatalogWork(item, entry));
          await edit(
            existing.isEmpty ? entry : existing.first,
            null,
            null,
            true,
          );
        },
      );
    }
    final favorites = tab == 3
        ? diaryMode == 'favorites'
        : favoriteTabs.contains(tab);
    final homeKinds = tab == 0
        ? readHomeCategoryLayout(view.prefs).visible
        : MediaKind.values;
    final homeCollapsed = tab == 0
        ? readHomeCollapsedCategories(view.prefs)
        : const <MediaKind>{};
    final favoriteCategory = favoriteCategories[tab] ?? 'Todos';
    final splitReadingKinds = tab == 0 || tab == 2;
    final comicsSelected = tab == 0
        ? homeComicsSelected
        : wishlistComicsSelected;
    final showComicSubtypeSelector =
        tab == 2 &&
        (favorites ? favoriteCategory == 'Quadrinhos' : wishlistComicsSelected);
    final selectedKinds = favorites && tab != 3
        ? <MediaKind>{
            if (favoriteCategory == 'Filmes') MediaKind.film,
            if (favoriteCategory == 'Séries') ...[
              MediaKind.series,
              MediaKind.anime,
            ],
            if (favoriteCategory == 'Jogos') MediaKind.game,
            if (favoriteCategory == 'Livros' ||
                favoriteCategory == 'Quadrinhos')
              MediaKind.book,
          }
        : filtersFor(tab);
    final wishlistTextBooksOnly =
        splitReadingKinds &&
        (favorites
            ? favoriteCategory == 'Livros'
            : selectedKinds.contains(MediaKind.book) && !comicsSelected);
    final wishlistComicsOnly =
        splitReadingKinds &&
        (favorites
            ? favoriteCategory == 'Quadrinhos'
            : comicsSelected && !selectedKinds.contains(MediaKind.book));
    final wishlistCategoryCount =
        selectedKinds.length +
        (splitReadingKinds && !favorites && comicsSelected ? 1 : 0);
    final selectedKind = wishlistCategoryCount == 1 && selectedKinds.length == 1
        ? selectedKinds.single
        : null;
    final singleWishlistComics =
        splitReadingKinds &&
        (favorites
            ? favoriteCategory == 'Quadrinhos'
            : wishlistCategoryCount == 1 && comicsSelected);
    final activeComicSubtype = showComicSubtypeSelector
        ? wishlistComicSubtype
        : null;
    final candidateKinds = splitReadingKinds && !favorites && comicsSelected
        ? {...selectedKinds, MediaKind.book}
        : selectedKinds;
    final favoriteEpisodes = <({MediaEntry item, int number})>[
      if (favorites &&
          (tab == 3 ||
              favoriteCategory == 'Todos' ||
              favoriteCategory == 'Episódios'))
        for (final item in libraryIndex.episodeFavorites)
          if (item.episodic &&
              (tab != 0 || homeKinds.contains(item.kind)) &&
              (tab != 3 ||
                  ((selectedKinds.isEmpty ||
                          selectedKinds.contains(item.kind)) &&
                      (diaryGenre == null ||
                          item.genres.contains(diaryGenre)))))
            for (final number in item.favoriteEpisodes.toList()..sort())
              if (tab != 3 ||
                  diaryMinimumRating <=
                      (item.subRatings['episode:$number'] ?? 0))
                (item: item, number: number),
    ];
    final preview = !favorites && wishlistCategoryCount == 0;
    final game = selectedKind == MediaKind.game;
    final platform = game
        ? gamePlatformFilters[tab] ?? GamePlatformFilter.all
        : GamePlatformFilter.all;
    final heading = [
      'Início',
      'Descobrir',
      singleWishlistComics
          ? 'Quadrinhos'
          : selectedKind == null
          ? 'Lista'
          : game
          ? 'Quero jogar'
          : selectedKind == MediaKind.book
          ? 'Quero ler'
          : 'Quero assistir',
      'Meu diário',
      'Perfil',
    ][tab];
    final index = libraryIndex;
    final now = DateTime.now();
    final periodStart = switch (diaryPeriod) {
      'week' => DateTime(now.year, now.month, now.day - 6),
      'month' => DateTime(now.year, now.month),
      'year' => DateTime(now.year),
      _ => null,
    };
    bool diaryMatches(MediaEntry item) =>
        (diaryGenre == null || item.genres.contains(diaryGenre)) &&
        item.rating >= diaryMinimumRating;
    final historySource = tab == 3 && diaryMode == 'history'
        ? index
              .candidates(kinds: selectedKinds, platform: platform)
              .where(diaryMatches)
              .toList()
        : const <MediaEntry>[];
    final activity = tab == 3 && diaryMode == 'history'
        ? <LibraryActivity>[
                ...index.history(historySource),
                if (miauyomiHistoryEnabled)
                  for (final item in historySource)
                    for (final read in _miauyomiDiaryReads(item))
                      (item: item, record: read),
              ]
              .where(
                (event) =>
                    periodStart == null ||
                    !event.record.at.toLocal().isBefore(periodStart),
              )
              .toList()
        : const <LibraryActivity>[];
    if (activity.any((event) => event.record is MiauyomiChapterRead)) {
      activity.sort((a, b) => b.record.at.compareTo(a.record.at));
    }
    final historyCount = activity.length;
    final candidates = tab == 4
        ? const <MediaEntry>[]
        : tab == 0 && !favorites
        ? index.homeCandidates(kinds: candidateKinds, platform: platform)
        : index.candidates(
            kinds: candidateKinds,
            favorite: favorites,
            platform: platform,
            status: !favorites && tab == 2 ? MediaStatus.planned : null,
          );
    bool matchesWishlistReadingKind(MediaEntry item) {
      if (!splitReadingKinds || item.kind != MediaKind.book) return true;
      final classification = discoverComicClassification(item);
      if (classification.isComic) {
        if (wishlistTextBooksOnly) return false;
        if (activeComicSubtype != null &&
            !classification.subtypes.contains(activeComicSubtype)) {
          return false;
        }
        return true;
      }
      return !wishlistComicsOnly;
    }

    final wishlistGenres = tab == 2
        ? items
              .where(
                (item) =>
                    item.status == MediaStatus.planned &&
                    (candidateKinds.isEmpty ||
                        candidateKinds.contains(item.kind)) &&
                    matchesWishlistReadingKind(item),
              )
              .expand((item) => item.genres)
              .toSet()
              .toList()
        : <String>[];
    wishlistGenres.sort();
    final streamingCountry =
        view.prefs.getString('availability_country') ?? 'BR';
    final subscriptions =
        (view.prefs.getStringList(discoverSubscriptionsKey) ?? []).toSet();
    final streamingMatchesCurrent =
        streamingCountry == wishlistStreamingCountry &&
        subscriptions.length == wishlistStreamingSubscriptions.length &&
        subscriptions.containsAll(wishlistStreamingSubscriptions);
    final visible = candidates.where((item) {
      if (tab == 0 &&
          (!homeKinds.contains(item.kind) ||
              (item.status == MediaStatus.planned && isDiscoverComic(item)))) {
        return false;
      }
      if (splitReadingKinds && !matchesWishlistReadingKind(item)) return false;
      if (tab == 2 && !favorites) {
        if (wishlistGenre != null && !item.genres.contains(wishlistGenre)) {
          return false;
        }
        if (wishlistSalesOnly && !_hasFreshWishlistSale(item)) return false;
        if (wishlistStreamingOnly) {
          if (item.kind == MediaKind.book) {
            if (isDiscoverComic(item) ||
                GutenbergLocalCatalog.installed?.containsWork(item) != true) {
              return false;
            }
          } else if (!streamingMatchesCurrent ||
              wishlistStreamingMatches[item.id]?.isAfter(now) != true) {
            return false;
          }
        }
      }
      if (tab == 3) {
        if (!diaryMatches(item)) return false;
        if (favorites) return true;
        return item.status.name == diaryMode;
      }
      if (favorites) return favoriteCategory != 'Episódios';
      return switch (tab) {
        0 => true, // homeCandidates already restricts status and kind.
        2 => item.status == MediaStatus.planned,
        3 =>
          item.status == MediaStatus.completed ||
              item.status == MediaStatus.paused ||
              item.status == MediaStatus.dropped ||
              item.status == MediaStatus.notGame,
        _ => false,
      };
    }).toList();
    // History may contain active works too. Select distinct works, not
    // individual activity rows, and respect the current category filters.
    final bulkCandidates = <String, MediaEntry>{
      for (final item in visible) item.id: item,
      if (tab == 3 && diaryMode == 'history')
        for (final event in activity) event.item.id: event.item,
    }.values.toList();
    final header = <Widget>[
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              tab == 4
                  ? heading
                  : '$heading (${tab == 3 && diaryMode == 'history' ? historyCount : visible.length + favoriteEpisodes.length})',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if ((tab == 2 || tab == 3) && bulkCandidates.isNotEmpty)
            IconButton(
              tooltip: 'Selecionar obras',
              color: Theme.of(context).colorScheme.onSurface,
              onPressed: savingProgress
                  ? null
                  : () => deleteWorksInBulk(bulkCandidates),
              icon: const Icon(Icons.checklist_rounded),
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
      if (tab == 2) ...[
        CompactDiaryShortcuts(
          shortcuts: [
            if (_patinhasYear != null && !favorites)
              DiaryShortcut(
                Icons.pets_outlined,
                'Patinhas do Ano',
                openPatinhasCampaign,
              ),
            DiaryShortcut(
              Icons.collections_bookmark_outlined,
              'Minhas coleções',
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => CollectionsPage(
                    prefs: view.prefs,
                    entries: () => List.of(items),
                    onOpen: (item) => edit(item),
                  ),
                ),
              ),
            ),
            DiaryShortcut(
              Icons.favorite_border_rounded,
              'Artistas favoritos',
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => FavoriteArtistsPage(
                    onChanged: scheduleCloudBackup,
                    onOpenWork: openArtistWork,
                    onAddToCollection: saveArtistCollection,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      if (favorites && tab != 2) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => FavoriteArtistsPage(
                  onChanged: scheduleCloudBackup,
                  onOpenWork: openArtistWork,
                  onAddToCollection: saveArtistCollection,
                ),
              ),
            ),
            icon: const Icon(Icons.favorite_border_rounded),
            label: const Text('Artistas favoritos'),
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (tab == 3) ...[
        CompactDiaryShortcuts(
          shortcuts: [
            DiaryShortcut(
              Icons.emoji_events_outlined,
              'Conquistas',
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      MiauRewardsPage(entries: items, prefs: view.prefs),
                ),
              ),
            ),
            DiaryShortcut(
              Icons.bar_chart_rounded,
              'Estatísticas',
              () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (statisticsContext) => StatisticsPage(
                    entries: items,
                    store: view.store,
                    onArtistStatistics: () =>
                        Navigator.of(statisticsContext).push<void>(
                          MaterialPageRoute(
                            builder: (_) => ArtistStatisticsPage(
                              entries: items,
                              prefs: view.prefs,
                              onOpenWork: openArtistWork,
                              onAddToCollection: saveArtistCollection,
                              onFavoriteChanged: scheduleCloudBackup,
                            ),
                          ),
                        ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      if (tab == 4)
        ...settingsSections(context)
      else ...[
        Row(
          children: [
            Expanded(
              child: tab == 3
                  ? MiauCategorySelect<String>(
                      selected: diaryMode,
                      options: {
                        'history': 'Histórico',
                        'active': selectedKind == null
                            ? 'Em progresso'
                            : statusLabel(selectedKind, MediaStatus.active),
                        'completed': selectedKind == null
                            ? 'Concluído'
                            : statusLabel(selectedKind, MediaStatus.completed),
                        'planned': selectedKind == null
                            ? 'Quero começar'
                            : statusLabel(selectedKind, MediaStatus.planned),
                        'paused': selectedKind == null
                            ? 'Pausado'
                            : statusLabel(selectedKind, MediaStatus.paused),
                        'dropped': selectedKind == null
                            ? 'Abandonado'
                            : statusLabel(selectedKind, MediaStatus.dropped),
                        'favorites': 'Favoritos',
                        if (selectedKind == null ||
                            selectedKind == MediaKind.game ||
                            diaryMode == 'notGame')
                          'notGame': 'Não é um jogo',
                      },
                      icons: const {
                        'history': Icons.history_rounded,
                        'active': Icons.play_circle_outline_rounded,
                        'completed': Icons.check_circle_outline_rounded,
                        'planned': Icons.bookmark_border_rounded,
                        'paused': Icons.pause_circle_outline_rounded,
                        'dropped': Icons.remove_circle_outline_rounded,
                        'favorites': Icons.favorite_border_rounded,
                        'notGame': Icons.apps_rounded,
                      },
                      onChanged: (value) => rebuild(() {
                        diaryMode = value;
                        resetCategoryPreviews(tab);
                      }),
                    )
                  : favorites
                  ? MiauCategorySelect<String>(
                      selected: favoriteCategory,
                      options: {
                        'Todos': 'Todos os favoritos',
                        'Episódios': 'Episódios',
                        'Filmes': 'Filmes',
                        'Séries': 'Séries e animes',
                        'Jogos': 'Jogos',
                        'Livros': 'Livros',
                        if (splitReadingKinds) 'Quadrinhos': 'Quadrinhos',
                      },
                      onChanged: (value) => rebuild(() {
                        favoriteCategories[tab] = value;
                        resetCategoryPreviews(tab);
                      }),
                    )
                  : MiauCategorySelect<int>(
                      selected: wishlistCategoryCount == 0
                          ? 0
                          : singleWishlistComics
                          ? comicsSearchCategory
                          : selectedKind == null
                          ? -1
                          : selectedKind.index + 1,
                      options: {
                        0: 'Todas as obras',
                        for (final value in homeKinds)
                          value.index + 1: kinds[value.index],
                        if (splitReadingKinds)
                          comicsSearchCategory: 'Quadrinhos',
                        if (wishlistCategoryCount > 1)
                          -1: '$wishlistCategoryCount categorias',
                      },
                      icons: {
                        0: Icons.apps_rounded,
                        for (final value in homeKinds)
                          value.index + 1: mediaKindIcon(value),
                        if (splitReadingKinds)
                          comicsSearchCategory: Icons.auto_stories_outlined,
                        -1: Icons.category_outlined,
                      },
                      onChanged: (value) {
                        if (value < 0) return;
                        rebuild(() {
                          selectedKinds.clear();
                          if (tab == 0) {
                            homeComicsSelected = value == comicsSearchCategory;
                          }
                          if (tab == 2) {
                            wishlistComicsSelected =
                                value == comicsSearchCategory;
                          }
                          if (value > 0 && value != comicsSearchCategory) {
                            selectedKinds.add(MediaKind.values[value - 1]);
                          }
                          resetCategoryPreviews(tab);
                        });
                      },
                    ),
            ),
            const SizedBox(width: 8),
            MiauFilterButton(
              active:
                  favorites ||
                  wishlistCategoryCount > 1 ||
                  platform != GamePlatformFilter.all ||
                  (tab == 2 &&
                      (wishlistGenre != null ||
                          wishlistSalesOnly ||
                          wishlistStreamingOnly)) ||
                  (tab == 3 &&
                      (selectedKinds.isNotEmpty ||
                          diaryGenre != null ||
                          diaryMinimumRating > 0 ||
                          (diaryMode == 'history' && diaryPeriod != 'all'))),
              onPressed: () async {
                if (tab == 2) await GutenbergLocalCatalog.restore();
                if (!mounted || !context.mounted) return;
                final hasGutenberg = GutenbergLocalCatalog.installed != null;
                final draftKinds = Set<MediaKind>.of(filtersFor(tab));
                var draftComics = splitReadingKinds && comicsSelected;
                var draftComicSubtype = wishlistComicSubtype;
                var draftFavorites = favorites;
                var draftPlatform =
                    gamePlatformFilters[tab] ?? GamePlatformFilter.all;
                var draftGenre = wishlistGenre;
                var draftSalesOnly = wishlistSalesOnly;
                var draftStreamingOnly = wishlistStreamingOnly;
                var draftPeriod = diaryPeriod;
                var draftDiaryGenre = diaryGenre;
                var draftDiaryRating = diaryMinimumRating;
                final diaryGenres = tab == 3
                    ? (items.expand((item) => item.genres).toSet().toList()
                        ..sort())
                    : <String>[];
                List<String> draftWishlistGenres() {
                  if (tab != 2) return const [];
                  final textOnly =
                      draftKinds.contains(MediaKind.book) && !draftComics;
                  final comicsOnly =
                      draftComics && !draftKinds.contains(MediaKind.book);
                  final effectiveKinds = draftComics
                      ? {...draftKinds, MediaKind.book}
                      : draftKinds;
                  final result =
                      items
                          .where((item) {
                            if (item.status != MediaStatus.planned) {
                              return false;
                            }
                            if (effectiveKinds.isNotEmpty &&
                                !effectiveKinds.contains(item.kind)) {
                              return false;
                            }
                            if (item.kind != MediaKind.book) return true;
                            final classification = discoverComicClassification(
                              item,
                            );
                            if (classification.isComic) {
                              if (textOnly) return false;
                              if (draftComics &&
                                  draftComicSubtype != null &&
                                  !classification.subtypes.contains(
                                    draftComicSubtype,
                                  )) {
                                return false;
                              }
                              return true;
                            }
                            return !comicsOnly;
                          })
                          .expand((item) => item.genres)
                          .toSet()
                          .toList()
                        ..sort();
                  return result;
                }

                final applied = await showModalBottomSheet<bool>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  showDragHandle: true,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                  ),
                  builder: (sheetContext) => StatefulBuilder(
                    builder: (context, update) {
                      final sheetWishlistGenres = draftWishlistGenres();
                      final selectedDraftGenre =
                          sheetWishlistGenres.contains(draftGenre)
                          ? draftGenre
                          : null;
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Filtros',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            if (tab != 3)
                              SwitchListTile(
                                title: const Text('Apenas favoritos'),
                                secondary: const Icon(
                                  Icons.favorite_border_rounded,
                                ),
                                value: draftFavorites,
                                onChanged: (value) =>
                                    update(() => draftFavorites = value),
                              ),
                            if (!draftFavorites || tab == 3) ...[
                              const Text('Tipos de obra'),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  ChoiceChip(
                                    label: const Text('Todos'),
                                    selected:
                                        draftKinds.isEmpty && !draftComics,
                                    onSelected: (_) => update(() {
                                      draftKinds.clear();
                                      draftComics = false;
                                    }),
                                  ),
                                  for (final value in homeKinds)
                                    FilterChip(
                                      label: Text(kinds[value.index]),
                                      avatar: Icon(
                                        mediaKindIcon(value),
                                        size: 17,
                                      ),
                                      selected: draftKinds.contains(value),
                                      onSelected: (checked) => update(() {
                                        if (checked) {
                                          draftKinds.add(value);
                                        } else {
                                          draftKinds.remove(value);
                                        }
                                      }),
                                    ),
                                  if (splitReadingKinds)
                                    FilterChip(
                                      label: const Text('Quadrinhos'),
                                      avatar: const Icon(
                                        Icons.auto_stories_outlined,
                                        size: 17,
                                      ),
                                      selected: draftComics,
                                      onSelected: (checked) =>
                                          update(() => draftComics = checked),
                                    ),
                                ],
                              ),
                            ],
                            if (tab == 2 &&
                                ((draftFavorites &&
                                        favoriteCategory == 'Quadrinhos') ||
                                    (!draftFavorites && draftComics))) ...[
                              const SizedBox(height: 12),
                              const Text('Subtipo de quadrinho'),
                              MiauCategorySelect<String>(
                                selected: draftComicSubtype?.name ?? '',
                                tooltip: 'Escolher subtipo',
                                options: {
                                  '': 'Todos os subtipos',
                                  for (final subtype
                                      in DiscoverComicSubtype.values)
                                    subtype.name: subtype.label,
                                },
                                onChanged: (value) => update(() {
                                  draftComicSubtype = DiscoverComicSubtype
                                      .values
                                      .where((subtype) => subtype.name == value)
                                      .firstOrNull;
                                }),
                              ),
                            ],
                            if ((!draftFavorites &&
                                    !draftComics &&
                                    draftKinds.length == 1 &&
                                    draftKinds.contains(MediaKind.game)) ||
                                (draftFavorites &&
                                    favoriteCategory == 'Jogos')) ...[
                              const SizedBox(height: 12),
                              const Text('Plataforma'),
                              MiauCategorySelect<GamePlatformFilter>(
                                selected: draftPlatform,
                                options: const {
                                  GamePlatformFilter.all:
                                      'Todas as plataformas',
                                  GamePlatformFilter.steam: 'Steam',
                                  GamePlatformFilter.playstation: 'PlayStation',
                                  GamePlatformFilter.unlinked: 'Sem vínculo',
                                },
                                onChanged: (value) =>
                                    update(() => draftPlatform = value),
                              ),
                            ],
                            if (tab == 2 && !draftFavorites) ...[
                              const SizedBox(height: 12),
                              const Text('Gênero'),
                              MiauCategorySelect<String>(
                                selected: selectedDraftGenre ?? '',
                                tooltip: 'Escolher gênero',
                                options: {
                                  '': 'Todos os gêneros',
                                  for (final genre in sheetWishlistGenres)
                                    genre: genre,
                                },
                                onChanged: (value) => update(
                                  () =>
                                      draftGenre = value.isEmpty ? null : value,
                                ),
                              ),
                              SwitchListTile(
                                title: const Text('Jogos em promoção'),
                                subtitle: const Text(
                                  'Somente descontos Steam confirmados no cache válido. Não consulta preços automaticamente.',
                                ),
                                value: draftSalesOnly,
                                onChanged: (value) => update(() {
                                  draftSalesOnly = value;
                                  if (value) draftStreamingOnly = false;
                                }),
                              ),
                              SwitchListTile(
                                title: const Text('Nas minhas assinaturas'),
                                subtitle: Text(
                                  subscriptions.isEmpty && !hasGutenberg
                                      ? 'Configure Meus streamings ou carregue o catálogo Gutenberg no Descobrir.'
                                      : 'Streaming: disponibilidade regional recente no cache. Livros: catálogo Gutenberg instalado.',
                                ),
                                value: draftStreamingOnly,
                                onChanged:
                                    subscriptions.isEmpty &&
                                        !hasGutenberg &&
                                        !draftStreamingOnly
                                    ? null
                                    : (value) => update(() {
                                        draftStreamingOnly = value;
                                        if (value) draftSalesOnly = false;
                                      }),
                              ),
                            ],
                            if (tab == 3) ...[
                              if (diaryMode == 'history') ...[
                                const SizedBox(height: 12),
                                const Text('Período'),
                                MiauCategorySelect<String>(
                                  selected: draftPeriod,
                                  options: const {
                                    'all': 'Todo o histórico',
                                    'week': 'Últimos 7 dias',
                                    'month': 'Este mês',
                                    'year': 'Este ano',
                                  },
                                  onChanged: (value) =>
                                      update(() => draftPeriod = value),
                                ),
                              ],
                              const SizedBox(height: 12),
                              const Text('Gênero'),
                              MiauCategorySelect<String>(
                                selected: draftDiaryGenre ?? '',
                                options: {
                                  '': 'Todos os gêneros',
                                  for (final genre in diaryGenres) genre: genre,
                                },
                                onChanged: (value) => update(
                                  () => draftDiaryGenre = value.isEmpty
                                      ? null
                                      : value,
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Text('Minha avaliação mínima'),
                              MiauCategorySelect<double>(
                                selected: draftDiaryRating,
                                options: {
                                  0: 'Todas as avaliações',
                                  1: '1 estrela',
                                  2: '2 estrelas',
                                  3: '3 estrelas',
                                  4: '4 estrelas',
                                  5: '5 estrelas',
                                },
                                onChanged: (value) =>
                                    update(() => draftDiaryRating = value),
                              ),
                            ],
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.pop(sheetContext, true),
                              child: const Text('Aplicar filtros'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
                if (applied != true || !mounted) return;
                final allowedGenres = draftWishlistGenres();
                final nextGenre = allowedGenres.contains(draftGenre)
                    ? draftGenre
                    : null;
                Map<String, DateTime> streamingMatches = {};
                if (tab == 2 && !draftFavorites && draftStreamingOnly) {
                  streamingMatches = await cachedWishlistSubscriptions(
                    List.of(items),
                    view.prefs,
                    subscriptions,
                    country: streamingCountry,
                    isCancelled: () => !mounted,
                  );
                  if (!mounted) return;
                }
                rebuild(() {
                  if (tab != 3) {
                    if (draftFavorites) {
                      favoriteTabs.add(tab);
                    } else {
                      favoriteTabs.remove(tab);
                    }
                  }
                  filtersFor(tab)
                    ..clear()
                    ..addAll(draftKinds);
                  gamePlatformFilters[tab] = draftPlatform;
                  if (tab == 0) homeComicsSelected = draftComics;
                  if (tab == 2) {
                    wishlistComicsSelected = draftComics;
                    wishlistComicSubtype = draftComicSubtype;
                    wishlistGenre = nextGenre;
                    wishlistSalesOnly = draftSalesOnly;
                    wishlistStreamingOnly = draftStreamingOnly;
                    wishlistStreamingMatches = streamingMatches;
                    wishlistStreamingCountry = streamingCountry;
                    wishlistStreamingSubscriptions = subscriptions;
                  }
                  if (tab == 3) {
                    diaryPeriod = draftPeriod;
                    diaryGenre = draftDiaryGenre;
                    diaryMinimumRating = draftDiaryRating;
                  }
                  resetCategoryPreviews(tab);
                });
                _scheduleWishlistExpiry();
              },
            ),
          ],
        ),
        if (showComicSubtypeSelector) ...[
          const SizedBox(height: MiauSpacing.buttonGap),
          MiauCategorySelect<String>(
            selected: wishlistComicSubtype?.name ?? '',
            tooltip: 'Escolher subtipo',
            options: {
              '': 'Todos os subtipos',
              for (final subtype in DiscoverComicSubtype.values)
                subtype.name: subtype.label,
            },
            onChanged: (value) => rebuild(() {
              wishlistComicSubtype = DiscoverComicSubtype.values
                  .where((subtype) => subtype.name == value)
                  .firstOrNull;
              if (wishlistGenre != null) {
                final remaining = items
                    .where((item) {
                      if (item.status != MediaStatus.planned) return false;
                      if (candidateKinds.isNotEmpty &&
                          !candidateKinds.contains(item.kind)) {
                        return false;
                      }
                      if (item.kind != MediaKind.book) return true;
                      final classification = discoverComicClassification(item);
                      if (classification.isComic) {
                        if (wishlistTextBooksOnly) return false;
                        if (wishlistComicSubtype != null &&
                            !classification.subtypes.contains(
                              wishlistComicSubtype,
                            )) {
                          return false;
                        }
                        return true;
                      }
                      return !wishlistComicsOnly;
                    })
                    .expand((item) => item.genres)
                    .toSet();
                if (!remaining.contains(wishlistGenre)) {
                  wishlistGenre = null;
                }
              }
              resetCategoryPreviews(tab);
            }),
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
                  builder: (_) => CatalogScreen(
                    kind: kind,
                    query: query,
                    deferDetails: true,
                  ),
                ),
              );
              if (result == null || !mounted) return;
              final existing = items.where(
                (item) => sameCatalogWork(item, result),
              );
              await edit(
                existing.isEmpty ? result : existing.first,
                null,
                null,
                true,
              );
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
        if (tab == 0 && homeKinds.isEmpty)
          const ListTile(
            title: Text('Nenhuma categoria visível no Início'),
            subtitle: Text('Mostre categorias nos ajustes do Início.'),
          )
        else if (visible.isEmpty &&
            favoriteEpisodes.isEmpty &&
            (tab != 3 || historyCount == 0))
          MiauEmptyLibrary(
            kind: singleWishlistComics ? null : selectedKind,
            tab: tab,
            favorites: favorites,
            categoryLabel: singleWishlistComics ? 'quadrinhos' : null,
            iconOverride: singleWishlistComics
                ? Icons.auto_stories_outlined
                : null,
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
          child: entryCard(item, home: tab == 0, heroScope: tab),
        ),
      );
    }

    void addEntries(Iterable<MediaEntry> source) {
      final works = source.toList(growable: false);
      final width = MediaQuery.sizeOf(context).width;
      final desktop = useSideNavigation(width) && width >= 1100;
      if (!desktop) {
        for (final item in works) {
          addEntry(item);
        }
        return;
      }
      final usable = width - 218 - 32;
      final columns = tab == 0
          ? (usable / 410).floor().clamp(1, 4).toInt()
          : (usable / 170).floor().clamp(2, 10).toInt();
      for (var start = 0; start < works.length; start += columns) {
        final row = works.skip(start).take(columns).toList();
        builders.add(
          () => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < columns; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: i >= row.length
                        ? const SizedBox.shrink()
                        : tab == 0
                        ? entryCard(row[i], home: true, heroScope: tab)
                        : desktopPosterCard(row[i]),
                  ),
                ),
            ],
          ),
        );
      }
    }

    if (tab == 0) {
      final pinned = items
          .where(
            (item) =>
                pinnedIds.contains(item.id) &&
                homeKinds.contains(item.kind) &&
                !(item.status == MediaStatus.planned && isDiscoverComic(item)),
          )
          .toList();
      if (pinned.isNotEmpty) {
        builders.add(() => sectionHeading('Fixados', pinned.length));
        for (final item in pinned) {
          builders.add(
            () => ListTile(
              leading: item.kind == MediaKind.book
                  ? LibraryCoverTapTarget(
                      label: 'Ler ${item.title}',
                      onTap: savingProgress ? null : () => openHomeBook(item),
                      child: libraryEpubCover(item, smallPoster(item)),
                    )
                  : smallPoster(item),
              title: Text(item.title),
              trailing: const Icon(Icons.push_pin_rounded),
              onTap: savingProgress ? null : () => edit(item),
            ),
          );
        }
      }
    }
    void addDiaryTimeline(String key, List<LibraryActivity> events) {
      final limit = categoryPreviewLimits[key] ?? 30;
      DateTime? previousDay;
      for (final event in events.take(limit)) {
        final date = event.record.at.toLocal();
        final day = DateTime(date.year, date.month, date.day);
        if (day != previousDay) {
          builders.add(
            () => Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Text(
                MaterialLocalizations.of(context).formatFullDate(day),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
          );
          previousDay = day;
        }
        builders.add(() => activityCard(event.item, event.record));
      }
      if (events.length > limit) {
        builders.add(
          () => TextButton(
            onPressed: () =>
                rebuild(() => categoryPreviewLimits[key] = limit + 30),
            child: const Text('Carregar mais atividades'),
          ),
        );
      }
    }

    void addDiaryWork(MediaEntry item) {
      builders.add(
        () => KeyedSubtree(
          key: ValueKey('diary-${item.id}'),
          child: compactDiaryEntry(item),
        ),
      );
    }

    if (tab == 3) {
      if (diaryMode == 'history') {
        if (miauyomiHistoryEnabled) {
          builders.add(
            () => ListTile(
              dense: true,
              title: const Text('Capítulos do Miauyomi'),
              subtitle: Text(
                _miauyomiDiaryBusy
                    ? 'Consultando capítulos…'
                    : _miauyomiDiaryFailed
                    ? 'Não foi possível consultar. Tente novamente.'
                    : !_miauyomiDiaryLoaded
                    ? 'Atualize para receber os capítulos registrados.'
                    : _miauyomiDiaryCursor != null
                    ? 'Há mais capítulos registrados.'
                    : 'Consulta concluída. Apenas obras da edição atual aparecem.',
              ),
              trailing: IconButton(
                tooltip: 'Atualizar capítulos do Miauyomi',
                onPressed: _miauyomiDiaryBusy
                    ? null
                    : () => _loadMiauyomiDiary(refresh: true),
                icon: const Icon(Icons.refresh),
              ),
            ),
          );
        }
        addDiaryTimeline(
          '3:timeline',
          activity.where((event) => !event.item.isFanfic).toList(),
        );
        if (miauyomiHistoryEnabled && _miauyomiDiaryCursor != null) {
          builders.add(
            () => TextButton(
              onPressed: _miauyomiDiaryBusy
                  ? null
                  : () => _loadMiauyomiDiary(refresh: false),
              child: const Text('Carregar mais capítulos do Miauyomi'),
            ),
          );
        }
        final fanficEvents = activity
            .where((event) => event.item.isFanfic)
            .toList();
        if (fanficEvents.isNotEmpty) {
          builders.add(() => sectionHeading('Fanfics', fanficEvents.length));
          addDiaryTimeline('3:fanfic-timeline', fanficEvents);
        }
      } else {
        for (final item in visible.where((item) => !item.isFanfic)) {
          addDiaryWork(item);
        }
        final fanfics = visible.where((item) => item.isFanfic).toList();
        if (fanfics.isNotEmpty) {
          builders.add(() => sectionHeading('Fanfics', fanfics.length));
          for (final item in fanfics) {
            addDiaryWork(item);
          }
        }
      }
    } else if (tab == 2 && !favorites) {
      final groups = <(String, String, List<MediaEntry>)>[
        (
          '2:watch',
          'Quero assistir',
          visible
              .where(
                (item) =>
                    item.kind != MediaKind.game && item.kind != MediaKind.book,
              )
              .toList(),
        ),
        (
          '2:play',
          'Quero jogar',
          visible.where((item) => item.kind == MediaKind.game).toList(),
        ),
        (
          '2:read',
          'Quero ler',
          visible
              .where(
                (item) =>
                    item.kind == MediaKind.book &&
                    !item.isFanfic &&
                    !isDiscoverComic(item),
              )
              .toList(),
        ),
        (
          '2:comics',
          'Quadrinhos',
          visible
              .where(
                (item) =>
                    item.kind == MediaKind.book &&
                    !item.isFanfic &&
                    isDiscoverComic(item),
              )
              .toList(),
        ),
        (
          '2:fanfic',
          'Fanfics',
          visible.where((item) => item.isFanfic).toList(),
        ),
      ];
      for (final (key, title, source) in groups) {
        if (source.isEmpty) continue;
        final isGame = key == '2:play';
        final kind = isGame
            ? MediaKind.game
            : key == '2:read' || key == '2:comics' || key == '2:fanfic'
            ? MediaKind.book
            : MediaKind.series;
        final order = readWishlistOrder(view.prefs, isGame);
        final group = sortHomeEntries(source, order);
        final width = MediaQuery.sizeOf(context).width;
        final usable = width - (useSideNavigation(width) ? 218 : 0) - 32;
        final columns = (usable / 82).floor().clamp(2, 8).toInt();
        final shown = (categoryPreviewLimits[key] ?? columns)
            .clamp(0, group.length)
            .toInt();
        final expanded = shown >= group.length;
        builders.add(
          () => Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 6),
            child: Wrap(
              spacing: MiauSpacing.buttonGap,
              runSpacing: MiauSpacing.buttonGap,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '$title (${group.length})',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                HomeSectionOrderButton(
                  key: ValueKey('wishlist-order-$key'),
                  kind: kind,
                  wishlist: true,
                  tooltip: key == '2:comics' ? 'Ordenar Quadrinhos' : null,
                  value: order,
                  onChanged: (value) async {
                    final saved = await view.prefs.setString(
                      wishlistOrderKey(isGame),
                      value.name,
                    );
                    if (!mounted) return;
                    if (saved) {
                      rebuild(() => categoryPreviewLimits.remove(key));
                    } else {
                      ScaffoldMessenger.of(viewContext).showSnackBar(
                        const SnackBar(
                          content: Text('Não foi possível salvar a ordenação.'),
                        ),
                      );
                    }
                  },
                ),
                if (group.length > columns)
                  TextButton(
                    onPressed: () => rebuild(() {
                      categoryPreviewLimits[key] = expanded
                          ? columns
                          : group.length;
                    }),
                    child: Text(expanded ? 'Ver menos' : 'Ver todas'),
                  ),
              ],
            ),
          ),
        );
        for (var start = 0; start < shown; start += columns) {
          final row = group
              .skip(start)
              .take((shown - start).clamp(0, columns).toInt())
              .toList();
          builders.add(
            () => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < columns; i++)
                  Expanded(
                    child: i < row.length
                        ? Padding(
                            padding: const EdgeInsets.all(3),
                            child: _wishlistPoster(context, row[i]),
                          )
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          );
        }
      }
    } else if (tab != 4) {
      if (selectedKind == null || tab == 0 || selectedKind == MediaKind.book) {
        for (final category in homeKinds) {
          final categorySource = visible
              .where((item) => item.kind == category)
              .toList();
          if (categorySource.isEmpty) continue;
          final separateComics =
              splitReadingKinds && category == MediaKind.book;
          final sections =
              <(String, String, List<MediaEntry>, List<MediaEntry>)>[
                if (separateComics) ...[
                  (
                    '$tab:works:${category.name}',
                    kinds[category.index],
                    categorySource
                        .where(
                          (item) => !item.isFanfic && !isDiscoverComic(item),
                        )
                        .toList(),
                    categorySource
                        .where(
                          (item) => item.isFanfic && !isDiscoverComic(item),
                        )
                        .toList(),
                  ),
                  (
                    '$tab:works:comics',
                    'Quadrinhos',
                    categorySource
                        .where(
                          (item) => !item.isFanfic && isDiscoverComic(item),
                        )
                        .toList(),
                    categorySource
                        .where((item) => item.isFanfic && isDiscoverComic(item))
                        .toList(),
                  ),
                ] else
                  (
                    '$tab:works:${category.name}',
                    kinds[category.index],
                    categorySource.where((item) => !item.isFanfic).toList(),
                    categorySource.where((item) => item.isFanfic).toList(),
                  ),
              ];
          for (final (key, sectionTitle, regularSource, fanficSource)
              in sections) {
            final source = [...regularSource, ...fanficSource];
            if (source.isEmpty) continue;
            final comics = key == '$tab:works:comics';
            final sectionId = comics ? 'comics' : category.name;
            final collapsed =
                tab == 0 &&
                (comics
                    ? view.prefs.getBool(homeComicsCollapsedKey) == true
                    : homeCollapsed.contains(category));
            final order = readHomeOrder(view.prefs, category, comics: comics);
            final group = tab == 0
                ? sortHomeCategoryEntries(
                    source,
                    order,
                    prioritizePlannedFilms:
                        category == MediaKind.film && !favorites,
                  )
                : source;
            // The Home category header counts only its regular rows. A
            // fanfic-only group keeps the existing collapse/order controls
            // under its real heading instead of creating an empty category.
            final fanficOnlyHeading = tab == 0 && regularSource.isEmpty;
            final homeHeadingTitle = fanficOnlyHeading
                ? 'Fanfics'
                : sectionTitle;
            final homeHeadingCount = fanficOnlyHeading
                ? fanficSource.length
                : regularSource.length;
            builders.add(
              () => tab != 0
                  ? sectionHeading(sectionTitle, group.length)
                  : Padding(
                      padding: const EdgeInsets.only(top: 12, bottom: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: HomeSectionCollapseButton(
                              key: ValueKey('home-collapse-$sectionId'),
                              title: homeHeadingTitle,
                              count: homeHeadingCount,
                              collapsed: collapsed,
                              onToggle: () async {
                                final saved = comics
                                    ? await view.prefs.setBool(
                                        homeComicsCollapsedKey,
                                        !collapsed,
                                      )
                                    : await setHomeCategoryCollapsed(
                                        view.prefs,
                                        category,
                                        !collapsed,
                                      );
                                if (!mounted) return;
                                if (saved) {
                                  rebuild(() {});
                                } else {
                                  ScaffoldMessenger.of(
                                    viewContext,
                                  ).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Não foi possível salvar esta seção.',
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                          HomeSectionOrderButton(
                            key: ValueKey('home-order-$sectionId'),
                            kind: category,
                            value: order,
                            onChanged: (value) async {
                              final saved = await view.prefs.setString(
                                comics
                                    ? homeComicsOrderKey
                                    : homeOrderKey(category),
                                value.name,
                              );
                              if (!mounted) return;
                              if (saved) {
                                rebuild(
                                  () => categoryPreviewLimits.remove(key),
                                );
                              } else {
                                ScaffoldMessenger.of(viewContext).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Não foi possível salvar a ordenação.',
                                    ),
                                  ),
                                );
                              }
                            },
                          ),
                        ],
                      ),
                    ),
            );
            if (collapsed) continue;
            final regular = group.where((item) => !item.isFanfic).toList();
            final limit = categoryPreviewLimit(key, regular.length, preview);
            addEntries(regular.take(limit));
            if (preview && regular.length > 5) {
              builders.add(() => categoryPreviewButton(key, regular.length));
            }
            final fanfics = group.where((item) => item.isFanfic).toList();
            if (fanfics.isNotEmpty) {
              final fanficKey = key == '$tab:works:comics'
                  ? '$tab:works:comics-fanfic'
                  : '$tab:works:fanfic';
              if (!fanficOnlyHeading) {
                builders.add(() => sectionHeading('Fanfics', fanfics.length));
              }
              final shown = categoryPreviewLimit(
                fanficKey,
                fanfics.length,
                preview,
              );
              addEntries(fanfics.take(shown));
              if (preview && fanfics.length > 5) {
                builders.add(
                  () => categoryPreviewButton(fanficKey, fanfics.length),
                );
              }
            }
          }
        }
      } else {
        addEntries(visible);
      }
    }
    return ListView.builder(
      key: PageStorageKey<int>(tab),
      padding: const EdgeInsets.all(16),
      itemCount: builders.length,
      itemBuilder: (_, index) => builders[index](),
    );
  }

  Widget _wishlistPoster(BuildContext context, MediaEntry item) => Column(
    key: ValueKey('wishlist-work-${item.id}'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AspectRatio(
        aspectRatio: 2 / 3,
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) => InkWell(
              onTap: savingProgress ? null : () => edit(item),
              onLongPress: savingProgress ? null : () => showWorkActions(item),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: libraryEpubCover(
                      item,
                      MediaPoster(
                        url: item.poster,
                        height: constraints.maxHeight,
                        kind: item.kind,
                      ),
                    ),
                  ),
                  if (item.favorite)
                    const Positioned(
                      top: 4,
                      right: 4,
                      child: Icon(Icons.favorite_rounded, size: 16),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 5),
      Text(
        item.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      IconButton(
        tooltip: 'Opções da obra',
        visualDensity: VisualDensity.compact,
        onPressed: savingProgress ? null : () => showWorkActions(item),
        icon: const Icon(Icons.more_horiz_rounded, size: 18),
      ),
    ],
  );

  bool _hasFreshWishlistSale(MediaEntry item) {
    final id = steamPriceAppId(item);
    if (id == null) return false;
    try {
      final raw = view.prefs.getString('steam_price_br_v1:$id');
      if (raw == null) return false;
      final quote = GamePriceQuote.fromJson(jsonDecode(raw), id, steam: true);
      return quote.freshAt(DateTime.now(), steam: true) && quote.discounted;
    } catch (_) {
      return false;
    }
  }
}

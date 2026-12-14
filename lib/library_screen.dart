part of 'main.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.prefs,
    this.store,
    this.initialEntries,
    this.themeMode = ThemeMode.system,
    this.onThemeChanged,
    this.palette = MiauPalette.original,
    this.onPaletteChanged,
  });

  final SharedPreferences prefs;
  final LibraryStore? store;
  final List<MediaEntry>? initialEntries;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeChanged;
  final MiauPalette palette;
  final ValueChanged<MiauPalette>? onPaletteChanged;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver {
  LibraryScreen get view => widget;
  BuildContext get viewContext => context;

  void rebuild(VoidCallback change) {
    if (mounted) setState(change);
  }

  late final ReleaseCalendarController calendar;
  DateTime? lastRefresh;

  void calendarChanged() {
    if (mounted) setState(() {});
  }

  void refreshCalendar({bool force = false}) {
    if (!Platform.isAndroid || !mounted) return;
    if (calendar.busy && !force) return;
    final now = DateTime.now();
    if (force ||
        lastRefresh == null ||
        now.difference(lastRefresh!) > const Duration(minutes: 30)) {
      lastRefresh = now;
      calendar.refresh(items);
    }
  }

  Future<void> openReleaseNotification() async {
    if (!Platform.isAndroid || !mounted) return;
    try {
      final id = await androidServices.invokeMethod<String>(
        'consumeReleaseEntry',
      );
      if (!mounted || id == null) return;
      for (final item in items) {
        if (item.id == id) {
          if (item.episodic && item.status == MediaStatus.active) {
            await openHomeEpisode(item);
          } else {
            await edit(item);
          }
          break;
        }
      }
    } catch (_) {
      // No native release link available.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refreshCalendar();
      syncSteamOnOpen();
      syncPlayStationOnOpen();
      openReleaseNotification();
    }
  }

  Future<void> openCalendar() async {
    refreshCalendar(force: true);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => ReleaseCalendarPage(
          controller: calendar,
          entries: items,
          onOpen: (entry) => edit(entry),
        ),
      ),
    );
  }

  late final List<MediaEntry> items;
  int tab = 0;
  final pages = PageController();
  final searchController = TextEditingController();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isAndroid) androidServices.setMethodCallHandler(null);
    calendar.removeListener(calendarChanged);
    calendar.dispose();
    pages.dispose();
    searchController.dispose();
    super.dispose();
  }

  void selectTab(int value) {
    if (revealedId != null) setState(() => revealedId = null);
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(value);
    } else {
      pages.animateToPage(
        value,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    }
  }

  MediaKind kind = MediaKind.series;
  final categoryFilters = <int, Set<MediaKind>>{};
  final gamePlatformFilters = <int, GamePlatformFilter>{};
  Set<MediaKind> filtersFor(int page) =>
      categoryFilters.putIfAbsent(page, () => <MediaKind>{});
  MediaKind? singleCategory(int page) =>
      filtersFor(page).length == 1 ? filtersFor(page).single : null;
  final favoriteTabs = <int>{};
  final favoriteCategories = <int, String>{};
  late final Set<String> diaryOpen;
  final diaryHistoryExpanded = <MediaKind>{};
  final episodeRuntimes = <String, int>{};
  String? revealedId;
  double cardDrag = 0;
  bool savingProgress = false;
  String? confirmingEpisodeId;
  String query = '';

  @override
  void initState() {
    super.initState();
    final original =
        widget.initialEntries ??
        decodeLibrary(widget.prefs.getString('library_v1') ?? '[]');
    items = separateGameAccounts(original);
    calendar = ReleaseCalendarController(widget.prefs)..restore();
    calendar.addListener(calendarChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (Platform.isAndroid) {
        androidServices.setMethodCallHandler((call) async {
          if (call.method == 'releaseOpened') await openReleaseNotification();
        });
      }
      if (items.length != original.length) {
        writeLibrary(items);
      }
      calendar.schedule(items);
      refreshCalendar(force: true);
      syncSteamOnOpen();
      syncPlayStationOnOpen();
      openReleaseNotification();
    });
    diaryOpen =
        (widget.prefs.getStringList('diary_open_sections') ?? ['history'])
            .toSet();
  }

  bool syncingSteam = false;
  DateTime? steamAttempt;

  Future<void> syncSteamOnOpen({bool force = false}) async {
    if (!Platform.isAndroid || syncingSteam || !mounted || savingProgress) {
      return;
    }
    final last = widget.prefs.getInt('steam_last_sync') ?? 0;
    if (!force &&
        DateTime.now().millisecondsSinceEpoch - last <
            const Duration(hours: 12).inMilliseconds) {
      return;
    }
    if (!items.any((entry) => entry.steamAppId != null)) return;
    if (!force &&
        steamAttempt != null &&
        DateTime.now().difference(steamAttempt!) <
            const Duration(minutes: 15)) {
      return;
    }
    steamAttempt = DateTime.now();
    syncingSteam = true;
    final client = http.Client();
    try {
      final key = await storage.read(key: 'steam_api_key');
      final id = await storage.read(key: 'steam_id');
      if (key == null || id == null) return;
      final api = SteamApi(
        client,
        key,
        id,
        cache: GameDetailsCache(widget.prefs),
      );
      final now = DateTime.now();
      final fullKey = 'steam_full_sync:${GameDetailsCache.fingerprint(id)}';
      final fullAt = widget.prefs.getInt(fullKey) ?? 0;
      final full =
          force ||
          now.millisecondsSinceEpoch - fullAt >=
              const Duration(days: 7).inMilliseconds;
      final games = full ? await api.owned() : await api.recentlyPlayed();
      final tracked = {
        for (final item in items)
          if (item.steamAppId != null) item.steamAppId!: item,
      };
      var refreshed = 0;
      var partialAchievements = false;
      for (final game in games) {
        if (refreshed >= 5) break;
        final old = tracked[game.steamAppId];
        if (old == null) continue;
        if (!force &&
            game.steamMinutes == old.steamMinutes &&
            old.steamAchievements != null &&
            old.steamUnlocked != null) {
          continue;
        }
        refreshed++;
        try {
          final details = await api.achievements(game.steamAppId!, force: true);
          if (details != null) {
            game.steamUnlocked = details.unlocked;
            game.steamAchievements = details.total;
          } else {
            partialAchievements = true;
          }
        } catch (_) {
          partialAchievements = true;
          /* Keep previous achievements. */
        }
      }
      if (!mounted || savingProgress) return;
      // Do not apply a response from an account that was disconnected or changed.
      if (await storage.read(key: 'steam_api_key') != key ||
          await storage.read(key: 'steam_id') != id) {
        return;
      }
      if (!mounted || savingProgress) return;
      if (await saveSteamLibrary(mergeSteam(items, games, addNew: false))) {
        if (!partialAchievements) {
          if (full) {
            await widget.prefs.setInt(fullKey, now.millisecondsSinceEpoch);
          }
          await widget.prefs.setInt(
            'steam_last_sync',
            DateTime.now().millisecondsSinceEpoch,
          );
        }
      }
    } catch (_) {
      // Keep previously synchronized data and never expose credentials.
    } finally {
      client.close();
      syncingSteam = false;
    }
  }

  bool syncingPlayStation = false;
  DateTime? psnAttempt;

  Future<void> syncPlayStationOnOpen({bool force = false}) async {
    if (!Platform.isAndroid ||
        syncingPlayStation ||
        !mounted ||
        savingProgress) {
      return;
    }
    final last = widget.prefs.getInt('psn_last_sync') ?? 0;
    if (!force &&
        DateTime.now().millisecondsSinceEpoch - last <
            const Duration(hours: 12).inMilliseconds) {
      return;
    }
    if (!items.any((entry) => entry.playStation.isNotEmpty)) return;
    if (!force &&
        psnAttempt != null &&
        DateTime.now().difference(psnAttempt!) < const Duration(minutes: 15)) {
      return;
    }
    psnAttempt = DateTime.now();
    syncingPlayStation = true;
    final client = http.Client();
    try {
      final token = await PsnSession.access(client);
      if (token == null || token.isEmpty) return;
      final api = PlayStationApi(client, token);
      final now = DateTime.now();
      final fullAt = widget.prefs.getInt('psn_last_full_sync') ?? 0;
      final full =
          force ||
          last == 0 ||
          now.millisecondsSinceEpoch - fullAt >=
              const Duration(days: 7).inMilliseconds;
      final result = await api.syncLibrary(
        since: full
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                last,
              ).subtract(const Duration(hours: 24)),
      );
      final games = [...result.played, ...result.trophies];
      if (await PsnSession.access(client) != token ||
          !mounted ||
          savingProgress) {
        return;
      }
      if (await saveSteamLibrary(
            mergePlayStation(items, games, addNew: false),
          ) &&
          !result.partial) {
        if (full) {
          await widget.prefs.setInt(
            'psn_last_full_sync',
            now.millisecondsSinceEpoch,
          );
        }
        await widget.prefs.setInt(
          'psn_last_sync',
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {
      // Preserve local data; reconnect manually if authorization expired.
    } finally {
      client.close();
      syncingPlayStation = false;
    }
  }

  Future<bool> writeLibrary(List<MediaEntry> next) async {
    final store = widget.store;
    // Existing widget tests can inject SharedPreferences without a platform DB.
    if (store == null) {
      return widget.prefs.setString(
        LibraryStore.legacyKey,
        encodeLibrary(next),
      );
    }
    return store.save(next);
  }

  Future<bool> writeEntry(int index, MediaEntry next) async {
    if (index < 0 || index >= items.length || items[index].id != next.id) {
      return false;
    }
    final store = widget.store;
    if (store != null) return store.saveEntry(next);
    return writeLibrary([...items]..[index] = next);
  }

  Future<bool> saveSteamLibrary(List<MediaEntry> next) async {
    if (savingProgress || !mounted) return false;
    setState(() => savingProgress = true);
    try {
      final ok = await writeLibrary(next);
      if (ok && mounted) {
        setState(() {
          items.clear();
          items.addAll(next);
        });
      }
      return ok;
    } finally {
      if (mounted) setState(() => savingProgress = false);
    }
  }

  Future<void> save() async {
    setState(() {});
    final ok = await writeLibrary(items);
    if (ok && mounted) {
      await calendar.schedule(items);
      refreshCalendar(force: true);
    }
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar os dados.')),
      );
    }
  }

  Future<void> refreshMetadata(MediaEntry item) async {
    if (savingProgress) return;
    final client = ApiCacheClient(http.Client(), widget.prefs);
    try {
      final details = await Catalog(client).details(
        item,
        omdb: await storage.read(key: 'omdb') ?? '',
        rawg: await storage.read(key: 'rawg') ?? '',
        tmdb: await storage.read(key: 'tmdb') ?? '',
      );
      if (!mounted || !items.contains(item)) return;
      final data = item.toJson();
      final updated = details.toJson();
      for (final key in [
        'synopsis',
        'externalRating',
        'releaseYear',
        'runtimeMinutes',
        'genres',
        'platforms',
        'externalIds',
      ]) {
        final value = updated[key];
        if (value != null &&
            value != '' &&
            (value is! List || value.isNotEmpty)) {
          data[key] = value;
        }
      }
      if (details.total > item.total) data['total'] = details.total;
      items[items.indexOf(item)] = MediaEntry.fromJson(data);
      await save();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível atualizar os metadados.'),
          ),
        );
      }
    } finally {
      client.close();
    }
  }

  Future<void> edit([MediaEntry? entry, MediaKind? customKind]) async {
    if (savingProgress) return;
    final film = entry;
    if (film != null &&
        film.kind == MediaKind.film &&
        film.source.isNotEmpty &&
        (film.runtimeMinutes ?? 0) <= 0) {
      final client = ApiCacheClient(http.Client(), widget.prefs);
      try {
        final runtime = await Catalog(client).filmRuntime(
          film,
          tmdb: await storage.read(key: 'tmdb') ?? '',
          omdb: await storage.read(key: 'omdb') ?? '',
        );
        if (!mounted) return;
        if (runtime != null) {
          final index = items.indexWhere((item) => item.id == film.id);
          final current = index < 0 ? film : items[index];
          final enriched = MediaEntry.fromJson({
            ...current.toJson(),
            'runtimeMinutes': runtime,
          });
          if (index < 0) {
            entry = enriched;
          } else if (!savingProgress) {
            savingProgress = true;
            try {
              if (await writeEntry(index, enriched) && mounted) {
                setState(() => items[index] = enriched);
                entry = enriched;
              }
            } finally {
              if (mounted) setState(() => savingProgress = false);
            }
          }
        }
      } catch (_) {
        // Keep the existing film usable even if metadata is unavailable.
      } finally {
        client.close();
      }
    }
    if (!mounted || savingProgress) return;

    final result = await showDialog<MediaEntry>(
      context: context,
      builder: (context) => EntryDialog(
        kind: entry?.kind ?? customKind ?? (singleCategory(tab) ?? kind),
        entry: entry,
      ),
    );
    if (result == null || !mounted) return;
    final index = items.indexWhere((item) => item.id == result.id);
    if (index < 0) {
      if (items.any((item) => sameCatalogWork(item, result))) return;
      items.add(result);
    } else {
      items[index] = result;
    }
    await save();
  }

  Future<void> correctActivity(MediaEntry item, ActivityRecord record) async {
    if (savingProgress) return;
    final selected = await showDatePicker(
      context: context,
      initialDate: record.at.toLocal(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now().isBefore(record.at)
          ? record.at.toLocal()
          : DateTime.now(),
    );
    if (selected == null || !mounted) return;
    final index = items.indexOf(item);
    final position = item.history.indexOf(record);
    if (index < 0 || position < 0) return;
    final next = MediaEntry.fromJson(item.toJson());
    final local = record.at.toLocal();
    next.history[position] = ActivityRecord(
      DateTime(
        selected.year,
        selected.month,
        selected.day,
        local.hour,
        local.minute,
      ),
      record.episode,
      record.label,
      minutes: record.minutes,
    );
    if (await writeEntry(index, next)) {
      if (mounted) setState(() => items[index] = next);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível corrigir a data.')),
      );
    }
  }

  Future<void> editActivity(MediaEntry item, ActivityRecord record) async {
    if (savingProgress) return;
    final option = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Editar atividade'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'date'),
            child: const Text('Corrigir data'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'duration'),
            child: const Text('Registrar duração'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: Text(
              'Excluir registro',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (!mounted || option == null) return;
    if (option == 'date') {
      await correctActivity(item, record);
      return;
    }
    final index = items.indexOf(item);
    final position = item.history.indexOf(record);
    if (index < 0 || position < 0) return;
    final next = MediaEntry.fromJson(item.toJson());
    if (option == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Excluir registro do diário?'),
          content: const Text(
            'A atividade será removida das estatísticas, mas o progresso da obra será mantido.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      next.history.removeAt(position);
    } else {
      final minutes = await showDurationDialog(context, record.minutes);
      if (!mounted || minutes == null) return;
      next.history[position] = ActivityRecord(
        record.at,
        record.episode,
        record.label,
        minutes: minutes == 0 ? null : minutes,
      );
    }
    if (await writeEntry(index, next)) {
      if (mounted) setState(() => items[index] = next);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar a atividade.')),
      );
    }
  }

  Future<void> toggleFavorite(MediaEntry item) async {
    if (savingProgress) return;
    final index = items.indexOf(item);
    if (index < 0) return;
    final next = MediaEntry.fromJson(item.toJson())..favorite = !item.favorite;
    setState(() => savingProgress = true);
    try {
      if (await writeEntry(index, next)) {
        if (mounted) setState(() => items[index] = next);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar o favorito.')),
        );
      }
    } finally {
      if (mounted) setState(() => savingProgress = false);
    }
  }

  Future<void> manageEpisodes(MediaEntry item) async {
    if (savingProgress) return;
    final next = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (_) => EpisodeListPage(entry: item, prefs: widget.prefs),
      ),
    );
    if (next == null || !mounted) return;
    final index = items.indexWhere((entry) => entry.id == next.id);
    if (index < 0) return;
    if (await writeEntry(index, next)) {
      if (mounted) {
        setState(() => items[index] = next);
        await calendar.schedule(items);
        refreshCalendar(force: true);
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar os episódios.')),
      );
    }
  }

  Future<void> addOnline() async {
    if (savingProgress) return;
    final selected = singleCategory(tab);
    final category =
        selected ??
        await showDialog<MediaKind>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Categoria da obra'),
            children: [
              for (final value in MediaKind.values)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, value),
                  child: Text(kinds[value.index]),
                ),
            ],
          ),
        );
    if (category == null || !mounted) return;
    var custom = false;
    final result = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (context) => CatalogScreen(
          kind: category,
          query: '',
          onCustom: () {
            custom = true;
            Navigator.pop(context);
          },
        ),
      ),
    );
    if (custom && mounted) {
      await edit(null, category);
      return;
    }
    if (result == null || !mounted) return;
    final existing = items.where((item) => sameCatalogWork(item, result));
    await edit(existing.isEmpty ? result : existing.first);
  }

  Future<void> remove(MediaEntry item) async {
    if (savingProgress) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir obra?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => revealedId = null);
    if (confirmed != true) return;
    items.remove(item);
    await save();
  }

  Future<void> registerGameActivity(MediaEntry item) async {
    if (savingProgress) return;
    final choice = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: Duration(milliseconds: 220)),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.sports_esports_outlined),
                title: const Text('Registrar sessão'),
                subtitle: const Text('Continuar jogando'),
                onTap: () => Navigator.pop(context, false),
              ),
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('Zerei o jogo'),
                subtitle: const Text('Marcar como concluído'),
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    await advanceEntry(item, gameSession: !choice);
  }

  Future<void> advanceEntry(MediaEntry item, {bool gameSession = false}) async {
    if (savingProgress) return;
    final animate = item.episodic && !MediaQuery.disableAnimationsOf(context);
    int? minutes = item.episodic
        ? episodeRuntimes['${item.id}:${item.nextUnwatched}']
        : null;
    if (item.kind == MediaKind.game || item.kind == MediaKind.film) {
      final result = await showDurationDialog(
        context,
        item.kind == MediaKind.film ? item.runtimeMinutes : null,
      );
      if (!mounted || result == null) return;
      minutes = result == 0 ? null : result;
    }
    if (!mounted || savingProgress) return;
    final previous = MediaEntry.fromJson(item.toJson());
    final index = items.indexOf(item);
    if (index < 0) return;
    final next = MediaEntry.fromJson(item.toJson())
      ..recordActivity(DateTime.now(), gameSession: gameSession);
    if (!mounted || savingProgress || !items.contains(item)) return;
    if (minutes != null &&
        minutes > 0 &&
        next.history.length > previous.history.length) {
      final record = next.history.last;
      next.history[next.history.length - 1] = ActivityRecord(
        record.at,
        record.episode,
        record.label,
        minutes: minutes,
      );
    }
    setState(() => savingProgress = true);
    try {
      if (!await writeEntry(index, next)) {
        throw StateError('Falha ao salvar');
      }
      if (!mounted) return;
      if (animate && next.progress > previous.progress) {
        setState(() {
          confirmingEpisodeId = item.id;
          revealedId = null;
        });
        await WidgetsBinding.instance.endOfFrame;
        await Future<void>.delayed(episodeConfirmationDuration);
        if (!mounted) return;
      }
      setState(() {
        items[index] = next;
        confirmingEpisodeId = null;
      });
      await calendar.schedule(items);
      if (!mounted) return;
      refreshCalendar(force: true);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            persist: false,
            content: Row(
              children: [
                Expanded(
                  child: Text(
                    gameSession
                        ? 'Sessão de jogo registrada!'
                        : item.episodic
                        ? 'Episódio assistido!'
                        : 'Progresso salvo!',
                  ),
                ),
                if (next.history.length > previous.history.length)
                  IconButton(
                    tooltip: 'Compartilhar atividade',
                    color: Theme.of(context).colorScheme.onInverseSurface,
                    icon: const Icon(Icons.share_outlined),
                    onPressed: () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      openShareCard(context, next, record: next.history.last);
                    },
                  ),
              ],
            ),
            action: SnackBarAction(
              label: 'Desfazer',
              onPressed: () async {
                if (!mounted || savingProgress || !items.contains(next)) return;
                final position = items.indexOf(next);
                setState(() => savingProgress = true);
                try {
                  if (await writeEntry(position, previous) && mounted) {
                    setState(() => items[position] = previous);
                    await calendar.schedule(items);
                    refreshCalendar(force: true);
                  }
                } finally {
                  if (mounted) setState(() => savingProgress = false);
                }
              },
            ),
          ),
        );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar o progresso.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          savingProgress = false;
          confirmingEpisodeId = null;
        });
      }
    }
  }

  Future<bool> markOpenedEpisode(
    String id,
    int number,
    int? minutes,
    bool value,
  ) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final current = items[index];
    if (current.watchedEpisodes.contains(number) == value) return true;
    final next = MediaEntry.fromJson(current.toJson());
    next.setEpisodeWatched(
      number,
      value,
      at: DateTime.now(),
      minutes: minutes ?? episodeRuntimes['$id:$number'],
    );
    if (next.watchedEpisodes.contains(number) != value) return false;
    return persistOpenedEntry(index, next);
  }

  Future<bool> saveEpisodeFavorite(String id, int number, bool value) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final next = MediaEntry.fromJson(items[index].toJson());
    next.setEpisodeFavorite(number, value);
    if (next.favoriteEpisodes.contains(number) != value) return false;
    return persistOpenedEntry(index, next);
  }

  Future<bool> saveEpisodeReaction(
    String id,
    int number,
    double rating,
    String review,
    String emotion,
  ) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0 || !items[index].watchedEpisodes.contains(number)) {
      return false;
    }
    final next = MediaEntry.fromJson(items[index].toJson());
    final key = 'episode:$number';
    if (rating == 0) {
      next.subRatings.remove(key);
    } else {
      next.subRatings[key] = rating;
    }
    if (review.isEmpty) {
      next.subReviews.remove(key);
    } else {
      next.subReviews[key] = review;
    }
    if (emotion.isEmpty) {
      next.subEmotions.remove(key);
    } else {
      next.subEmotions[key] = emotion;
    }
    return persistOpenedEntry(index, next);
  }

  Future<bool> persistOpenedEntry(int index, MediaEntry next) async {
    if (!mounted || savingProgress) return false;
    setState(() => savingProgress = true);
    try {
      if (!await writeEntry(index, next)) {
        return false;
      }
      if (!mounted) return true;
      final previous = items[index];
      setState(() => items[index] = next);
      try {
        if (next.episodic &&
            (previous.status != next.status ||
                previous.progress != next.progress ||
                previous.nextUnwatched != next.nextUnwatched)) {
          await calendar.schedule(items);
          refreshCalendar();
        }
      } catch (_) {
        // The activity was saved even if notification scheduling fails.
      }
      return true;
    } finally {
      if (mounted) setState(() => savingProgress = false);
    }
  }

  Future<void> openHomeEpisode(MediaEntry item, {int? initialEpisode}) async {
    final client = ApiCacheClient(http.Client(), widget.prefs);
    Future<EpisodeInfo?> load() async {
      try {
        final key = item.kind == MediaKind.series
            ? await storage.read(key: 'tmdb') ?? ''
            : '';
        final info = await nextEpisode(
          Catalog(client),
          item,
          tmdb: key,
          episodeNumber: initialEpisode,
        );
        if (info?.minutes != null && info!.minutes! > 0) {
          episodeRuntimes['${item.id}:${initialEpisode ?? item.nextUnwatched}'] =
              info.minutes!;
        }
        return info;
      } catch (_) {
        return null;
      }
    }

    try {
      await openEpisodeDetails(
        context,
        item,
        load(),
        initialEpisode: initialEpisode,
        prefs: widget.prefs,
        loadEpisode: (number) async {
          try {
            final key = item.kind == MediaKind.series
                ? await storage.read(key: 'tmdb') ?? ''
                : '';
            return await nextEpisode(
              Catalog(client),
              item,
              tmdb: key,
              episodeNumber: number,
            );
          } catch (_) {
            return null;
          }
        },
        onOpenDetails: () => manageEpisodes(item),
        onWatched: (number, minutes, value) =>
            markOpenedEpisode(item.id, number, minutes, value),
        onFavorite: (number, value) =>
            saveEpisodeFavorite(item.id, number, value),
        onReaction: (number, rating, review, emotion) =>
            saveEpisodeReaction(item.id, number, rating, review, emotion),
      );
    } finally {
      client.close();
    }
  }

  Future<void> showGameAchievements(MediaEntry item) async {
    Future<List<({String name, bool unlocked, String description})>?>
    load() async {
      final client = http.Client();
      try {
        final key = await storage.read(key: 'steam_api_key') ?? '';
        final id = await storage.read(key: 'steam_id') ?? '';
        if (key.isEmpty || id.isEmpty || item.steamAppId == null) return null;
        return await SteamApi(
          client,
          key,
          id,
          cache: GameDetailsCache(widget.prefs),
        ).achievementDetails(item.steamAppId!);
      } finally {
        client.close();
      }
    }

    Future<
      List<({String name, String type, bool unlocked, String description})>
    >
    loadTrophies(PlayStationGame game) async {
      final client = http.Client();
      try {
        final token = await PsnSession.access(client);
        if (token == null) throw StateError('Conecte a conta PlayStation.');
        return await PlayStationApi(
          client,
          token,
          cache: GameDetailsCache(widget.prefs),
        ).trophyDetails(game);
      } finally {
        client.close();
      }
    }

    final trophies = {
      for (final game in item.playStation.values)
        if (game.id.startsWith('trophy:')) game.id: loadTrophies(game),
    };
    final pending = item.steamAppId == null ? null : load();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Conquistas · ${item.title}'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final game in item.playStation.values) ...[
                  Text(
                    game.platform,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (game.progress != null)
                    Text('Progresso: ${game.progress}%'),
                  if (game.bronze != null) Text('Bronze: ${game.bronze}'),
                  if (game.silver != null) Text('Prata: ${game.silver}'),
                  if (game.gold != null) Text('Ouro: ${game.gold}'),
                  if (game.platinum != null) Text('Platina: ${game.platinum}'),
                  if (trophies.containsKey(game.id))
                    FutureBuilder<
                      List<
                        ({
                          String name,
                          String type,
                          bool unlocked,
                          String description,
                        })
                      >
                    >(
                      future: trophies[game.id],
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        final rows = snapshot.data;
                        if (rows == null) {
                          return const Text(
                            'Detalhes dos troféus indisponíveis.',
                          );
                        }
                        return AchievementRows(
                          rows: [
                            for (final row in rows)
                              (
                                name: row.name,
                                unlocked: row.unlocked,
                                detail:
                                    [
                                          switch (row.type) {
                                            'bronze' => 'Bronze',
                                            'silver' => 'Prata',
                                            'gold' => 'Ouro',
                                            'platinum' => 'Platina',
                                            _ => '',
                                          },
                                          row.description,
                                        ]
                                        .where((value) => value.isNotEmpty)
                                        .join(' · '),
                              ),
                          ],
                        );
                      },
                    ),
                ],
                if (pending != null)
                  FutureBuilder<
                    List<({String name, bool unlocked, String description})>?
                  >(
                    future: pending,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      final rows = snapshot.data;
                      if (rows == null) {
                        return Text(
                          'Steam: ${item.steamUnlocked ?? 0}/${item.steamAchievements ?? 0} · detalhes indisponíveis.',
                        );
                      }
                      return AchievementRows(
                        rows: [
                          for (final row in rows)
                            (
                              name: row.name,
                              unlocked: row.unlocked,
                              detail: row.description,
                            ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> openGameTime(String id) async {
    while (mounted) {
      final index = items.indexWhere((item) => item.id == id);
      if (index < 0) return;
      final item = items[index];
      if (!mounted) return;
      final action = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(item.title),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Tempo sincronizado (total da plataforma)'),
                  if (item.steamMinutes != null)
                    ListTile(
                      title: const Text('Steam · API'),
                      trailing: Text(durationLabel(item.steamMinutes!)),
                    ),
                  for (final game in item.playStation.values)
                    if (game.minutes != null)
                      ListTile(
                        title: Text('${game.platform} · API'),
                        trailing: Text(durationLabel(game.minutes!)),
                      ),
                  if (item.steamMinutes == null &&
                      !item.playStation.values.any(
                        (game) => game.minutes != null,
                      ))
                    const Text('Nenhum tempo sincronizado.'),
                  const Divider(),
                  Text(
                    'Registrado manualmente: ${durationLabel(item.manualGameMinutes)}',
                  ),
                  for (final (position, record) in item.history.indexed)
                    ListTile(
                      title: Text(record.label),
                      subtitle: Text(
                        '${MaterialLocalizations.of(context).formatCompactDate(record.at.toLocal())} · ${record.minutes == null ? 'Sem duração' : durationLabel(record.minutes!)}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Excluir registro manual',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () => Navigator.pop(context, position),
                      ),
                    ),
                  const Text(
                    'Os tempos podem se sobrepor. As horas da API e as manuais são mantidas separadas.',
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, -1),
                    icon: const Icon(Icons.add),
                    label: const Text('Registrar sessão manual'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, -2),
                    child: const Text('Editar obra'),
                  ),
                  if (hasGameAchievements(item))
                    TextButton(
                      onPressed: () => Navigator.pop(context, -3),
                      child: const Text('Conquistas e troféus'),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fechar'),
            ),
          ],
        ),
      );
      if (!mounted || action == null) return;
      if (action == -2) {
        await edit(item);
        return;
      }
      if (action == -3) {
        await showGameAchievements(item);
        continue;
      }
      if (action == -1) {
        final minutes = await showDurationDialog(context, null);
        if (!mounted || minutes == null) continue;
        final currentIndex = items.indexWhere((entry) => entry.id == id);
        if (currentIndex < 0) return;
        final next = MediaEntry.fromJson(items[currentIndex].toJson());
        next.history.add(
          ActivityRecord(
            DateTime.now(),
            null,
            'Jogou',
            minutes: minutes > 0 ? minutes : null,
          ),
        );
        if (next.status == MediaStatus.planned) {
          next.status = MediaStatus.active;
        }
        await persistOpenedEntry(currentIndex, next);
        continue;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Excluir registro manual?'),
          content: const Text(
            'As horas sincronizadas e o progresso da obra serão mantidos.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) continue;
      final currentIndex = items.indexWhere((entry) => entry.id == id);
      if (currentIndex < 0 || action >= item.history.length) return;
      final target = item.history[action];
      final next = MediaEntry.fromJson(items[currentIndex].toJson());
      final position = next.history.indexWhere(
        (record) =>
            record.at == target.at &&
            record.label == target.label &&
            record.minutes == target.minutes,
      );
      if (position >= 0) {
        next.history.removeAt(position);
        await persistOpenedEntry(currentIndex, next);
      }
    }
  }

  Future<void> showWorkActions(MediaEntry item) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 230),
              reverseDuration: Duration(milliseconds: 180),
            ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ListTile(
                leading: Icon(
                  item.favorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                ),
                title: Text(
                  item.favorite
                      ? 'Remover dos favoritos'
                      : 'Adicionar aos favoritos',
                ),
                onTap: () => Navigator.pop(context, 'favorite'),
              ),
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Editar obra'),
                onTap: () => Navigator.pop(context, 'edit'),
              ),
              if (hasGameAchievements(item))
                ListTile(
                  leading: const Icon(Icons.emoji_events_outlined),
                  title: const Text('Conquistas e troféus'),
                  onTap: () => Navigator.pop(context, 'achievements'),
                ),
              if (item.source.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('Atualizar metadados'),
                  onTap: () => Navigator.pop(context, 'metadata'),
                ),
              ListTile(
                leading: const Icon(Icons.share_rounded),
                title: const Text('Compartilhar card'),
                onTap: () => Navigator.pop(context, 'share'),
              ),
              ListTile(
                leading: Icon(
                  const UIconsRR().trash,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  'Excluir obra',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'favorite':
        await toggleFavorite(item);
      case 'edit':
        await edit(item);
      case 'achievements':
        await showGameAchievements(item);
      case 'metadata':
        await refreshMetadata(item);
      case 'share':
        await openShareCard(context, item);
      case 'delete':
        await remove(item);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: widget.palette == MiauPalette.neutral
            ? const Color(0xFF405E60)
            : const Color(0xFFC0447B),
        centerTitle: true,
        toolbarHeight: 76,
        title: Image.asset(
          'assets/logo.png',
          width: 216,
          semanticLabel: 'Miauboxd',
        ),
      ),
      body: Stack(
        children: [
          PageView.builder(
            controller: pages,
            onPageChanged: (value) => setState(() {
              tab = value;
              revealedId = null;
            }),
            itemCount: 5,
            itemBuilder: (context, index) => buildPage(context, index),
          ),
          Offstage(
            child: AndroidServicesPanel(prefs: widget.prefs, active: true),
          ),
        ],
      ),
      floatingActionButton: tab != 1
          ? null
          : FloatingActionButton(
              onPressed: addOnline,
              tooltip: 'Nova obra',
              child: Icon(const UIconsRR().plus),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: selectTab,
        destinations: [
          NavigationDestination(
            icon: Icon(const UIconsRR().home),
            label: 'Início',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().search),
            label: 'Descobrir',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().heart),
            label: 'Lista',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().book_open_reader),
            label: 'Diário',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().settings),
            label: 'Ajustes',
          ),
        ],
      ),
    );
  }
}

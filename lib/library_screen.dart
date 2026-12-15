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
      unawaited(publishHomeWidgets(items, calendar.releases, widget.prefs));
      refreshCalendar();
      scheduleCloudBackup();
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
  LibraryIndex? _libraryIndex;
  LibraryIndex get libraryIndex {
    final current = _libraryIndex;
    if (current != null && current.matches(items)) return current;
    return _libraryIndex = LibraryIndex(items);
  }

  Set<String> get pinnedIds =>
      (widget.prefs.getStringList('library_pinned_ids') ?? []).toSet();

  int tab = 0;
  final pages = PageController();
  final searchController = TextEditingController();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isAndroid) androidServices.setMethodCallHandler(null);
    cloudTimer?.cancel();
    calendar.dispose();
    revealedCard.dispose();
    pages.dispose();
    searchController.dispose();
    super.dispose();
  }

  Stopwatch? _tabTimer;
  int? _tabTarget;

  void selectTab(int value) {
    if (value != tab) {
      _tabTarget = value;
      _tabTimer = Stopwatch()..start();
    }
    if (revealedId != null) revealedId = null;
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
  final categoryPreviewLimits = <String, int>{};

  int categoryPreviewLimit(String key, int total, bool preview) =>
      preview ? (categoryPreviewLimits[key] ?? 5) : total;

  Widget categoryPreviewButton(String key, int total) {
    final limit = categoryPreviewLimits[key] ?? 5;
    return TextButton(
      key: ValueKey('preview-$key'),
      onPressed: () => rebuild(() {
        categoryPreviewLimits[key] = limit >= total ? 5 : limit + 5;
      }),
      child: Text(limit >= total ? 'Ver menos' : 'Ver mais'),
    );
  }

  void resetCategoryPreviews(int page) {
    categoryPreviewLimits.removeWhere((key, _) => key.startsWith('$page:'));
  }

  final episodeRuntimes = <String, int>{};
  final revealedCard = ValueNotifier<String?>(null);
  String? get revealedId => revealedCard.value;
  set revealedId(String? value) => revealedCard.value = value;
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

  bool syncingPlayStation = false;
  DateTime? psnAttempt;

  Timer? cloudTimer;
  void scheduleCloudBackup() {
    if (!(widget.prefs.getBool(cloudAutoKey) ?? false)) return;
    cloudTimer?.cancel();
    cloudTimer = Timer(const Duration(seconds: 12), () {
      if (mounted) {
        unawaited(
          automaticCloudBackup(
            List.of(items),
            widget.prefs,
            applyRemote: applyAutomaticCloud,
          ),
        );
      }
    });
  }

  Future<bool> applyAutomaticCloud(
    Map<String, dynamic> payload,
    String expectedDigest,
  ) async {
    if (!mounted ||
        savingProgress ||
        rewardsBusy ||
        syncingSteam ||
        syncingPlayStation ||
        ModalRoute.of(context)?.isCurrent != true ||
        cloudDigest(cloudPayload(items, widget.prefs)) != expectedDigest) {
      return false;
    }
    final next = validateCloudPayload(payload);
    setState(() => savingProgress = true);
    try {
      if (!await writeLibrary(next)) return false;
      await restoreCloudExtras(payload, widget.prefs);
      if (!mounted) return false;
      setState(() {
        items.clear();
        items.addAll(next);
      });
      await calendar.schedule(items);
      return true;
    } finally {
      if (mounted) setState(() => savingProgress = false);
    }
  }

  bool rewardsBusy = false;
  Future<void> checkMiauRewards(List<MediaEntry> entries) async {
    if (rewardsBusy || !mounted) return;
    rewardsBusy = true;
    try {
      final unlocked = await MiauRewardStore(widget.prefs).unlock(entries);
      final completedGoals = await unlockMiauGoals(widget.prefs, entries);
      if (!mounted || (unlocked.isEmpty && completedGoals.isEmpty)) return;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        if (unlocked.isNotEmpty) await showMiauRewardPopup(context, unlocked);
        if (mounted && completedGoals.isNotEmpty) {
          await showMiauGoalPopup(context, completedGoals);
        }
      });
    } catch (_) {
      // Rewards must not interfere with library persistence.
    } finally {
      rewardsBusy = false;
    }
  }

  Future<bool> writeLibrary(List<MediaEntry> next) async {
    final store = widget.store;
    // Existing widget tests can inject SharedPreferences without a platform DB.
    final ok = store == null
        ? await widget.prefs.setString(
            LibraryStore.legacyKey,
            encodeLibrary(next),
          )
        : await store.save(next);
    if (ok) {
      await publishHomeWidgets(next, calendar.releases, widget.prefs);
      if (mounted) {
        unawaited(checkMiauRewards(next));
        scheduleCloudBackup();
      }
    }
    return ok;
  }

  Future<bool> writeEntry(int index, MediaEntry next) async {
    if (index < 0 || index >= items.length || items[index].id != next.id) {
      return false;
    }
    final store = widget.store;
    final updated = [...items]..[index] = next;
    if (store == null) return writeLibrary(updated);
    final ok = await store.saveEntry(next);
    if (ok) {
      await publishHomeWidgets(updated, calendar.releases, widget.prefs);
      if (mounted) {
        unawaited(checkMiauRewards(updated));
        scheduleCloudBackup();
      }
    }
    return ok;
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
        prefs: widget.prefs,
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
              if (item.kind == MediaKind.film &&
                  item.status == MediaStatus.completed)
                ListTile(
                  leading: const Icon(Icons.replay_rounded),
                  title: const Text('Registrar nova sessão de filme'),
                  onTap: () => Navigator.pop(context, 'rewatch'),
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
      case 'rewatch':
        await advanceEntry(item);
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
    PerformanceDiagnostics.refreshRate = View.of(context).display.refreshRate;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: widget.palette == MiauPalette.neutral
            ? const Color(0xFF405E60)
            : const Color(0xFFC0447B),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Buscar na biblioteca',
            color: Colors.white,
            onPressed: openLibraryBrowser,
            icon: const Icon(Icons.search_rounded),
          ),
        ],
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
            onPageChanged: (value) {
              setState(() {
                tab = value;
                revealedId = null;
              });
              final timer = _tabTimer;
              if (_tabTarget == value && timer != null) {
                _tabTimer = null;
                _tabTarget = null;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  PerformanceDiagnostics.navigationMs[[
                        'Início',
                        'Descobrir',
                        'Lista',
                        'Diário',
                        'Ajustes',
                      ][value]] =
                      timer.elapsedMilliseconds;
                });
              }
            },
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

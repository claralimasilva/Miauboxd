part of 'main.dart';

/// One bounded, account-scoped mailbox for incoming work links. New valid
/// requests supersede pending work, but repeated active/pending keys do not.
class WorkHandoffRequest {
  const WorkHandoffRequest(this.work, this.owner, this.key, this.revision);
  final MediaEntry work;
  final int owner;
  final String key;
  final int revision;
}

class WorkHandoffMailbox {
  WorkHandoffRequest? pending;
  WorkHandoffRequest? _active;
  WorkHandoffRequest? _closingActive;
  int _revision = 0;
  bool _consuming = false;
  bool _consumeAgain = false;

  bool get consuming => _consuming;

  /// Drain the one-slot native mailbox even while a route is open. A second
  /// notification received during the async read schedules exactly one more
  /// read; Android itself already retains only its newest pending value.
  Future<void> drain(
    Future<String?> Function() read, {
    required int Function() owner,
    required bool Function() current,
  }) async {
    if (_consuming) {
      _consumeAgain = true;
      return;
    }
    _consuming = true;
    try {
      do {
        _consumeAgain = false;
        final capturedOwner = owner();
        final incoming = await read();
        if (!current()) return;
        if (incoming != null && capturedOwner == owner()) {
          final work =
              parseMiauyomiDraftLink(incoming) ?? parseSharedWorkLink(incoming);
          if (work != null) offer(work, capturedOwner);
        }
      } while (_consumeAgain && current());
    } finally {
      _consuming = false;
    }
  }

  bool offer(MediaEntry work, int owner) {
    final key = jsonEncode([
      work.kind.name,
      work.id,
      work.title,
      if (work.id == miauyomiDraftId) ...[
        work.bookAuthor,
        work.synopsis,
        work.genres,
        work.bookImportDetails,
      ],
    ]);
    bool same(WorkHandoffRequest? request) =>
        request?.owner == owner && request?.key == key;
    if (same(pending)) return false;
    if (same(_active) && !identical(_active, _closingActive)) {
      // A new deliberate A while A is active cancels the queued B. A repeat
      // with no different pending request remains a no-op.
      if (pending == null) return false;
      pending = null;
      return true;
    }
    pending = WorkHandoffRequest(work, owner, key, ++_revision);
    return true;
  }

  WorkHandoffRequest? take(int owner) {
    final request = pending;
    pending = null;
    if (request == null || request.owner != owner) return null;
    _active = request;
    _closingActive = null;
    return request;
  }

  bool current(WorkHandoffRequest request, int owner) =>
      identical(_active, request) && request.owner == owner && pending == null;

  void requeueIfCurrent(WorkHandoffRequest request, int owner) {
    if (!current(request, owner)) return;
    pending = WorkHandoffRequest(request.work, owner, request.key, ++_revision);
  }

  void markActiveClosing() {
    _closingActive = _active;
  }

  void finish(WorkHandoffRequest request) {
    if (identical(_active, request)) {
      _active = null;
      _closingActive = null;
    }
  }

  void rejectPending() {
    pending = null;
  }
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.prefs,
    this.store,
    this.initialEntries,
    this.bookCoverCatalog,
    this.themeMode = ThemeMode.system,
    this.onThemeChanged,
    this.palette = MiauPalette.original,
    this.onPaletteChanged,
    this.onAccountReset,
    this.reconnectNoticeSession,
    this.initialTab = 0,
    this.sharedDestination,
    this.onSharedDestinationConsumed,
  });

  final SharedPreferences prefs;
  final LibraryStore? store;
  final List<MediaEntry>? initialEntries;
  final BookCatalog? bookCoverCatalog;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeChanged;
  final MiauPalette palette;
  final ValueChanged<MiauPalette>? onPaletteChanged;
  final VoidCallback? onAccountReset;
  final MiauReconnectNoticeSession? reconnectNoticeSession;
  final int initialTab;
  final Uri? sharedDestination;
  final VoidCallback? onSharedDestinationConsumed;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver {
  late final _reconnectNoticeSession =
      widget.reconnectNoticeSession ?? MiauReconnectNoticeSession();
  late final _friendsWorkAuto = FriendsWorkAutoSync(
    widget.prefs,
    canRetryNow: () =>
        !savingProgress &&
        !cloudOperationBusy &&
        !syncingSteam &&
        !syncingPlayStation,
    retryStillCurrent: (workKey, progress) {
      if (!mounted || savingProgress) return false;
      final exact = items
          .where(
            (entry) => FriendsWorkReference.fromEntry(entry)?.key == workKey,
          )
          .take(2)
          .toList();
      if (exact.length != 1) return false;
      final entry = exact.single;
      if (items
              .where(
                (candidate) =>
                    FriendsWorkReference.fromEntry(candidate)?.key == workKey ||
                    sameCatalogWork(candidate, entry),
              )
              .take(2)
              .length !=
          1) {
        return false;
      }
      final actual = FriendsWorkProgress.forAutoSync(entry);
      return actual != null &&
          jsonEncode(actual.toJson()) == jsonEncode(progress.toJson());
    },
  );
  bool repairingBookCovers = false;
  bool _coverRepairRetryingOnly = false;
  bool cancelCoverRepair = false;
  bool _coverForeground = true, _coverResumeRequested = false;
  Timer? _coverRetryTimer;
  int _coverRetryAttempts = 0;
  int coverRepairDone = 0, coverRepairTotal = 0;
  final _coverFailureReasons = <String, Set<BookCoverProviderFailure>>{};
  final coverReviewQueue = BookCoverReviewQueue();
  final coverRecoveryCheckpoint = BookCoverRecoveryCheckpoint();
  final _coverProgressNotification = CoverRepairNotification();
  bool _openingCoverResults = false;
  void _persistCoverReviews() {
    if (!mounted) return;
    final prefs = view.prefs;
    if (coverReviewQueue.hasNotices) {
      unawaited(
        prefs.setString(
          BookCoverReviewQueue.prefsKey,
          coverReviewQueue.serialize(prefs.getString(cloudLocalOwnerKey)),
        ),
      );
    } else {
      unawaited(prefs.remove(BookCoverReviewQueue.prefsKey));
    }
    if (!repairingBookCovers &&
        coverReviewQueue.updated.isEmpty &&
        coverRecoveryCheckpoint.hasState &&
        !items.any(_missingBookCover)) {
      coverRecoveryCheckpoint.clearCompleted();
    }
  }

  void _persistCoverRecoveryCheckpoint() {
    if (!mounted) return;
    final prefs = view.prefs;
    if (coverRecoveryCheckpoint.hasState) {
      unawaited(
        prefs.setString(
          BookCoverRecoveryCheckpoint.prefsKey,
          coverRecoveryCheckpoint.serialize(
            prefs.getString(cloudLocalOwnerKey),
          ),
        ),
      );
    } else {
      unawaited(prefs.remove(BookCoverRecoveryCheckpoint.prefsKey));
    }
  }

  void _coverAccountChanged() {
    _coverResumeRequested = false;
    _coverRetryTimer?.cancel();
    cancelCoverRepair = true;
    unawaited(_coverProgressNotification.cancel());
    _coverFailureReasons.clear();
    coverRecoveryCheckpoint.clear();
    coverReviewQueue.clear();
    unawaited(view.prefs.remove(BookCoverReviewQueue.prefsKey));
    unawaited(view.prefs.remove(BookCoverRecoveryCheckpoint.prefsKey));
    unawaited(_refreshGalleryCoverPresence());
  }

  void _galleryCoverChanged() => unawaited(_refreshGalleryCoverPresence());

  LibraryScreen get view => widget;
  BuildContext get viewContext => context;

  void rebuild(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    if (_settingsRouteOpen) _settingsRevision.value++;
  }

  final _settingsRevision = ValueNotifier<int>(0);
  final _settingsBuckets = <int, PageStorageBucket>{};
  bool _settingsRouteOpen = false;
  BuildContext? _settingsRouteContext;
  int _discoverSettingsRevision = 0;

  Future<void> openTabSettings({int? page}) async {
    if (!mounted || _settingsRouteOpen || settingsOpen) return;
    final target = page ?? tab;
    _settingsRouteOpen = true;
    DevEvents.setTab(5);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (routeContext) {
            _settingsRouteContext = routeContext;
            return Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  tooltip: 'Voltar',
                  onPressed: () => Navigator.of(routeContext).pop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                title: Text(
                  const [
                    'Ajustes do Início',
                    'Ajustes do Descobrir',
                    'Ajustes da Lista',
                    'Ajustes do Diário',
                    'Ajustes',
                  ][target],
                ),
                backgroundColor: Color(view.palette.header),
                foregroundColor: Colors.white,
                centerTitle: true,
              ),
              body: ValueListenableBuilder<int>(
                valueListenable: _settingsRevision,
                builder: (context, _, child) => _SettingsTab(
                  storageBucket: _settingsBuckets.putIfAbsent(
                    target,
                    PageStorageBucket.new,
                  ),
                  sections: (context) => target == 4
                      ? settingsSections(context)
                      : contextualSettings(context, target),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      _settingsRouteOpen = false;
      _settingsRouteContext = null;
      if (mounted) {
        if (cloudTimer?.isActive == true) {
          scheduleCloudBackup(delay: Duration.zero);
        }
        DevEvents.setTab(tab);
        rebuild(() {
          if (target == 1 || target == 2 || target == 4) {
            _discoverSettingsRevision++;
          }
        });
        _scheduleWishlistStreamingRefresh();
        if (_pendingWorkLink != null) unawaited(openSharedWorkLink());
        if (_pendingProfileHandle != null) unawaited(openSharedProfile());
      }
    }
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_settingsRouteOpen &&
        (oldWidget.palette != widget.palette ||
            oldWidget.themeMode != widget.themeMode)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _settingsRouteOpen) _settingsRevision.value++;
      });
    }
  }

  late final ReleaseCalendarController calendar;
  int? _patinhasYear = patinhasCampaignYear(DateTime.now());
  bool _patinhasPopupBusy = false;
  AwardEdition? _awardEdition;
  bool _awardLoading = false;
  DateTime? _awardCheckedAt;
  bool _awardLastSucceeded = false;
  bool _nominating = false;

  Future<void> _refreshAwardEdition({bool force = false}) async {
    if (!mounted ||
        _awardLoading ||
        !const bool.fromEnvironment('MIAU_AWARDS_ENABLED')) {
      return;
    }
    final year = patinhasCampaignYear(DateTime.now());
    if (year == null) return;
    final checkedAt = _awardCheckedAt;
    if (!force &&
        checkedAt != null &&
        (_awardEdition == null || _awardEdition!.year == year)) {
      final cooldown = _awardLastSucceeded
          ? const Duration(minutes: 15)
          : const Duration(minutes: 1);
      if (DateTime.now().difference(checkedAt) < cooldown) return;
    }
    _awardLoading = true;
    final client = http.Client();
    try {
      final result = await MiauAwardService(MiauCloud(client)).current();
      _awardCheckedAt = DateTime.now();
      _awardLastSucceeded = true;
      if (mounted) {
        setState(() => _awardEdition = result?.year == year ? result : null);
      }
    } catch (_) {
      _awardCheckedAt = DateTime.now();
      _awardLastSucceeded = false;
      if (mounted && _awardEdition == null) {
        setState(() => _awardEdition = null);
      }
    } finally {
      client.close();
      _awardLoading = false;
    }
  }

  Future<void> _nominateWork(
    BuildContext detailsContext,
    MediaEntry work,
  ) async {
    final edition = _awardEdition;
    final id = awardCatalogId(work);
    if (_nominating ||
        edition == null ||
        id == null ||
        (work.kind == MediaKind.book && !edition.booksEnabled) ||
        !edition.acceptsSuggestions(DateTime.now())) {
      return;
    }
    _nominating = true;
    final client = http.Client();
    try {
      final service = MiauAwardService(MiauCloud(client));
      final user = await service.account();
      if (!detailsContext.mounted) return;
      if (user == null) {
        await showAwardNominationNotice(
          detailsContext,
          'Entre na Conta Miau pelo Perfil para indicar obras.',
        );
        return;
      }
      final prize = await showDialog<AwardPrize>(
        context: detailsContext,
        builder: (context) => SimpleDialog(
          title: Text('Indicar ${work.title}'),
          children: [
            for (final prize in AwardPrize.values)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, prize),
                child: Text(
                  '${prize.label} · ${awardCategoryFor(prize, work.kind).label}',
                ),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      );
      if (!detailsContext.mounted ||
          prize == null ||
          !edition.acceptsSuggestions(DateTime.now())) {
        return;
      }
      final added = await service.suggest(
        edition.year,
        awardCategoryFor(prize, work.kind),
        id,
        work.title,
        user,
      );
      if (detailsContext.mounted) {
        await showAwardNominationNotice(
          detailsContext,
          added
              ? 'Indicação enviada para avaliação. Você pode acompanhar em Minhas indicações, nas Premiações.'
              : 'Obra já indicada ou já presente na cédula.',
        );
      }
    } catch (_) {
      if (detailsContext.mounted) {
        await showAwardNominationNotice(
          detailsContext,
          'Não foi possível indicar. Confira o período de indicações e seu limite.',
        );
      }
    } finally {
      client.close();
      _nominating = false;
    }
  }

  final _patinhasShown = <int>{};

  void _updatePatinhasSeason() {
    if (!mounted) return;
    final year = patinhasCampaignYear(DateTime.now());
    if (_patinhasYear != year) {
      setState(() {
        _patinhasYear = year;
        _awardEdition = null;
      });
    }
  }

  Future<void> openPatinhasCampaign() async {
    final year = patinhasCampaignYear(DateTime.now());
    if (!mounted || year == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PatinhasCampaignPage(
          year: year,
          entries: List.of(items),
          prefs: widget.prefs,
          onOpenWork: openArtistWork,
        ),
      ),
    );
    if (mounted) unawaited(_refreshAwardEdition(force: true));
  }

  Future<void> _showPatinhasCampaignOnce() async {
    if (!mounted ||
        _patinhasPopupBusy ||
        (settingsOpen || _settingsRouteOpen) ||
        tab != 0 ||
        ModalRoute.of(context)?.isCurrent != true ||
        widget.sharedDestination != null ||
        _pendingProfileHandle != null ||
        _pendingWorkLink != null ||
        _openingEntry ||
        _openingProfileLink ||
        _readingWorkLink) {
      return;
    }
    final year = patinhasCampaignYear(DateTime.now());
    if (year == null ||
        _patinhasShown.contains(year) ||
        widget.prefs.getBool(patinhasSeenKey(year)) == true) {
      return;
    }
    _patinhasPopupBusy = true;
    _patinhasShown.add(year);
    try {
      final open = await showDialog<bool>(
        context: context,
        builder: (_) => PatinhasCampaignDialog(year: year),
      );
      try {
        await widget.prefs.setBool(patinhasSeenKey(year), true);
      } catch (_) {
        // The session guard still prevents another popup in this session.
      }
      if (mounted && open == true) await openPatinhasCampaign();
    } finally {
      _patinhasPopupBusy = false;
    }
  }

  bool _sharedCsvBusy = false;
  bool _sharedCsvQueued = false;

  Future<bool> _openSharedCsv() async {
    if (!mounted || !isAndroidNative) return false;
    if (_sharedCsvBusy) {
      _sharedCsvQueued = true;
      return true;
    }
    _sharedCsvBusy = true;
    final owner = view.prefs.getString(cloudLocalOwnerKey);
    try {
      final bytes = await androidServices.invokeMethod<Uint8List>(
        'consumeSharedCsv',
      );
      if (!mounted || bytes == null) return false;
      await importSharedPapelAmassadoCsv(
        context,
        bytes: bytes,
        readEntries: () => items,
        restore: (entries) async {
          if (!mounted || owner != view.prefs.getString(cloudLocalOwnerKey)) {
            return false;
          }
          return restoreAccountLibrary(entries);
        },
      );
      return true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível importar. Compartilhe um CSV válido do Papel Amassado, de até 10 MB.',
            ),
          ),
        );
      }
      return true;
    } finally {
      _sharedCsvBusy = false;
      if (_sharedCsvQueued && mounted) {
        _sharedCsvQueued = false;
        unawaited(_openSharedCsv());
      }
    }
  }

  Future<void> openCoverResultsNotification() async {
    if (!isAndroidNative || !mounted || _openingCoverResults) return;
    _openingCoverResults = true;
    try {
      final shouldOpen = await CoverRepairNotification.consumeOpenResults();
      if (!mounted || !shouldOpen) return;
      if (coverReviewQueue.ambiguous.isNotEmpty) {
        await _openCoverReviewListFromSettings(context, updated: false);
      } else if (coverReviewQueue.unrecognized.isNotEmpty) {
        await _openCoverReviewListFromSettings(
          context,
          updated: false,
          unrecognized: true,
        );
      } else if (coverReviewQueue.updated.isNotEmpty) {
        await _openCoverReviewListFromSettings(context, updated: true);
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => SocialNotificationsPage(
              coverReviews: coverReviewQueue,
              onChooseCover: _chooseReviewedBookCover,
              onOpenCoverReview: _openReviewedBook,
              onSearchReviewedBook: _searchReviewedBookMetadata,
              onPickCoverGallery: _pickReviewedBookCover,
              onRetryUnrecognizedCovers: (ids) =>
                  _retryUnrecognizedCovers(context, ids),
              autoSync: _friendsWorkAuto,
              user: null,
              badgeCache: _socialBadgeCache,
              activitiesCache: _homeFeedCache,
              onOpen: (entry) => edit(entry),
              onOpenEpisode: openActivityEpisode,
              releaseInbox: calendar.inbox,
              library: items,
              refreshLocal: () => calendar.syncInbox(items),
            ),
          ),
        );
      }
    } finally {
      _openingCoverResults = false;
    }
  }

  // Wait for the existing startup/deep-link handlers, not a fixed delay.
  // A normal home entry shows the campaign; a pushed destination wins.
  Future<void> _openDestinationsAndCampaign() async {
    if (await _openSharedCsv()) return;
    await Future.wait<void>([
      openReleaseNotification(),
      openReadingWidget(),
      openCoverResultsNotification(),
      openSocialPushInbox(),
      openSharedProfile(),
      openSharedWorkLink(),
    ]);
    if (mounted) await _showPatinhasCampaignOnce();
  }

  DateTime? lastRefresh;

  void calendarChanged() {
    if (mounted) setState(() {});
  }

  void refreshCalendar({bool force = false}) {
    if (!mounted) return;
    if (calendar.busy && !force) return;
    final now = DateTime.now();
    if (force ||
        lastRefresh == null ||
        now.difference(lastRefresh!) > const Duration(hours: 2)) {
      lastRefresh = now;
      calendar.refresh(items);
    }
  }

  late String? _pendingProfileHandle = widget.sharedDestination == null
      ? null
      : parseWebProfileLink(widget.sharedDestination!);
  bool _openingProfileLink = false;

  Future<void> openSharedProfile() async {
    if ((!isAndroidNative && !isWebRuntime) ||
        !mounted ||
        _openingProfileLink) {
      return;
    }
    _openingProfileLink = true;
    final client = http.Client();
    try {
      if (isAndroidNative) {
        final incoming = await androidServices.invokeMethod<String>(
          'consumeProfileHandle',
        );
        if (incoming != null) {
          _pendingProfileHandle = normalizeProfileHandle(incoming);
        }
      }
      final handle = _pendingProfileHandle;
      if (!mounted || handle == null || settingsOpen || _settingsRouteOpen) {
        return;
      }
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      if (!mounted) return;
      if (user == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Entre na Conta Miau para abrir o perfil.'),
          ),
        );
        // OAuth callback already opens the profile tab. Do not open a
        // competing backup panel before it consumes the pending code.
        if (isWebRuntime) {
          selectTab(4);
        } else {
          toggleSettings(true);
        }
        return;
      }
      final own = await SocialProfiles(cloud).read(expectedUser: user);
      if (!mounted) return;
      if (own?.username == handle) {
        _pendingProfileHandle = null;
        widget.onSharedDestinationConsumed?.call();
        selectTab(4);
        return;
      }
      final person = await SocialConnections(cloud)
          .find(handle, expectedUser: user);
      if (!mounted) return;
      _pendingProfileHandle = null;
      widget.onSharedDestinationConsumed?.call();
      if (person == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Perfil não encontrado ou indisponível.'),
          ),
        );
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => VisitorSocialProfilePage(
            profileId: person.id,
            expectedUser: user,
            onOpen: (entry) => edit(entry),
          ),
        ),
      );
    } on MissingPluginException {
      // Native support is unavailable in this build.
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(AppFailure.describe(error))));
      }
    } finally {
      client.close();
      _openingProfileLink = false;
    }
  }

  late final WorkHandoffMailbox _workLinks = (() {
    final mailbox = WorkHandoffMailbox();
    final initial = widget.sharedDestination == null
        ? null
        : parseSharedWorkLink(widget.sharedDestination.toString());
    if (initial != null) {
      mailbox.offer(initial, MiauCloud.localAccountRevision.value);
    }
    return mailbox;
  })();
  MediaEntry? get _pendingWorkLink => _workLinks.pending?.work;
  bool _readingWorkLink = false;
  bool _closingEntryForLink = false;
  EntryHandoffCloseController? _entryHandoff;
  final _comicReaderHandoff = LocalComicReaderHandoff();
  bool get _workLinkForeground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool _workLinkWasForeground =
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  int _workLinkLifecycleEpoch = 0;

  Future<void> _consumeNativeWorkLinks() async {
    if (!isAndroidNative) return;
    await _workLinks.drain(
      () => androidServices.invokeMethod<String>('consumeWorkLink'),
      owner: () => MiauCloud.localAccountRevision.value,
      current: () => mounted,
    );
  }

  Future<void> _switchOpenEntry() async {
    final controller = _entryHandoff;
    if (controller == null || _closingEntryForLink) return;
    final owner = MiauCloud.localAccountRevision.value;
    final pending = _workLinks.pending;
    final lifecycleEpoch = _workLinkLifecycleEpoch;
    bool current() =>
        mounted &&
        _workLinkForeground &&
        lifecycleEpoch == _workLinkLifecycleEpoch &&
        identical(controller, _entryHandoff) &&
        _openingEntry &&
        !savingProgress &&
        owner == MiauCloud.localAccountRevision.value &&
        pending?.owner == owner &&
        identical(pending, _workLinks.pending);
    if (!current()) return;
    _closingEntryForLink = true;
    try {
      if (!await _comicReaderHandoff.closeIfCurrent(current) || !current()) {
        return;
      }
      final result = await controller.closeForHandoff(
        current,
        beforeClose: _workLinks.markActiveClosing,
      );
      if (result == EntryHandoffCloseResult.keepEditing && current()) {
        _workLinks.rejectPending();
      }
    } finally {
      _closingEntryForLink = false;
      // A different request or resumed lifecycle may have arrived while the
      // old discard prompt was awaiting a reply. Its reply cannot authorize
      // closing for the replacement request.
      if (mounted &&
          _workLinkForeground &&
          _workLinks.pending != null &&
          (!identical(pending, _workLinks.pending) ||
              lifecycleEpoch != _workLinkLifecycleEpoch)) {
        unawaited(openSharedWorkLink());
      }
    }
  }

  Future<void> openSharedWorkLink() async {
    if ((!isAndroidNative && !isWebRuntime) || !mounted) return;
    try {
      // Drain native events even while another work dialog is awaiting a result.
      // Only the actual navigation remains serialized.
      await _consumeNativeWorkLinks();
      if (!mounted || _workLinks.consuming) return;
      final owner = MiauCloud.localAccountRevision.value;
      if (_workLinks.pending != null && _workLinks.pending!.owner != owner) {
        _workLinks.rejectPending();
      }
      // Drain and retain a native target while hidden. Existing resumed
      // lifecycle handling is responsible for processing it.
      if (_pendingWorkLink == null || !_workLinkForeground) return;
      if (_openingEntry) {
        await _switchOpenEntry();
        return;
      }
      if (_readingWorkLink ||
          savingProgress ||
          settingsOpen ||
          _settingsRouteOpen) {
        return;
      }
      final request = _workLinks.take(owner);
      if (request == null) return;
      final work = request.work;
      final lifecycleEpoch = _workLinkLifecycleEpoch;
      var opened = false;
      void markOpened() => opened = true;
      bool current() =>
          mounted &&
          _workLinkForeground &&
          lifecycleEpoch == _workLinkLifecycleEpoch &&
          _workLinks.current(request, MiauCloud.localAccountRevision.value);
      _readingWorkLink = true;
      widget.onSharedDestinationConsumed?.call();
      try {
        // A foreground revision check may have been deferred while the old
        // ficha/reader was open. Reconcile before resolving the incoming work.
        if (foregroundCloudRefresh.isRunning) {
          await refreshCloudOnForeground();
        }
        if (!current()) return;
        if (cloudSchedulePriority.revisionFirst &&
            cloudTimer?.isActive == true &&
            cloudAutomaticEnabled(view.prefs) &&
            !cloudSyncBlocked &&
            !cloudOperationBusy &&
            ModalRoute.of(context)?.isCurrent == true) {
          final localOwner = view.prefs.getString(cloudLocalOwnerKey);
          if (localOwner == null ||
              (!cloudNeedsDecision(view.prefs, localOwner) &&
                  cloudRetryDue(view.prefs, localOwner))) {
            cloudTimer?.cancel();
            cloudSchedulePriority.clear();
            await runAutomaticCloudSync(
              revisionCheckFirst: true,
              stillCurrent: current,
            );
          }
        }
        if (!current()) return;
        if (work.id == miauyomiDraftId) {
          await _openMiauyomiDraft(work, owner, current, markOpened);
        } else if (work.kind == MediaKind.book &&
            (isMangaWorkLinkId(work.id) || work.id == 'miauyomi:lookup')) {
          await _openMangaWorkLink(work, current, markOpened);
        } else {
          final existing = items
              .where(
                (item) =>
                    item.kind == work.kind &&
                    catalogIdentifiers(item).contains(work.id),
              )
              .firstOrNull;
          if (current()) {
            markOpened();
            await edit(existing ?? work, null, null, existing == null);
          }
        }
      } finally {
        if (mounted &&
            !opened &&
            (lifecycleEpoch != _workLinkLifecycleEpoch ||
                !_workLinkForeground)) {
          _workLinks.requeueIfCurrent(
            request,
            MiauCloud.localAccountRevision.value,
          );
        }
        _workLinks.finish(request);
        _readingWorkLink = false;
        if (mounted && _workLinkForeground && _pendingWorkLink != null) {
          unawaited(openSharedWorkLink());
        }
      }
    } on MissingPluginException {
      // Native links are unavailable in this build.
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(AppFailure.describe(error))));
      }
    }
  }

  bool _sameDraftTitle(MediaEntry a, MediaEntry b) =>
      isDiscoverComic(a) &&
      isDiscoverComic(b) &&
      normalizeMangaTitleForMatch(a.title) ==
          normalizeMangaTitleForMatch(b.title);

  Future<void> _openMiauyomiDraft(
    MediaEntry draft,
    int owner,
    bool Function() requestCurrent,
    VoidCallback markOpened,
  ) async {
    bool active() =>
        mounted &&
        requestCurrent() &&
        owner == MiauCloud.localAccountRevision.value &&
        !_openingEntry &&
        !savingProgress &&
        !settingsOpen &&
        !_settingsRouteOpen;
    if (!active()) return;
    final reviewed = await showMiauyomiCustomDraft(
      context: context,
      revision: MiauCloud.localAccountRevision,
      owner: owner,
      active: active,
      draft: draft,
    );
    if (!active() || reviewed == null) return;
    final matches = items
        .where((item) => _sameDraftTitle(item, reviewed))
        .toList();
    if (matches.isNotEmpty) {
      if (!mounted) return;
      final selected = await showMiauyomiSameTitleChoice(
        context: context,
        revision: MiauCloud.localAccountRevision,
        owner: owner,
        active: active,
        matches: matches,
      );
      if (!active() || selected == null) return;
      if (!selected.createDistinct) {
        final existing = selected.existing;
        if (existing == null) return;
        final current = currentMangaHandoffLocal(items, existing);
        if (active() && current != null) {
          markOpened();
          await edit(current);
        }
        return;
      }
    }
    if (active()) {
      markOpened();
      await edit(reviewed);
    }
  }

  Future<void> _openMangaWorkLink(
    MediaEntry work,
    bool Function() requestCurrent,
    VoidCallback markOpened,
  ) async {
    final owner = MiauCloud.localAccountRevision.value;
    bool active() =>
        mounted &&
        requestCurrent() &&
        owner == MiauCloud.localAccountRevision.value &&
        !_openingEntry &&
        !savingProgress &&
        !settingsOpen &&
        !_settingsRouteOpen;
    final client = ApiCacheClient(
      http.Client(),
      widget.prefs,
      isCancelled: () => !active(),
    );
    Future<void> chooseLocal(List<MediaEntry> matches) async {
      if (!active()) return;
      final selected = await showMangaHandoffChoice(
        context: context,
        revision: MiauCloud.localAccountRevision,
        owner: owner,
        active: active,
        matches: matches,
      );
      if (!active() || selected == null) return;
      final current = currentMangaHandoffLocal(items, selected);
      if (active() && current != null) {
        markOpened();
        await edit(current);
      }
    }

    try {
      final catalog = Catalog(client);
      final resolved = await resolveMangaWorkLink(
        work,
        items,
        (entry) => catalog.details(entry),
      );
      if (!active()) return;
      // Re-read the current library after the public lookup.
      final identity = resolved.candidate ?? work;
      var matches = exactMangaHandoffTitleMatches(work, items);
      if (work.id != 'miauyomi:lookup') {
        matches = items
            .where(
              (entry) =>
                  sameCatalogWork(entry, identity) ||
                  resolved.existing.any(
                    (known) =>
                        entry.id == known.id && sameCatalogWork(entry, known),
                  ),
            )
            .toList();
      }
      if (matches.length == 1) {
        final current = currentMangaHandoffLocal(items, matches.single);
        if (active() && current != null) {
          markOpened();
          await edit(current);
        }
        return;
      }
      if (matches.length > 1) {
        await chooseLocal(matches);
        return;
      }
      if (!mounted || !active()) return;
      final selected = await showMangaHandoffLookup(
        context: context,
        revision: MiauCloud.localAccountRevision,
        owner: owner,
        active: active,
        title: work.title,
        suggestion: resolved.candidate,
        library: () => active() ? List.of(items) : const [],
        search: (term) => active()
            ? catalog.discoverComics(term)
            : Future.value(const <MediaEntry>[]),
      );
      if (!active() || selected == null) return;
      if (selected.fromLibrary) {
        // An explicit local row identifies one record, not a shared catalog
        // alias. Never silently select a different record or create a new one.
        final current = currentMangaHandoffLocal(items, selected.entry);
        if (active() && current != null) {
          markOpened();
          await edit(current);
        }
        return;
      }
      matches = items
          .where((entry) => sameCatalogWork(entry, selected.entry))
          .toList();
      if (matches.length > 1) {
        await chooseLocal(matches);
        return;
      }
      if (active()) {
        markOpened();
        await edit(matches.firstOrNull ?? selected.entry);
      }
    } finally {
      client.close();
    }
  }

  final _socialBadgeCache = SocialInboxBadgeCache();
  final _homeFeedCache = SocialFeedCache();
  bool _openingSocialInbox = false;
  bool _socialInboxQueued = false;

  Future<void> openSocialPushInbox() async {
    if (!isAndroidNative || !mounted) return;
    if (_openingSocialInbox) {
      _socialInboxQueued = true;
      return;
    }
    _openingSocialInbox = true;
    final client = http.Client();
    try {
      final destination = await androidServices
          .invokeMapMethod<String, dynamic>('consumeSocialDestination');
      if (!mounted || destination == null) return;
      final cloud = MiauCloud(client);
      await cloud.readSession();
      if (!mounted || cloud.userId == null) return;
      final notice = destination['notice'];
      if (notice is Map) {
        final event = notice['event'];
        if (notice['owner'] != cloud.userId ||
            event is! String ||
            !await SocialNotifications(cloud)
                .visiblePushEvent(cloud.userId!, event)) {
          return;
        }
        if (!mounted) return;
      }
      final friendsFeed = destination['friends'] == true;
      // A notification from a previously signed-in account must not open
      // another user's activity feed, even after a cold start.
      if (friendsFeed && destination['owner'] != cloud.userId) return;
      final juntos = destination['juntos'] is Map
          ? destination['juntos'] as Map
          : null;
      if (juntos != null && juntos['owner'] != cloud.userId) return;
      final action = destination['action'] is Map
          ? destination['action'] as Map
          : null;
      final choice = action?['action'];
      final request = action?['request'];
      if (action?['owner'] == cloud.userId &&
          request is String &&
          (choice == 'accept' || choice == 'decline')) {
        try {
          await SocialNotifications(cloud).resolvePushFriendRequest(
            cloud.userId!,
            request,
            accept: choice == 'accept',
          );
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Não foi possível responder. Confira o pedido na gaveta.',
                ),
              ),
            );
          }
        }
      }
      final feed = destination['weekly'] == true;
      final promotions = destination['promotions'] == true;
      if (!mounted) return;
      _socialBadgeCache.invalidateInbox();
      if (feed || friendsFeed) _homeFeedCache.invalidateFriends();
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SocialNotificationsPage(
            coverReviews: coverReviewQueue,
            onChooseCover: _chooseReviewedBookCover,
            onOpenCoverReview: _openReviewedBook,
            onSearchReviewedBook: _searchReviewedBookMetadata,
            onPickCoverGallery: _pickReviewedBookCover,
            onRetryUnrecognizedCovers: (ids) =>
                _retryUnrecognizedCovers(context, ids),
            autoSync: _friendsWorkAuto,
            user: cloud.userId,
            initialPromotions: priceAlertsEnabled && promotions,
            initialActivities: feed || friendsFeed,
            initialFriends: juntos != null,
            friendsGroup: juntos?['group'] as String?,
            badgeCache: _socialBadgeCache,
            activitiesCache: _homeFeedCache,
            onOpen: (entry) => edit(entry),
            onOpenEpisode: openActivityEpisode,
            releaseInbox: calendar.inbox,
            library: items,
            refreshLocal: () => calendar.syncInbox(items),
            onOpenRelease: (id) async {
              if (!mounted) return;
              for (final entry in items) {
                if (entry.id == id) {
                  await edit(entry);
                  break;
                }
              }
            },
          ),
        ),
      );
    } catch (_) {
      // Optional Android notification entry point.
    } finally {
      client.close();
      _openingSocialInbox = false;
      if (mounted && _socialInboxQueued) {
        _socialInboxQueued = false;
        unawaited(openSocialPushInbox());
      }
    }
  }

  Future<void> openReadingWidget() async {
    if (!isAndroidNative || !mounted) return;
    try {
      final id = await androidServices.invokeMethod<String>(
        'consumeReadingWidgetEntry',
      );
      if (!mounted || id == null) return;
      for (final item in items) {
        if (item.id == id && canShowBookInHomeWidget(item)) {
          await openHomeBook(item, null, true);
          break;
        }
      }
    } catch (_) {
      // A stale launcher shortcut is safe to ignore.
    }
  }

  Future<void> openReleaseNotification() async {
    if (!isAndroidNative || !mounted) return;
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
    final foreground = state == AppLifecycleState.resumed;
    if (_workLinkWasForeground != foreground) {
      _workLinkWasForeground = foreground;
      _workLinkLifecycleEpoch++;
    }
    final checkOpening = _notificationOpening.onLifecycle(state);
    if (state != AppLifecycleState.resumed) {
      socialTimer?.cancel();
      cloudTimer?.cancel();
      cloudSchedulePriority.clear();
      cloudPollTimer?.cancel();
      _coverForeground = false;
      _coverRetryTimer?.cancel();
      _wishlistRefreshTimer?.cancel();
      _friendsWorkAuto.pause();
    }
    if (state == AppLifecycleState.resumed) {
      _coverForeground = true;
      _scheduleCoverResume();
      _scheduleWishlistStreamingRefresh();
      _friendsWorkAuto.retryAfterResume();
      _updatePatinhasSeason();
      unawaited(_refreshAwardEdition());
      if (!savingProgress) {
        unawaited(syncWorkReminders(items, widget.prefs, force: true));
      }
      // Reconcile cached alarms before a network refresh can replace them.
      unawaited(
        calendar.schedule(items).then((_) {
          if (mounted) refreshCalendar();
        }),
      );
      unawaited(refreshCloudOnForeground());
      startCloudRevisionPolling();
      unawaited(initializeSocialSync());
      if (priceAlertsEnabled) {
        unawaited(PriceWatchCancellation.flush(widget.prefs));
      }
      unawaited(AndroidSocialPush.sync());
      unawaited(WebPushDevices.syncCurrent());
      unawaited(
        _openDestinationsAndCampaign().then((_) async {
          if (checkOpening) await _requestOpeningNotificationPermission();
        }),
      );
    }
  }

  final _notificationOpening = NotificationOpeningGate();
  void _onNotificationAccountChanged() {
    _homeFeedCache.clear();
    unawaited(AndroidSocialPush.syncDetailed(force: true));
    unawaited(WebPushDevices.syncCurrent());
  }

  Future<void> _requestOpeningNotificationPermission() async {
    if (!mounted ||
        !isAndroidNative ||
        widget.prefs.getBool(NotificationDefaults.masterKey) == false ||
        ModalRoute.of(context)?.isCurrent != true ||
        !_notificationOpening.beginPrompt()) {
      return;
    }
    try {
      final status = await androidServices.invokeMethod<String>(
        'notificationPermissionPromptState',
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (status == 'allowed') {
        await AndroidSocialPush.notePermissionGranted();
        unawaited(AndroidSocialPush.sync());
      } else if (status == 'request') {
        await AndroidSocialPush.requestPermissionAndReconcile();
      } else if (status == 'settings') {
        final open = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Notificações desativadas'),
            content: const Text(
              'Se quiser receber avisos do Miauboxd, você pode ativar as notificações nos Ajustes do Android.',
            ),
            actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Agora não'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Abrir ajustes'),
              ),
            ],
          ),
        );
        if (!mounted || open != true) return;
        _notificationOpening.openingSettings();
        try {
          await AndroidSocialPush.openSettings();
        } catch (_) {
          _notificationOpening.settingsFailed();
        }
      }
    } catch (_) {
      // An unavailable Android bridge must not interrupt opening the app.
    } finally {
      _notificationOpening.endPrompt();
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

  final _miauyomiDiary = <String, Map<String, MiauyomiDiaryReceipt>>{};
  Map<String, Object?>? _miauyomiDiaryCursor;
  int _miauyomiDiaryEpoch = 0;
  bool _miauyomiDiaryBusy = false;
  bool _miauyomiDiaryLoaded = false;
  bool _miauyomiDiaryFailed = false;

  void _clearMiauyomiDiary() {
    _miauyomiDiaryEpoch++;
    _miauyomiDiary.clear();
    _miauyomiDiaryCursor = null;
    _miauyomiDiaryBusy = false;
    _miauyomiDiaryLoaded = false;
    _miauyomiDiaryFailed = false;
    if (mounted) setState(() {});
  }

  Future<void> _loadMiauyomiDiary({required bool refresh}) async {
    if (!miauyomiHistoryEnabled || _miauyomiDiaryBusy) return;
    final owner = view.prefs.getString(cloudLocalOwnerKey);
    if (owner == null || (!refresh && _miauyomiDiaryCursor == null)) return;
    final revision = MiauCloud.localAccountRevision.value;
    final epoch = ++_miauyomiDiaryEpoch;
    final cursor = refresh ? null : _miauyomiDiaryCursor;
    bool current() =>
        mounted &&
        epoch == _miauyomiDiaryEpoch &&
        revision == MiauCloud.localAccountRevision.value &&
        owner == view.prefs.getString(cloudLocalOwnerKey);
    setState(() {
      _miauyomiDiaryBusy = true;
      _miauyomiDiaryFailed = false;
      if (refresh) {
        _miauyomiDiary.clear();
        _miauyomiDiaryCursor = null;
        _miauyomiDiaryLoaded = false;
      }
    });
    try {
      final page = await fetchMiauyomiDiary(
        ownerId: owner,
        current: current,
        cursor: cursor,
      );
      if (!current()) return;
      setState(() {
        for (final receipt in page.receipts) {
          _miauyomiDiary
              .putIfAbsent(receipt.recordId, () => {})
              .putIfAbsent(receipt.read.chapterKey, () => receipt);
        }
        _miauyomiDiaryCursor = page.cursor;
        _miauyomiDiaryLoaded = true;
      });
    } catch (_) {
      if (current()) setState(() => _miauyomiDiaryFailed = true);
    } finally {
      if (current()) setState(() => _miauyomiDiaryBusy = false);
    }
  }

  Iterable<MiauyomiChapterRead> _miauyomiDiaryReads(MediaEntry entry) {
    final owner = view.prefs.getString(cloudLocalOwnerKey);
    return (_miauyomiDiary[entry.id]?.values ?? const <MiauyomiDiaryReceipt>[])
        .where((receipt) => receipt.matches(entry, owner))
        .map((receipt) => receipt.read);
  }

  LocalReviewMediaScope? localReviewMediaScope({bool Function()? route}) {
    final store = widget.store;
    if (store == null || isWebRuntime) return null;
    final owner = view.prefs.getString(cloudLocalOwnerKey) ?? 'offline';
    final revision = MiauCloud.localAccountRevision.value;
    bool current() =>
        mounted &&
        revision == MiauCloud.localAccountRevision.value &&
        owner == (view.prefs.getString(cloudLocalOwnerKey) ?? 'offline') &&
        (route?.call() ?? true);
    return LocalReviewMediaScope(
      owner,
      current,
      (entry, episode) =>
          store.readLocalReviewMedia(entry, episode, owner, current),
      retired: () => store.retiredLocalMedia(owner, current),
      recover: (token) => store.recoverLocalMedia(owner, token, current),
    );
  }

  late final repository = LibraryRepository(widget.prefs, store: widget.store);
  late final List<MediaEntry> items;
  LibraryIndex? _libraryIndex;
  LibraryIndex get libraryIndex {
    final current = _libraryIndex;
    if (current != null && current.matches(items)) return current;
    return _libraryIndex = LibraryIndex(items);
  }

  Set<String> get pinnedIds =>
      (widget.prefs.getStringList('library_pinned_ids') ?? []).toSet();

  late int tab = widget.initialTab;
  bool settingsOpen = false;
  bool settingsVisited = false;
  int reloadGeneration = 0;
  bool _revalidateDiscover = false;

  bool consumeDiscoverReload() {
    final requested = _revalidateDiscover;
    _revalidateDiscover = false;
    return requested;
  }

  void reloadApp() {
    if (!mounted || savingProgress || syncingSteam || syncingPlayStation) {
      return;
    }
    final routeContext = _settingsRouteContext;
    if (routeContext != null &&
        routeContext.mounted &&
        ModalRoute.of(routeContext)?.isCurrent == true) {
      Navigator.of(routeContext).pop();
    }
    // Rebuild page-local state, not the repository or account. Keep pending
    // backup timers, successful offline cache, quotas and saved preferences.
    setState(() {
      reloadGeneration++;
      _revalidateDiscover = true;
      settingsOpen = false;
      revealedId = null;
    });
    DevEvents.setTab(1);
    if (pages.hasClients) pages.jumpToPage(1);
    scheduleCloudBackup(delay: Duration.zero);
  }

  void toggleSettings(bool open) {
    DevEvents.setTab(open ? 5 : tab);
    setState(() {
      settingsOpen = open;
      settingsVisited = settingsVisited || open;
      revealedId = null;
    });
    if (!open) _scheduleWishlistStreamingRefresh();
    if (!open && _pendingWorkLink != null) {
      unawaited(openSharedWorkLink());
    }
    if (!open && _pendingProfileHandle != null) {
      unawaited(openSharedProfile());
      unawaited(openSharedWorkLink());
    }
  }

  late final pages = PageController(initialPage: widget.initialTab);
  final searchController = TextEditingController();

  Future<bool> resetAccountLibrary() async {
    if (!mounted ||
        savingProgress ||
        socialSyncBusy ||
        syncingSteam ||
        syncingPlayStation ||
        rewardsBusy ||
        calendar.busy) {
      return false;
    }
    rebuild(() => savingProgress = true);
    cloudTimer?.cancel();
    cloudSchedulePriority.clear();
    cloudPollTimer?.cancel();
    socialTimer?.cancel();
    try {
      // Stop device-scoped synchronization before removing the library.
      if (!await widget.prefs.setBool(cloudAutoKey, false)) return false;
      await widget.prefs.remove(SocialLibrary.autoOwnerKey);
      await PsnSession.disconnect();
      await clearIntegrationCredentials(
        storage,
        widget.prefs.getString(cloudLocalOwnerKey),
      );
      if (!await repository.save([])) return false;
      if (mounted) {
        rebuild(() {
          items.clear();
          _libraryIndex = null;
          revealedId = null;
        });
      }
      _socialBadgeCache.clear();
      _homeFeedCache.clear();
      await calendar.inbox.clear();
      calendar.releases = [];
      await clearAccountPreferences(widget.prefs);
      await widget.prefs.remove(profileNameKey);
      await widget.prefs.remove(onboardingKey);
      await syncWorkReminders([], widget.prefs, force: true);
      await calendar.schedule([]);
      await publishHomeWidgets([], [], widget.prefs);
      return true;
    } finally {
      if (mounted) rebuild(() => savingProgress = false);
    }
  }

  StreamSubscription<void>? _guestQuotaSubscription;
  bool _guestQuotaShowing = false;

  Future<void> _showGuestQuota() async {
    if (!mounted ||
        _guestQuotaShowing ||
        (WidgetsBinding.instance.lifecycleState != null &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed)) {
      return;
    }
    _guestQuotaShowing = true;
    final client = http.Client();
    try {
      final day = DateTime.now().toUtc().toIso8601String().split('T').first;
      if (widget.prefs.getString('miau_guest_quota_notice_day') == day) return;
      final cloud = MiauCloud(client);
      await cloud.readSession();
      if (!mounted || cloud.userId != null) return;
      final create = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Limite de consultas atingido'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset('assets/icon.png', cacheWidth: 320, height: 72),
              const SizedBox(height: 12),
              const Text(
                'O Catálogo Miau atingiu o limite para visitantes. Crie sua Conta Miau gratuita para ter um limite maior de consultas. Sua biblioteca continua disponível, inclusive offline.',
              ),
            ],
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Agora não'),
            ),
            if (webAccountEnabled)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Criar Conta Miau'),
              ),
          ],
        ),
      );
      await widget.prefs.setString('miau_guest_quota_notice_day', day);
      if (!mounted || create != true) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('Conta Miau')),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                CloudBackupPanel(
                  entries: items,
                  restore: restoreAccountLibrary,
                  accountOnly: true,
                  onConnected: () => unawaited(initializeSocialSync()),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (_) {
      // An optional invitation must never break catalog or account access.
    } finally {
      client.close();
      _guestQuotaShowing = false;
    }
  }

  @override
  void dispose() {
    _comicDetailsAvailable = false;
    _comicDetailsRevision.value++;
    _comicDetailsRevision.dispose();
    MiauCloud.localAccountRevision.removeListener(_clearMiauyomiDiary);
    _miauyomiDiaryEpoch++;
    _miauyomiDiary.clear();
    unawaited(_guestQuotaSubscription?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    if (isAndroidNative) {
      androidServices.setMethodCallHandler(null);
    }
    MiauCloud.localAccountRevision.removeListener(
      _onNotificationAccountChanged,
    );
    cloudTimer?.cancel();
    cloudPollTimer?.cancel();
    socialTimer?.cancel();
    _coverRetryTimer?.cancel();
    _wishlistRefreshTimer?.cancel();
    MiauCloud.localAccountRevision.removeListener(_coverAccountChanged);
    EpubShelf.revision.removeListener(_galleryCoverChanged);
    coverReviewQueue.removeListener(_persistCoverReviews);
    coverReviewQueue.dispose();
    coverRecoveryCheckpoint.removeListener(_persistCoverRecoveryCheckpoint);
    coverRecoveryCheckpoint.dispose();
    _friendsWorkAuto.dispose();
    calendar.dispose();
    revealedCard.dispose();
    _settingsRevision.dispose();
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
  late String diaryMode =
      widget.prefs.getString('diary_default_mode_v1') ?? 'history';
  late String diaryPeriod =
      widget.prefs.getString('diary_default_period_v1') ?? 'all';
  String? diaryGenre;
  double diaryMinimumRating = 0;
  String? wishlistGenre;
  bool wishlistSalesOnly = false;
  bool wishlistStreamingOnly = false;
  bool homeComicsSelected = false;
  bool wishlistComicsSelected = false;
  DiscoverComicSubtype? wishlistComicSubtype;
  Map<String, DateTime> wishlistStreamingMatches = {};
  String? wishlistStreamingCountry;
  Set<String> wishlistStreamingSubscriptions = {};
  Timer? _wishlistRefreshTimer;
  int _wishlistRefreshGeneration = 0;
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
    MiauCloud.localAccountRevision.addListener(_clearMiauyomiDiary);
    MiauCloud.localAccountRevision.addListener(_coverAccountChanged);
    _guestQuotaSubscription = guestCatalogQuotaEvents.listen((_) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_showGuestQuota()),
      );
      WidgetsBinding.instance.ensureVisualUpdate();
    });
    final original = repository.initialEntries(widget.initialEntries);
    items = separateGameAccounts(original);
    coverReviewQueue.restore(
      widget.prefs.getString(BookCoverReviewQueue.prefsKey),
      widget.prefs.getString(cloudLocalOwnerKey),
      items,
    );
    coverRecoveryCheckpoint.restore(
      widget.prefs.getString(BookCoverRecoveryCheckpoint.prefsKey),
      widget.prefs.getString(cloudLocalOwnerKey),
      items,
      isMissingCover: _missingBookCover,
      queue: coverReviewQueue,
    );
    coverReviewQueue.addListener(_persistCoverReviews);
    coverRecoveryCheckpoint.addListener(_persistCoverRecoveryCheckpoint);
    EpubShelf.revision.addListener(_galleryCoverChanged);
    unawaited(_refreshGalleryCoverPresence());
    unawaited(
      SocialLocalVersion.initialize(
        widget.prefs,
        items,
      ).catchError((Object _) {}),
    );
    calendar = ReleaseCalendarController(widget.prefs)..restore();
    unawaited(_refreshAwardEdition());
    WidgetsBinding.instance.addObserver(this);
    MiauCloud.localAccountRevision.addListener(_onNotificationAccountChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (isAndroidNative) {
        androidServices.setMethodCallHandler((call) async {
          if (call.method == 'releaseOpened') await openReleaseNotification();
          if (call.method == 'readingWidgetOpened') await openReadingWidget();
          if (call.method == 'coverResultsOpened') {
            await openCoverResultsNotification();
          }
          if (call.method == 'socialInboxOpened') await openSocialPushInbox();
          if (call.method == 'profileOpened') await openSharedProfile();
          if (call.method == 'workOpened') await openSharedWorkLink();
          if (call.method == 'sharedCsvOpened') await _openSharedCsv();
        });
      }
      if (items.length != original.length) {
        // Finish the existing local initialization before a foreground read.
        // A subsequent normal save still uses the ordinary backup scheduler.
        unawaited(
          writeLibrary(items).then((_) async {
            if (mounted) await refreshCloudOnForeground();
          }),
        );
      } else {
        unawaited(refreshCloudOnForeground());
      }
      startCloudRevisionPolling();
      if (!savingProgress) {
        unawaited(syncWorkReminders(items, widget.prefs, force: true));
      }
      calendar.schedule(items);
      unawaited(initializeSocialSync());
      if (priceAlertsEnabled) {
        unawaited(PriceWatchCancellation.flush(widget.prefs));
      }
      refreshCalendar(force: true);
      unawaited(AndroidSocialPush.sync());
      unawaited(WebPushDevices.syncCurrent());
      unawaited(
        _openDestinationsAndCampaign().then(
          (_) => _requestOpeningNotificationPermission(),
        ),
      );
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
  Timer? cloudPollTimer;
  final cloudSchedulePriority = CloudBackupSchedulePriority();
  final foregroundCloudRefresh = ForegroundCloudRefresh();
  bool cloudConflictNotified = false;
  Timer? socialTimer;
  bool socialSyncBusy = false;
  bool socialConsentChecking = false;
  String? socialConsentCheckedUser;
  int socialFailures = 0;
  bool rewardsBusy = false;
  ({List<MediaEntry> entries, bool announce, int ownerRevision})?
  pendingRewardCheck;

  final _comicDetailsRevision = ValueNotifier<int>(0);
  bool _comicDetailsAvailable = true;

  Widget? _localComicActions(
    MediaEntry saved,
    int ownerRevision,
    bool Function() detailsOpen,
    VoidCallback onIdentityAssigned, {
    LocalComicReaderHandoff? readerHandoff,
  }) {
    final store = widget.store;
    if (store == null || saved.isFanfic || !isDiscoverComic(saved)) {
      return null;
    }
    final owner = widget.prefs.getString(cloudLocalOwnerKey);
    final ownerScope = owner == null ? 'offline' : 'account:$owner';
    final edition = localComicEdition(saved);
    var incarnation = saved.incarnationId;
    var claiming = false;
    int? checkedRevision;
    MediaEntry? stored;
    ComicAttachmentScope? storedScope;

    bool ownerCurrent() =>
        mounted &&
        _comicDetailsAvailable &&
        detailsOpen() &&
        MiauCloud.localAccountRevision.value == ownerRevision &&
        widget.prefs.getString(cloudLocalOwnerKey) == owner;

    MediaEntry? currentEntry() {
      if (!ownerCurrent()) return null;
      if (checkedRevision != store.revision) {
        checkedRevision = store.revision;
        final actual = store.storedEntry(saved.id);
        stored =
            actual != null &&
                !actual.isFanfic &&
                isDiscoverComic(actual) &&
                localComicEdition(actual) == edition
            ? actual
            : null;
        storedScope = stored == null
            ? null
            : localComicScope(stored!, ownerScope);
      }
      return stored;
    }

    bool current() {
      final actual = currentEntry();
      return actual != null &&
          (claiming || actual.incarnationId == incarnation);
    }

    ComicAttachmentScope? scope() {
      final actual = currentEntry();
      if (actual == null || actual.incarnationId != incarnation || claiming) {
        return null;
      }
      return storedScope;
    }

    Future<ComicAttachmentScope?> prepare() async {
      if (!current() || incarnation != null) return scope();
      claiming = true;
      try {
        final assigned = await store.claimIncarnation(
          saved.id,
          expectedRevision: store.revision,
          current: ownerCurrent,
        );
        if (assigned == null || !ownerCurrent()) return null;
        incarnation = assigned;
        for (final entry in items.where((entry) => entry.id == saved.id)) {
          if (localComicEdition(entry) == edition) {
            entry.preserveIncarnationForEdit(assigned);
          }
        }
        saved.preserveIncarnationForEdit(assigned);
        onIdentityAssigned();
      } finally {
        claiming = false;
      }
      return scope();
    }

    return LocalComicActions(
      key: ValueKey((saved.id, edition, ownerRevision)),
      store: LocalComicStore.device,
      changes: Listenable.merge([
        MiauCloud.localAccountRevision,
        store.changes,
        _comicDetailsRevision,
      ]),
      contextCurrent: current,
      scope: scope,
      authorize: () async {
        final cloud = MiauCloud(http.Client());
        try {
          await cloud.readSession();
          return current() && cloud.userId == owner;
        } finally {
          cloud.client.close();
        }
      },
      prepare: prepare,
      readerHandoff: readerHandoff,
    );
  }

  bool _openingEntry = false;
  final _nestedArtistWorks = <String>{};

  Future<void> openArtistWork(MediaEntry entry) async {
    if (!mounted || savingProgress) return;
    final existing = items
        .where((item) => sameCatalogWork(item, entry))
        .firstOrNull;
    final target = existing ?? entry;
    if (!_openingEntry) {
      await edit(target, null, null, true);
      return;
    }
    if (_nestedArtistWorks.length >= 3 || !_nestedArtistWorks.add(target.id)) {
      return;
    }
    try {
      // Related works nested over the active entry must not take ownership
      // of the top-level handoff controller.
      await _editEntry(target, null, null, true, null);
    } finally {
      _nestedArtistWorks.remove(target.id);
    }
  }

  bool _openingEpub = false;

  Future<void> edit([
    MediaEntry? entry,
    MediaKind? customKind,
    String? heroTag,
    bool loadCatalogDetails = false,
  ]) async {
    if (savingProgress || _openingEntry || !mounted) return;
    _openingEntry = true;
    final handoff = EntryHandoffCloseController(
      onAvailable: () {
        if (mounted && _pendingWorkLink != null) {
          unawaited(_switchOpenEntry());
        }
      },
    );
    _entryHandoff = handoff;
    try {
      await _editEntry(entry, customKind, heroTag, loadCatalogDetails, handoff);
    } finally {
      if (identical(_entryHandoff, handoff)) _entryHandoff = null;
      _openingEntry = false;
      if (mounted) {
        _scheduleWishlistStreamingRefresh();
        if ((view.prefs.getString(cloudStatusKey) ?? '').startsWith(
          'Sincronização pendente: feche a ficha',
        )) {
          scheduleCloudBackup(delay: Duration.zero);
        }
      }
      if (mounted && _pendingWorkLink != null && !_readingWorkLink) {
        unawaited(openSharedWorkLink());
      }
    }
  }

  Future<void> _editEntry(
    MediaEntry? entry,
    MediaKind? customKind,
    String? heroTag,
    bool loadCatalogDetails,
    EntryHandoffCloseController? handoff,
  ) async {
    final initial = entry;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final animateCover = animateWorkDetailsCover(
      width: MediaQuery.sizeOf(context).width,
      hasCover: heroTag != null && initial != null,
      reduceMotion: reduceMotion,
    );
    final selectedKind =
        initial?.kind ?? customKind ?? (singleCategory(tab) ?? kind);
    MediaEntry? savedEntry;
    String? deletionSnapshot;
    var deleteRequested = false;
    var routeOpen = true;
    LocalReadingAttachment? newFanficFile;
    final ownerAtOpen = MiauCloud.localAccountRevision.value;

    Widget buildDetails(MediaEntry? value) {
      final saved = value == null
          ? null
          : items.where((item) => item.id == value.id).firstOrNull;
      savedEntry = saved;
      deletionSnapshot = saved == null ? null : encodeLibrary([saved]);
      return EntryDialog(
        handoffCloseController: handoff,
        kind: selectedKind,
        entry: saved ?? value,
        prefs: widget.prefs,
        heroTag: animateCover ? heroTag : null,
        isSaved: saved != null,
        buildLocalComicActions: (shown) {
          final work = savedEntry;
          if (work == null ||
              work.id != shown.id ||
              localComicEdition(work) != localComicEdition(shown)) {
            return null;
          }
          return _localComicActions(
            work,
            ownerAtOpen,
            () => routeOpen,
            () {
              if (identical(savedEntry, work)) {
                deletionSnapshot = encodeLibrary([work]);
              }
            },
            readerHandoff: handoff == null ? null : _comicReaderHandoff,
          );
        },
        miauyomiChapters:
            miauyomiHistoryEnabled &&
                saved != null &&
                (MiauyomiChapterHistory.supports(saved) ||
                    (isDiscoverComic(saved) && !saved.isFanfic))
            ? (() {
                final work = saved;
                if (!MiauyomiChapterHistory.supports(work)) {
                  return const MiauyomiMonitorSummary(
                    issue: MiauyomiMonitorIssue.identityUnavailable,
                  );
                }
                final owner = widget.prefs.getString(cloudLocalOwnerKey);
                if (owner == null) {
                  return const MiauyomiMonitorSummary(
                    issue: MiauyomiMonitorIssue.accountUnavailable,
                  );
                }
                final identity = MiauyomiChapterHistory.editionIdentity(work);
                return MiauyomiChapterHistoryPanel(
                  key: ValueKey((work.id, work.incarnationId, identity)),
                  entry: work,
                  ownerId: owner,
                  current: () {
                    if (!mounted ||
                        !routeOpen ||
                        ownerAtOpen != MiauCloud.localAccountRevision.value ||
                        widget.prefs.getString(cloudLocalOwnerKey) != owner) {
                      return false;
                    }
                    final matches = items
                        .where((item) => item.id == work.id)
                        .take(2)
                        .toList();
                    return matches.length == 1 &&
                        MiauyomiChapterHistory.editionIdentity(
                              matches.single,
                            ) ==
                            identity;
                  },
                );
              })()
            : null,
        onDelete: () => deleteRequested = true,
        nominationEdition: _awardEdition,
        onNominate: _nominateWork,
        onHiddenChanged: scheduleCloudBackup,
        onOpenArtistWork: openArtistWork,
        onAddArtistCollection: saveArtistCollection,
        onMissingCommunityWork: (user) => syncCommunityWork(user),
        onOpenFriendsWork: openFriendsWork,
        isCatalogDuplicate: (work) => items.any(
          (item) => item.id != savedEntry?.id && sameCatalogWork(item, work),
        ),
        onReadCollectionWork: (work) {
          if (!mounted || !routeOpen) return null;
          final matches = items
              .where((item) => sameCatalogWork(item, work))
              .toList();
          if (matches.length != 1) return null;
          final saved = matches.single;
          savedEntry = saved;
          deletionSnapshot = encodeLibrary([saved]);
          return saved;
        },
        onQuickAdd: (planned) async {
          if (!mounted ||
              !routeOpen ||
              savingProgress ||
              ownerAtOpen != MiauCloud.localAccountRevision.value) {
            return false;
          }
          if (items.any((item) => sameCatalogWork(item, planned))) {
            return false;
          }
          final added = await commitCollectionChange([...items, planned]);
          if (added && mounted) {
            savedEntry = items
                .where((item) => item.id == planned.id)
                .firstOrNull;
            final saved = savedEntry;
            deletionSnapshot = saved == null ? null : encodeLibrary([saved]);
            // Attempt the ordinary CAS upload promptly, before an Android
            // handoff can pause this app. Keep the scheduled backup in case
            // another operation or temporary failure delays this attempt.
            if (routeOpen &&
                ownerAtOpen == MiauCloud.localAccountRevision.value &&
                cloudAutomaticEnabled(view.prefs) &&
                cloudForeground &&
                !cloudOperationBusy &&
                !cloudSyncBlocked) {
              await runAutomaticCloudSync(allowEntryWrite: true);
            }
          }
          return added;
        },
        onManualStatusSaved: (previous, next) =>
            offerSavedBookStatusCleanup(previous, next, ownerAtOpen),
        onNewFanficAttachment: (file) => newFanficFile = file,
        localMediaScope: localReviewMediaScope(
          route: () =>
              routeOpen && ownerAtOpen == MiauCloud.localAccountRevision.value,
        ),
        onSavePosterMedia: widget.store == null || isWebRuntime
            ? null
            : (previous, next, media) async {
                if (!mounted ||
                    !routeOpen ||
                    savingProgress ||
                    !media.current() ||
                    ownerAtOpen != MiauCloud.localAccountRevision.value) {
                  return false;
                }
                final index = items.indexWhere(
                  (item) => item.id == previous.id,
                );
                if (index < 0 ||
                    encodeLibrary([items[index]]) !=
                        encodeLibrary([previous])) {
                  return false;
                }
                final saved = await persistOpenedEntry(
                  index,
                  next,
                  media: media,
                );
                if (saved && mounted) {
                  savedEntry = items
                      .where((item) => item.id == next.id)
                      .firstOrNull;
                  final current = savedEntry;
                  deletionSnapshot = current == null
                      ? null
                      : encodeLibrary([current]);
                }
                return saved;
              },
        onSavePosterAction: (previous, next) async {
          if (!mounted ||
              !routeOpen ||
              savingProgress ||
              ownerAtOpen != MiauCloud.localAccountRevision.value) {
            return false;
          }
          final index = items.indexWhere((item) => item.id == previous.id);
          if (index < 0 ||
              encodeLibrary([items[index]]) != encodeLibrary([previous])) {
            return false;
          }
          final saved = await persistOpenedEntry(index, next);
          if (saved && mounted) {
            savedEntry = items.where((item) => item.id == next.id).firstOrNull;
            final current = savedEntry;
            deletionSnapshot = current == null
                ? null
                : encodeLibrary([current]);
          }
          return saved;
        },
      );
    }

    final needsCatalog =
        initial != null &&
        loadCatalogDetails &&
        !items.any((item) => item.id == initial.id) &&
        isOnlineCatalogEntry(initial);
    final needsRuntime =
        initial != null &&
        initial.kind == MediaKind.film &&
        initial.source.isNotEmpty &&
        (initial.runtimeMinutes ?? 0) <= 0;

    Future<Widget> prepare() async {
      var value = initial;
      final client = ApiCacheClient(http.Client(), widget.prefs);
      try {
        final catalog = Catalog(client);
        if (needsCatalog && value != null) {
          try {
            value = await catalog.details(
              value,
              omdb: await storage.read(key: 'omdb') ?? '',
              rawg: await storage.read(key: 'rawg') ?? '',
              tmdb: await storage.read(key: 'tmdb') ?? '',
            );
          } catch (_) {
            // Open with the metadata already available.
          }
        }
        final film = value;
        if (routeOpen &&
            mounted &&
            film != null &&
            film.kind == MediaKind.film &&
            film.source.isNotEmpty &&
            (film.runtimeMinutes ?? 0) <= 0) {
          final runtime = await catalog.filmRuntime(
            film,
            tmdb: await storage.read(key: 'tmdb') ?? '',
            omdb: await storage.read(key: 'omdb') ?? '',
          );
          if (runtime != null && mounted && routeOpen) {
            final index = items.indexWhere((item) => item.id == film.id);
            final current = index < 0 ? film : items[index];
            final enriched = MediaEntry.fromJson({
              ...current.toJson(),
              'runtimeMinutes': runtime,
            });
            if (index < 0) {
              value = enriched;
            } else if (!savingProgress) {
              savingProgress = true;
              try {
                if (await writeEntry(index, enriched) && mounted) {
                  setState(() => items[index] = enriched);
                  value = enriched;
                }
              } finally {
                if (mounted) setState(() => savingProgress = false);
              }
            }
          }
        }
      } catch (_) {
        // Metadata failure must not prevent opening the work.
      } finally {
        client.close();
      }
      if (!mounted || !routeOpen) return const SizedBox.shrink();
      return buildDetails(value);
    }

    final Widget dialog;
    if (needsCatalog || needsRuntime) {
      final pending = prepare();
      dialog = FutureBuilder<Widget>(
        future: pending,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.done) {
            return snapshot.data ?? buildDetails(initial);
          }
          return WorkDetailsSkeleton(
            entry: initial,
            heroTag: animateCover ? heroTag : null,
          );
        },
      );
    } else {
      dialog = buildDetails(initial);
    }
    final result = animateCover
        ? await Navigator.of(context).push<MediaEntry>(
            PageRouteBuilder<MediaEntry>(
              pageBuilder: (routeContext, _, _) =>
                  AnnotatedRegion<SystemUiOverlayStyle>(
                    value: workDetailsSystemUiStyle(
                      Theme.of(routeContext).scaffoldBackgroundColor,
                    ),
                    child: Scaffold(
                      body: SafeArea(child: Center(child: dialog)),
                    ),
                  ),
              transitionDuration: const Duration(milliseconds: 320),
              reverseTransitionDuration: const Duration(milliseconds: 240),
              transitionsBuilder: (_, animation, _, child) =>
                  FadeTransition(opacity: animation, child: child),
            ),
          )
        : await showDialog<MediaEntry>(
            context: context,
            animationStyle: reduceMotion
                ? AnimationStyle.noAnimation
                : const AnimationStyle(
                    duration: Duration(milliseconds: 220),
                    reverseDuration: Duration(milliseconds: 160),
                  ),
            builder: (_) => dialog,
          );
    routeOpen = false;
    if (!mounted) return;
    _comicDetailsRevision.value++;
    final deletedEntry = savedEntry;
    if (deleteRequested && deletedEntry != null) {
      final current = items
          .where((item) => item.id == deletedEntry.id)
          .firstOrNull;
      if (savingProgress ||
          current == null ||
          encodeLibrary([current]) != deletionSnapshot) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('A obra mudou. Abra os detalhes novamente.'),
          ),
        );
        return;
      }
      bool currentDeletion() =>
          mounted &&
          !savingProgress &&
          ownerAtOpen == MiauCloud.localAccountRevision.value &&
          items.any(
            (item) =>
                item.id == current.id &&
                encodeLibrary([item]) == deletionSnapshot,
          );
      final targets = await chooseLocalEpubCleanup(
        [current],
        removingWorks: true,
        current: currentDeletion,
      );
      if (!currentDeletion()) return;
      final deleted = await commitCollectionChange(
        items.where((item) => item.id != current.id).toList(),
        explicitNativeRemoval: true,
        undoMessage: 'Obra excluída',
      );
      if (deleted) {
        await removeChosenLocalEpubs(
          targets,
          stillEligible: (target) =>
              ownerAtOpen == MiauCloud.localAccountRevision.value &&
              !items.any((item) => item.id == target.bookId),
        );
      }
      if (!deleted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(AppFailure.storageMessage)),
        );
      }
      return;
    }
    if (result == null ||
        savingProgress ||
        ownerAtOpen != MiauCloud.localAccountRevision.value) {
      return;
    }
    final index = items.indexWhere((item) => item.id == result.id);
    if (index >= 0 &&
        (savedEntry == null ||
            encodeLibrary([items[index]]) != deletionSnapshot)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('A obra mudou. Abra os detalhes novamente.'),
        ),
      );
      return;
    }
    if (index < 0 && savedEntry != null) return;
    final previous = index < 0 ? null : items[index];
    bool saved;
    if (index < 0) {
      if (items.any((item) => sameCatalogWork(item, result))) return;
      saved = await commitCollectionChange([
        ...items,
        result,
      ], undoMessage: 'Obra adicionada');
    } else {
      saved = await persistOpenedEntry(
        index,
        result,
        undoMessage: 'Alterações salvas',
      );
    }
    final fanficFile = newFanficFile;
    if (saved && mounted && result.isFanfic && fanficFile != null) {
      var attached = false;
      try {
        attached = await fanficFile.save(result.id);
      } catch (_) {
        // A storage failure must not undo the successfully saved ficha.
      }
      if (!attached &&
          mounted &&
          ownerAtOpen == MiauCloud.localAccountRevision.value) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Ficha salva. Anexe o arquivo novamente nos detalhes.',
            ),
          ),
        );
      }
    }
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
    if (saved && mounted && previous != null && fanficFile == null) {
      await offerSavedBookStatusCleanup(previous, result, ownerAtOpen);
    }
  }

  @override
  Widget build(BuildContext context) {
    PerformanceDiagnostics.refreshRate = View.of(context).display.refreshRate;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final sideNavigation = useSideNavigation(viewportWidth);
    final narrowNavigation =
        MediaQuery.sizeOf(context).width < 340 ||
        MediaQuery.textScalerOf(context).scale(14) > 19;
    return PopScope(
      canPop: !settingsOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && settingsOpen) toggleSettings(false);
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Color(widget.palette.header),
          foregroundColor: Colors.white,
          iconTheme: const IconThemeData(color: Colors.white, size: 24),
          actionsIconTheme: const IconThemeData(color: Colors.white, size: 24),
          centerTitle: true,
          leading: settingsOpen
              ? IconButton(
                  tooltip: 'Voltar',
                  color: Colors.white,
                  onPressed: () => toggleSettings(false),
                  icon: const Icon(Icons.arrow_back_rounded),
                )
              : IconButton(
                  tooltip: 'Buscar na biblioteca',
                  color: Colors.white,
                  onPressed: openLibraryBrowser,
                  icon: const Icon(Icons.search_rounded),
                ),
          actions: [
            if (!settingsOpen && tab == 4)
              IconButton(
                tooltip: 'Perguntas frequentes',
                color: Colors.white,
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => const ProfileFaqPage()),
                ),
                icon: const Icon(Icons.info_outline_rounded),
              ),
            if (!settingsOpen && tab == 0)
              HomeSocialInboxButton(
                coverReviews: coverReviewQueue,
                onChooseCover: _chooseReviewedBookCover,
                onOpenCoverReview: _openReviewedBook,
                onSearchReviewedBook: _searchReviewedBookMetadata,
                onPickCoverGallery: _pickReviewedBookCover,
                onRetryUnrecognizedCovers: (ids) =>
                    _retryUnrecognizedCovers(context, ids),
                key: ValueKey(widget.prefs.getString(cloudLocalOwnerKey)),
                autoSync: _friendsWorkAuto,
                badgeCache: _socialBadgeCache,
                activitiesCache: _homeFeedCache,
                onOpen: (entry) => edit(entry),
                onOpenEpisode: openActivityEpisode,
                onAccount: () => toggleSettings(true),
                releaseInbox: calendar.inbox,
                library: items,
                refreshLocal: () => calendar.syncInbox(items),
                onOpenRelease: (id) async {
                  if (!mounted) return;
                  for (final entry in items) {
                    if (entry.id == id) {
                      await edit(entry);
                      break;
                    }
                  }
                },
              ),
            if (!settingsOpen)
              IconButton(
                tooltip: 'Ajustes',
                color: Colors.white,
                onPressed: () => openTabSettings(),
                icon: Icon(const UIconsRR().settings),
              ),
          ],
          toolbarHeight: 76,
          bottom: !settingsOpen && tab == 0 && _patinhasYear != null
              ? PreferredSize(
                  preferredSize: Size.fromHeight(
                    PatinhasCampaignBanner.heightFor(
                      MediaQuery.sizeOf(context).width,
                      _patinhasYear!,
                      MediaQuery.textScalerOf(context).scale(14),
                    ),
                  ),
                  child: PatinhasCampaignBanner(
                    year: _patinhasYear!,
                    onTap: openPatinhasCampaign,
                  ),
                )
              : null,
          title: settingsOpen
              ? const Text('Ajustes', style: TextStyle(color: Colors.white))
              : Image.asset(
                  'assets/logo.png',
                  cacheWidth: 1086,
                  width:
                      !settingsOpen &&
                          (tab == 0 || tab == 4) &&
                          viewportWidth < 420
                      ? 128
                      : 184,
                  fit: BoxFit.contain,
                  semanticLabel: 'Miauboxd',
                ),
        ),
        body: Column(
          children: [
            MiauLegacyReconnectNotice(
              session: _reconnectNoticeSession,
              visible:
                  !settingsOpen && MediaQuery.viewInsetsOf(context).bottom == 0,
              onConnected: () {
                unawaited(initializeSocialSync());
                if (cloudAutomaticEnabled(widget.prefs)) {
                  scheduleCloudBackup(delay: Duration.zero);
                  startCloudRevisionPolling();
                }
              },
            ),
            Expanded(
              child: Row(
                children: [
                  if (sideNavigation)
                    AdaptiveLibrarySidebar(
                      width: viewportWidth,
                      selectedIndex: settingsOpen ? null : tab,
                      onSelected: (index) {
                        if (settingsOpen) toggleSettings(false);
                        selectTab(index);
                      },
                      onSettings: () => openTabSettings(),
                      settingsSelected: settingsOpen,
                    ),
                  Expanded(
                    key: const ValueKey('library-content'),
                    child: Stack(
                      children: [
                        Offstage(
                          offstage: settingsOpen,
                          child: TickerMode(
                            enabled: !settingsOpen,
                            child: PageView.builder(
                              controller: pages,
                              onPageChanged: (value) {
                                DevEvents.setTab(value);
                                setState(() {
                                  tab = value;
                                  revealedId = null;
                                });
                                _scheduleWishlistStreamingRefresh();
                                if (value == 0) {
                                  _updatePatinhasSeason();
                                  WidgetsBinding.instance.addPostFrameCallback((
                                    _,
                                  ) {
                                    if (mounted) {
                                      unawaited(_showPatinhasCampaignOnce());
                                    }
                                  });
                                }
                                final timer = _tabTimer;
                                if (_tabTarget == value && timer != null) {
                                  _tabTimer = null;
                                  _tabTarget = null;
                                  WidgetsBinding.instance.addPostFrameCallback((
                                    _,
                                  ) {
                                    PerformanceDiagnostics.navigationMs[[
                                          'Início',
                                          'Descobrir',
                                          'Lista',
                                          'Diário',
                                          'Perfil',
                                        ][value]] =
                                        timer.elapsedMilliseconds;
                                  });
                                }
                              },
                              itemCount: 5,
                              itemBuilder: (context, index) => KeyedSubtree(
                                key: ValueKey((reloadGeneration, index)),
                                child: buildPage(context, index),
                              ),
                            ),
                          ),
                        ),
                        if (settingsVisited)
                          Offstage(
                            offstage: !settingsOpen,
                            child: TickerMode(
                              enabled: settingsOpen,
                              child: _SettingsTab(sections: settingsSections),
                            ),
                          ),
                        if (!isWebRuntime)
                          Offstage(
                            child: AndroidServicesPanel(
                              prefs: widget.prefs,
                              active: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        floatingActionButton: settingsOpen || tab != 1
            ? null
            : FloatingActionButton(
                onPressed: addOnline,
                tooltip: 'Nova obra',
                child: Icon(const UIconsRR().plus),
              ),
        bottomNavigationBar: settingsOpen || sideNavigation
            ? null
            : NavigationBar(
                labelBehavior: narrowNavigation
                    ? NavigationDestinationLabelBehavior.alwaysHide
                    : NavigationDestinationLabelBehavior.alwaysShow,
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
                    icon: const Icon(Icons.person_outline_rounded),
                    label: 'Perfil',
                  ),
                ],
              ),
      ),
    );
  }
}

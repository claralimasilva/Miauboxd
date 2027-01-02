part of 'main.dart';

/// Settings retain their own storage namespace while the overlay is closed.
class _SettingsTab extends StatefulWidget {
  const _SettingsTab({required this.sections, this.storageBucket});
  final List<Widget> Function(BuildContext) sections;
  final PageStorageBucket? storageBucket;

  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab>
    with AutomaticKeepAliveClientMixin<_SettingsTab> {
  final bucket = PageStorageBucket();
  final scroll = ScrollController(keepScrollOffset: false);

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return PageStorage(
      bucket: widget.storageBucket ?? bucket,
      child: Builder(
        builder: (context) => LayoutBuilder(
          builder: (context, constraints) => ListView(
            key: const ValueKey('settings-scroll'),
            controller: scroll,
            primary: false,
            padding: EdgeInsets.symmetric(
              horizontal: constraints.maxWidth > 760
                  ? (constraints.maxWidth - 728) / 2
                  : 16,
              vertical: 16,
            ),
            children: widget.sections(context),
          ),
        ),
      ),
    );
  }
}

class _SettingsHeading extends StatelessWidget {
  const _SettingsHeading(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
    child: Text(
      label,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

extension _LibrarySettingsPage on _LibraryScreenState {
  Future<void> _receiveTravelMedia(BuildContext origin) async {
    if (!mounted ||
        savingProgress ||
        cloudOperationBusy ||
        _openingEntry ||
        _receivingTravelMedia) {
      return;
    }
    _receivingTravelMedia = true;
    try {
      final revision = MiauCloud.localAccountRevision.value;
      final owner = view.prefs.getString(cloudLocalOwnerKey);
      bool active() =>
          mounted &&
          origin.mounted &&
          !savingProgress &&
          !cloudOperationBusy &&
          !_openingEntry &&
          MiauCloud.localAccountRevision.value == revision &&
          view.prefs.getString(cloudLocalOwnerKey) == owner;
      final hint = await showTravelMediaPreview(origin);
      if (!origin.mounted || hint == null || !active()) return;

      // The code contains no record identity. A local title match is a candidate
      // for explicit selection, never an automatic match or import.
      final matches = hint.localMatches(items);
      if (matches.isNotEmpty) {
        final selected = await showTravelMediaMatches(
          origin,
          matches,
          allowCatalog: true,
        );
        if (!active() || selected == null) return;
        if (selected is MediaEntry) {
          final current = items
              .where(
                (item) =>
                    item.id == selected.id &&
                    item.incarnationId == selected.incarnationId &&
                    sameCatalogWork(item, selected),
              )
              .firstOrNull;
          if (current != null) await edit(current);
          return;
        }
        if (selected != TravelMediaChoice.catalog) return;
      } else {
        final search = await showDialog<bool>(
          context: origin,
          builder: (dialogContext) => AlertDialog(
            actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
            scrollable: true,
            title: const Text('Pesquisar no catálogo?'),
            content: Text(
              'Não encontramos “${hint.title}” na biblioteca local. '
              'A pesquisa envia o título ao catálogo escolhido pelo Miauboxd; '
              'nenhuma obra será salva sem sua confirmação.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Pesquisar'),
              ),
            ],
          ),
        );
        if (search != true) return;
      }
      if (!origin.mounted || !active()) return;
      final candidate = await Navigator.of(origin).push<MediaEntry>(
        MaterialPageRoute(
          builder: (_) => CatalogScreen(
            kind: hint.kind,
            query: hint.title,
            deferDetails: true,
          ),
        ),
      );
      if (!origin.mounted ||
          !active() ||
          candidate == null ||
          candidate.kind != hint.kind) {
        return;
      }

      // A catalog alias may already correspond to a saved item. Re-read the
      // library after the search and select an existing ID explicitly.
      final existing = items
          .where((item) => sameCatalogWork(item, candidate))
          .toList();
      if (existing.isNotEmpty) {
        final selected = await showTravelMediaMatches(
          origin,
          existing,
          allowCatalog: false,
        );
        if (!active() || selected is! MediaEntry) return;
        final current = items
            .where(
              (item) =>
                  item.id == selected.id &&
                  item.incarnationId == selected.incarnationId &&
                  sameCatalogWork(item, selected),
            )
            .firstOrNull;
        if (current != null) await edit(current);
        return;
      }
      // Never replace an existing ID if the catalog identity is inconsistent.
      if (items.any((item) => item.id == candidate.id)) return;
      if (active()) await edit(candidate, null, null, true);
    } finally {
      _receivingTravelMedia = false;
    }
  }

  static const _coverBatchSize = 5;
  static const _coverFailureReasonLimit = 1000;

  bool _missingBookCover(MediaEntry item) =>
      item.kind == MediaKind.book &&
      !item.isFanfic &&
      item.poster.trim().isEmpty &&
      !GalleryBookCovers.hasKnown(item.id);

  BookCoverRecoverySnapshot _coverRecoverySnapshot() =>
      BookCoverRecoverySnapshot.compute(
        library: items,
        isMissingCover: _missingBookCover,
        queue: coverReviewQueue,
        checkpoint: coverRecoveryCheckpoint,
      );

  DateTime? _activeCoverCooldown() {
    final now = DateTime.now();
    final hostCooldown = ApiCacheClient.nextAvailableAt(
      view.prefs,
      BookCatalog.coverRecoveryHosts,
      clock: () => now,
    );
    final checkpointCooldown = coverRecoveryCheckpoint.cooldownUntil;
    DateTime? latest;
    if (hostCooldown != null && hostCooldown.isAfter(now)) {
      latest = hostCooldown;
    }
    if (checkpointCooldown != null &&
        checkpointCooldown.isAfter(now) &&
        (latest == null || checkpointCooldown.isAfter(latest))) {
      latest = checkpointCooldown;
    }
    return latest;
  }

  String _coverFailureBreakdown(BookCoverRecoverySnapshot snapshot) {
    final counts = <BookCoverProviderFailure, int>{};
    var totalOccurrences = 0;
    for (final item in snapshot.temporaryFailures) {
      final failures =
          _coverFailureReasons[item.id] ??
          coverRecoveryCheckpoint.failureDiagnosticsFor(item);
      if (failures == null || failures.isEmpty) continue;
      for (final failure in failures) {
        counts.update(failure, (count) => count + 1, ifAbsent: () => 1);
        totalOccurrences++;
      }
    }
    if (counts.isEmpty) return '';
    const labels = {
      BookCoverFailureKind.rateLimited: 'Limite de consultas (429)',
      BookCoverFailureKind.localQuota: 'Limite local de consultas',
      BookCoverFailureKind.quotaLimited: 'Limite de consultas',
      BookCoverFailureKind.timeout: 'Tempo esgotado',
      BookCoverFailureKind.serverError: 'Resposta indisponível (5xx)',
      BookCoverFailureKind.other: 'Indisponível',
    };
    final providers = [
      for (final name in BookCatalog.coverRecoveryProviders)
        if (counts.keys.any((item) => item.provider == name)) name,
      for (final name
          in counts.keys
              .map((item) => item.provider)
              .where(
                (name) => !BookCatalog.coverRecoveryProviders.contains(name),
              )
              .toSet())
        name,
    ];
    final details = <String>[];
    for (final provider in providers) {
      for (final kind in const [
        BookCoverFailureKind.rateLimited,
        BookCoverFailureKind.localQuota,
        BookCoverFailureKind.quotaLimited,
        BookCoverFailureKind.timeout,
        BookCoverFailureKind.serverError,
        BookCoverFailureKind.other,
      ]) {
        final key = BookCoverProviderFailure(provider: provider, kind: kind);
        if (counts[key] case final count?) {
          details.add(
            provider.isEmpty
                ? '${labels[kind]}: $count'
                : '$provider — ${labels[kind]}: $count',
          );
        }
      }
    }
    if (details.isEmpty) return '';
    final hasMultiple = totalOccurrences > snapshot.temporaryFailureCount;
    return 'Fontes e motivos: ${details.join(' · ')}'
        '${hasMultiple ? "\nUma consulta pode falhar em mais de uma fonte." : ""}';
  }

  Widget _bookCoverRepairTile(BuildContext context) {
    final snapshot = _coverRecoverySnapshot();
    final missing = snapshot.missing;
    final notConsulted = snapshot.notConsultedCount;
    final failed = snapshot.temporaryFailureCount;
    final retry = notConsulted == 0;
    final outcomeBreakdown = snapshot.formatOutcomeCounts();
    final fullBreakdown = snapshot.formatOutcomeCounts(
      includeNotConsulted: true,
    );
    final pausedSystemic =
        coverRecoveryCheckpoint.pausedBySystemicFailure && failed > 0;
    final String subtitle;
    if (repairingBookCovers) {
      final progressLine = _coverRepairRetryingOnly
          ? 'Repetindo falhas temporárias · $coverRepairDone de $coverRepairTotal…'
          : 'Buscando capas de 5 em 5 · ${snapshot.attemptedCount} de ${snapshot.total} consultados…';
      subtitle = outcomeBreakdown.isEmpty
          ? progressLine
          : '$progressLine\n$outcomeBreakdown';
    } else if (pausedSystemic) {
      final waitNote = _coverResumeRequested
          ? 'retomada após intervalo.'
          : 'aguarde o intervalo antes de tentar novamente.';
      subtitle =
          'Busca pausada por falha temporária · Consultas pendentes: $failed · $waitNote'
          '${fullBreakdown.isEmpty ? '' : '\n$fullBreakdown'}';
    } else if (_coverResumeRequested && failed > 0) {
      subtitle =
          'Consultas pendentes: $failed (${failed == 1 ? 'falha temporária' : 'falhas temporárias'}) · serão retomadas automaticamente.'
          '${fullBreakdown.isEmpty ? '' : '\n$fullBreakdown'}';
    } else if (missing == 0) {
      subtitle = 'Todos os livros elegíveis já têm capa.';
    } else if (retry) {
      subtitle = outcomeBreakdown.isEmpty
          ? '$missing sem capa.'
          : '$missing sem capa · $outcomeBreakdown.';
    } else if (snapshot.attemptedCount > 0) {
      subtitle =
          '${snapshot.attemptedCount} de ${snapshot.total} consultados · $fullBreakdown.';
    } else {
      subtitle =
          '$notConsulted ainda não consultados. Uma busca em lotes de 5 sem trocar capas existentes.';
    }
    final reasons = _coverFailureBreakdown(snapshot);
    return ListTile(
      leading: const Icon(Icons.image_search_rounded),
      title: Text(retry ? 'Tentar capas novamente' : 'Buscar capas de livros'),
      subtitle: Text(reasons.isEmpty ? subtitle : '$subtitle\n$reasons'),
      trailing: repairingBookCovers || _coverResumeRequested
          ? IconButton(
              tooltip: 'Pausar busca de capas',
              onPressed: () {
                unawaited(_coverProgressNotification.cancel());
                rebuild(() {
                  cancelCoverRepair = true;
                  _coverResumeRequested = false;
                  _coverRetryTimer?.cancel();
                });
              },
              icon: const Icon(Icons.stop_circle_outlined),
            )
          : failed > 0 && !retry && !savingProgress
          ? IconButton(
              tooltip: 'Repetir as consultas que falharam',
              onPressed: () => _repairBookCovers(context, retry: true),
              icon: const Icon(Icons.refresh_rounded),
            )
          : null,
      onTap:
          missing == 0 ||
              repairingBookCovers ||
              _coverResumeRequested ||
              savingProgress
          ? null
          : () => _repairBookCovers(context, retry: retry),
    );
  }

  void _scheduleCoverResume() {
    _coverRetryTimer?.cancel();
    if (!mounted ||
        !_coverForeground ||
        !_coverResumeRequested ||
        repairingBookCovers) {
      return;
    }
    final snapshot = _coverRecoverySnapshot();
    final pending = snapshot.hasNotConsulted;
    final failed = snapshot.hasTemporaryFailures;
    final pausedSystemic = coverRecoveryCheckpoint.pausedBySystemicFailure;
    const delays = [60, 120, 300];
    if (pausedSystemic) {
      if (!failed || _coverRetryAttempts >= delays.length) {
        _coverResumeRequested = false;
        return;
      }
    } else if (!pending && (!failed || _coverRetryAttempts >= delays.length)) {
      _coverResumeRequested = false;
      return;
    }
    final baseDelay = (!pausedSystemic && pending)
        ? 3
        : delays[_coverRetryAttempts.clamp(0, delays.length - 1)];
    var delayDuration = Duration(seconds: baseDelay);
    if (pausedSystemic || !pending) {
      final cooldownUntil = _activeCoverCooldown();
      if (cooldownUntil != null) {
        final remaining = cooldownUntil.difference(DateTime.now());
        if (remaining > delayDuration) {
          delayDuration = remaining + const Duration(seconds: 1);
        }
      }
    }
    _coverRetryTimer = Timer(delayDuration, () {
      if (!mounted || !_coverForeground || !_coverResumeRequested) return;
      if (savingProgress || repairingBookCovers) {
        _scheduleCoverResume();
        return;
      }
      unawaited(_repairBookCovers(viewContext, retry: true, automatic: true));
    });
  }

  Future<CoverRetrySummary?> _retryUnrecognizedCovers(
    BuildContext origin,
    List<String> bookIds,
  ) {
    final targets = {
      for (final id in bookIds)
        if (!coverReviewQueue.hasChoices(id)) id,
    };
    if (targets.isEmpty) {
      return Future.value((
        checked: 0,
        updated: 0,
        ambiguous: 0,
        unrecognized: 0,
        failed: 0,
      ));
    }
    return _repairBookCovers(origin, retry: true, onlyIds: targets);
  }

  Future<void> _openCoverReviewListFromSettings(
    BuildContext origin, {
    required bool updated,
    bool unrecognized = false,
  }) async {
    final revision = MiauCloud.localAccountRevision.value;
    await Navigator.of(origin).push<void>(
      MaterialPageRoute(
        builder: (_) => BookCoverReviewListPage(
          queue: coverReviewQueue,
          updated: updated,
          unrecognized: unrecognized,
          revision: revision,
          choose: _chooseReviewedBookCover,
          openManual: _openReviewedBook,
          search: _searchReviewedBookMetadata,
          pickGallery: _pickReviewedBookCover,
          retryUnrecognized: (ids) => _retryUnrecognizedCovers(origin, ids),
        ),
      ),
    );
  }

  Future<CoverRetrySummary?> _repairBookCovers(
    BuildContext settingsContext, {
    required bool retry,
    bool automatic = false,
    Set<String>? onlyIds,
  }) async {
    if (repairingBookCovers ||
        savingProgress ||
        !mounted ||
        !_coverForeground) {
      return null;
    }
    if (onlyIds == null &&
        !automatic &&
        coverRecoveryCheckpoint.pausedBySystemicFailure) {
      final activeCooldown = _activeCoverCooldown();
      if (activeCooldown != null) {
        final waitSeconds = activeCooldown
            .difference(DateTime.now())
            .inSeconds
            .clamp(1, 3600);
        if (settingsContext.mounted) {
          ScaffoldMessenger.of(settingsContext).showSnackBar(
            SnackBar(
              content: Text(
                'Fontes em pausa temporária. Aguarde ${waitSeconds}s antes de tentar novamente.',
              ),
            ),
          );
        }
        return null;
      }
    }
    await _refreshGalleryCoverPresence();
    if (repairingBookCovers ||
        savingProgress ||
        !mounted ||
        !_coverForeground) {
      return null;
    }
    if (!automatic) {
      _coverRetryTimer?.cancel();
      _coverRetryAttempts = 0;
    }
    coverRecoveryCheckpoint.reconcile(
      items,
      isMissingCover: _missingBookCover,
      queue: coverReviewQueue,
    );
    final missing = items.where(_missingBookCover).toList();
    final List<MediaEntry> queue;
    var retryOnly = false;
    if (onlyIds != null) {
      retryOnly = true;
      queue = missing
          .where(
            (item) =>
                onlyIds.contains(item.id) &&
                !coverReviewQueue.hasChoices(item.id),
          )
          .toList();
    } else {
      final snapshot = _coverRecoverySnapshot();
      final cooldownUntil = _activeCoverCooldown();
      if (!automatic &&
          coverRecoveryCheckpoint.pausedBySystemicFailure &&
          cooldownUntil != null) {
        final waitSeconds = cooldownUntil
            .difference(DateTime.now())
            .inSeconds
            .clamp(1, 3600);
        if (settingsContext.mounted) {
          ScaffoldMessenger.of(settingsContext).showSnackBar(
            SnackBar(
              content: Text(
                'Fontes em pausa temporária. Aguarde ${waitSeconds}s antes de tentar novamente.',
              ),
            ),
          );
        }
        return null;
      }
      if (coverRecoveryCheckpoint.pausedBySystemicFailure &&
          cooldownUntil == null) {
        coverRecoveryCheckpoint.clearPause();
      }
      final failed = snapshot.temporaryFailures;
      final pending = snapshot.notConsulted;
      if (!automatic && retry && failed.isEmpty && pending.isEmpty) {
        final manualTargets = missing
            .where((item) => !coverReviewQueue.hasChoices(item.id))
            .toList();
        coverRecoveryCheckpoint.prepareFullRetry(manualTargets);
        retryOnly = true;
        queue = manualTargets;
      } else {
        retryOnly = automatic
            ? (pending.isEmpty ||
                  coverRecoveryCheckpoint.pausedBySystemicFailure)
            : (retry && failed.isNotEmpty);
        if (automatic && retryOnly && _coverRetryAttempts >= 3) return null;
        queue = (retryOnly ? failed : pending)
            .where((item) => !coverReviewQueue.hasChoices(item.id))
            .toList();
        if (automatic && retryOnly) _coverRetryAttempts++;
      }
    }
    if (queue.isEmpty) {
      if (onlyIds == null) _coverResumeRequested = false;
      return (checked: 0, updated: 0, ambiguous: 0, unrecognized: 0, failed: 0);
    }
    if (onlyIds == null) _coverResumeRequested = true;
    final initialSnapshot = _coverRecoverySnapshot();
    final initialDone = retryOnly ? 0 : initialSnapshot.attemptedCount;
    final initialTotal = retryOnly ? queue.length : initialSnapshot.total;
    rebuild(() {
      repairingBookCovers = true;
      _coverRepairRetryingOnly = retryOnly;
      cancelCoverRepair = false;
      coverRepairDone = initialDone;
      coverRepairTotal = initialTotal;
    });
    final client = ApiCacheClient(
      http.Client(),
      view.prefs,
      background: true,
      allowSharedFallback: false,
    );
    final accountRevision = MiauCloud.localAccountRevision.value;
    // Manual runs on Android continue gracefully while the OS keeps the
    // process alive so the discreet progress notification updates even after
    // leaving the app; automatic retries still require foreground.
    bool stillCurrent() =>
        mounted &&
        (!automatic && isAndroidNative || _coverForeground) &&
        !cancelCoverRepair &&
        accountRevision == MiauCloud.localAccountRevision.value;
    var checkedTotal = 0;
    var updatedTotal = 0;
    var ambiguousTotal = 0;
    var unrecognizedTotal = 0;
    var failedTotal = 0;
    var storageFailed = false;
    var pausedBySystemic = false;
    var consecutiveAllFailedBatches = 0;
    await _coverProgressNotification.updateProgress(
      done: initialDone,
      total: initialTotal,
      force: true,
    );
    try {
      final catalog =
          view.bookCoverCatalog ??
          BookCatalog(client, specializedSources: true);
      final memo =
          <
            (String, String, String, String, String),
            ({
              String cover,
              List<BookEdition> options,
              bool partial,
              bool failed,
              Set<BookCoverProviderFailure> failures,
            })
          >{};
      for (var offset = 0; offset < queue.length; offset += _coverBatchSize) {
        if (!stillCurrent() || savingProgress) break;
        final batch = queue.skip(offset).take(_coverBatchSize).toList();
        final processed = <MediaEntry>[];
        final covers = <String, (MediaEntry, String)>{};
        final reviews = <BookCoverReview>[];
        final retryItems = <MediaEntry>[];
        final temporaryReasons = <String, Set<BookCoverProviderFailure>>{};
        var hardFailedCount = 0;
        for (final item in batch) {
          if (!stillCurrent()) break;
          final live = items.where((row) => row.id == item.id).firstOrNull;
          if (live == null ||
              !_missingBookCover(live) ||
              !BookCoverReview(item, const []).matches(live)) {
            continue;
          }
          final memoKey = (
            item.title,
            item.bookAuthor,
            item.bookIsbn,
            item.bookPublisher,
            item.bookLanguage,
          );
          final result = memo[memoKey] ??= await () async {
            var options = <BookEdition>[];
            var partial = false;
            var failures = const <BookCoverProviderFailure>{};
            try {
              final cover = await catalog.recoverCoverWithStatus(
                title: item.title,
                author: item.bookAuthor,
                isbn: item.bookIsbn,
                publisher: item.bookPublisher,
                language: item.bookLanguage,
                onCandidates: (rows) => options = rows,
                onPartialAvailability: () => partial = true,
                onProviderFailures: (value) => failures = value,
              );
              return (
                cover: cover,
                options: options,
                partial: partial,
                failed: false,
                failures: failures,
              );
            } on BookCoverLookupUnavailable catch (error) {
              return (
                cover: '',
                options: options,
                partial: partial,
                failed: true,
                failures: failures.isNotEmpty ? failures : error.failures,
              );
            } on Exception {
              return (
                cover: '',
                options: options,
                partial: partial,
                failed: true,
                failures: failures,
              );
            }
          }();
          if (accountRevision != MiauCloud.localAccountRevision.value) break;
          processed.add(live);
          if (!result.failed && result.cover.isNotEmpty) {
            covers[item.id] = (item, result.cover);
          } else if (result.options.isNotEmpty) {
            // A provider failure does not invalidate plausible choices from
            // another available catalog.
            reviews.add(BookCoverReview(item, result.options));
          } else if (result.failed || result.partial) {
            // A failed source is not proof that a matching edition is absent.
            retryItems.add(live);
            if (result.failures.isNotEmpty) {
              temporaryReasons[live.id] = result.failures;
            }
            if (result.failed) hardFailedCount++;
          } else {
            reviews.add(BookCoverReview(item, const []));
          }
        }
        if (processed.isEmpty ||
            !mounted ||
            savingProgress ||
            accountRevision != MiauCloud.localAccountRevision.value) {
          break;
        }
        final next = items.map((item) {
          final match = covers[item.id];
          if (match == null || !_missingBookCover(item)) return item;
          final (original, cover) = match;
          if (item.title != original.title ||
              item.bookAuthor != original.bookAuthor ||
              item.bookIsbn != original.bookIsbn ||
              item.bookPublisher != original.bookPublisher ||
              item.bookLanguage != original.bookLanguage) {
            return item;
          }
          return MediaEntry.fromJson({...item.toJson(), 'poster': cover});
        }).toList();
        final changed = [
          for (var i = 0; i < next.length; i++)
            if (!identical(next[i], items[i])) next[i],
        ];
        if (changed.isNotEmpty && !await _saveRepairedBookCovers(next)) {
          storageFailed = true;
          _coverResumeRequested = false;
          if (settingsContext.mounted) {
            ScaffoldMessenger.of(settingsContext).showSnackBar(
              const SnackBar(content: Text(AppFailure.storageMessage)),
            );
          }
          return null;
        }
        if (!mounted ||
            accountRevision != MiauCloud.localAccountRevision.value) {
          break;
        }
        final batchResolved = changed.length + reviews.length;
        if (batchResolved == 0 && retryItems.length == processed.length) {
          consecutiveAllFailedBatches++;
        } else if (batchResolved > 0) {
          consecutiveAllFailedBatches = 0;
        }
        final systemicPause =
            BookCoverRecoveryCheckpoint.isSystemicBatchFailure(
              processed: processed.length,
              hardFailed: hardFailedCount,
              temporaryFailed: retryItems.length,
              consecutiveAllFailedBatches: consecutiveAllFailedBatches,
            );
        DateTime? pauseCooldown;
        if (systemicPause) {
          final now = DateTime.now();
          final hostCooldown = ApiCacheClient.nextAvailableAt(
            view.prefs,
            BookCatalog.coverRecoveryHosts,
            clock: () => now,
          );
          final backoffSeconds = const [
            60,
            120,
            300,
          ][_coverRetryAttempts.clamp(0, 2)];
          final backoffUntil = now.add(Duration(seconds: backoffSeconds));
          pauseCooldown =
              hostCooldown != null && hostCooldown.isAfter(backoffUntil)
              ? hostCooldown
              : backoffUntil;
        }
        late BookCoverRecoverySnapshot afterBatch;
        rebuild(() {
          for (final failedItem in retryItems) {
            // A former no-match card must not mislabel a new transient failure.
            if (!coverReviewQueue.hasChoices(failedItem.id)) {
              coverReviewQueue.remove(failedItem.id);
            }
          }
          final reviewedBooks = <MediaEntry>[];
          for (final review in reviews) {
            final current = items
                .where((item) => item.id == review.book.id)
                .firstOrNull;
            if (current != null &&
                _missingBookCover(current) &&
                review.matches(current)) {
              coverReviewQueue.add(review);
              reviewedBooks.add(current);
              if (review.options.length > 1) {
                ambiguousTotal++;
              } else {
                unrecognizedTotal++;
              }
            }
          }
          for (final book in changed) {
            coverReviewQueue.recordUpdated(book);
            updatedTotal++;
          }
          coverRecoveryCheckpoint.recordBatchOutcome(
            updated: changed,
            reviewed: reviewedBooks,
            temporaryFailures: retryItems,
            failureDiagnostics: temporaryReasons,
            systemicPause: systemicPause,
            cooldownUntil: pauseCooldown,
          );
          afterBatch = _coverRecoverySnapshot();
          final pendingIds = afterBatch.temporaryFailures
              .map((item) => item.id)
              .toSet();
          _coverFailureReasons.removeWhere((id, _) => !pendingIds.contains(id));
          for (final failedItem in retryItems) {
            _coverFailureReasons.remove(failedItem.id);
          }
          for (final entry in temporaryReasons.entries) {
            if (!pendingIds.contains(entry.key)) continue;
            _coverFailureReasons.remove(entry.key);
            while (_coverFailureReasons.length >= _coverFailureReasonLimit) {
              _coverFailureReasons.remove(_coverFailureReasons.keys.first);
            }
            _coverFailureReasons[entry.key] = entry.value;
          }
          failedTotal += retryItems.length;
          checkedTotal += processed.length;
          if (retryOnly) {
            coverRepairDone = checkedTotal;
            coverRepairTotal = queue.length;
          } else {
            coverRepairDone = afterBatch.attemptedCount;
            coverRepairTotal = afterBatch.total;
          }
        });
        if (!systemicPause) {
          final detail = afterBatch.formatOutcomeCounts();
          await _coverProgressNotification.updateProgress(
            done: coverRepairDone,
            total: coverRepairTotal,
            detail: detail.isEmpty
                ? null
                : '$coverRepairDone de $coverRepairTotal · $detail',
          );
        }
        if (systemicPause) {
          pausedBySystemic = true;
          break;
        }
        if (!stillCurrent()) break;
        if (offset + _coverBatchSize < queue.length && stillCurrent()) {
          await Future<void>.delayed(const Duration(milliseconds: 900));
        }
      } // batch loop
      // The three aggregated notices in Notifications are the result summary.
      // Transient failures remain pending and are retried with a bound.
      return (
        checked: checkedTotal,
        updated: updatedTotal,
        ambiguous: ambiguousTotal,
        unrecognized: unrecognizedTotal,
        failed: failedTotal,
      );
    } finally {
      client.close();
      final aborted =
          storageFailed ||
          cancelCoverRepair ||
          accountRevision != MiauCloud.localAccountRevision.value ||
          (!isAndroidNative && !_coverForeground);
      final finalSnapshot = _coverRecoverySnapshot();
      await _coverProgressNotification.finish(
        updated: pausedBySystemic ? finalSnapshot.updatedCount : updatedTotal,
        ambiguous: pausedBySystemic
            ? finalSnapshot.ambiguousCount
            : ambiguousTotal,
        unrecognized: pausedBySystemic
            ? finalSnapshot.unrecognizedCount
            : unrecognizedTotal,
        failed: pausedBySystemic
            ? finalSnapshot.temporaryFailureCount
            : failedTotal,
        notConsulted: pausedBySystemic ? finalSnapshot.notConsultedCount : 0,
        paused: pausedBySystemic,
        canceled: aborted && !pausedBySystemic,
      );
      if (mounted) {
        rebuild(() {
          repairingBookCovers = false;
          _coverRepairRetryingOnly = false;
        });
        _scheduleCoverResume();
      }
    }
  }

  Future<void> _refreshGalleryCoverPresence() async {
    if (!mounted) return;
    final scope = MiauCloud.localAccountRevision.value;
    // A temporarily unavailable local gallery must not stall public catalog
    // lookup. Local bytes remain separate and take priority even if this probe
    // completes later; the next reconciliation can refresh the queue.
    final present = await GalleryBookCovers.refresh([
      for (final item in items)
        if (item.kind == MediaKind.book && !item.isFanfic) item.id,
    ]).timeout(const Duration(seconds: 2), onTimeout: () => null);
    if (!mounted ||
        scope != MiauCloud.localAccountRevision.value ||
        present == null) {
      return;
    }
    coverReviewQueue.reconcileLocalCovers(present, items);
    coverRecoveryCheckpoint.reconcile(
      items,
      isMissingCover: _missingBookCover,
      queue: coverReviewQueue,
    );
    rebuild(() {});
  }

  Future<bool> _openReviewedBook(BookCoverReview review) async {
    if (!mounted ||
        savingProgress ||
        !coverReviewQueue.containsReview(review)) {
      return false;
    }
    final current = items
        .where((item) => item.id == review.book.id)
        .firstOrNull;
    if (current == null || !review.matches(current)) {
      coverReviewQueue.remove(review.book.id);
      return false;
    }
    final scope = MiauCloud.localAccountRevision.value;
    final previousPoster = current.poster;
    final previousLocal = await GalleryBookCovers.hasStored(current.id);
    if (!mounted ||
        scope != MiauCloud.localAccountRevision.value ||
        !coverReviewQueue.containsReview(review)) {
      return false;
    }
    if (previousPoster.isNotEmpty || previousLocal) {
      coverReviewQueue.recordUpdated(current, local: previousLocal);
      coverRecoveryCheckpoint.recordUpdated(current);
      return false;
    }
    await edit(current);
    if (!mounted || scope != MiauCloud.localAccountRevision.value) return false;
    final now = items.where((item) => item.id == current.id).firstOrNull;
    if (now == null || !review.matches(now)) {
      if (coverReviewQueue.containsReview(review)) {
        coverReviewQueue.remove(review.book.id);
      }
      return false;
    }
    final hasLocal = await GalleryBookCovers.hasStored(now.id);
    if (!mounted || scope != MiauCloud.localAccountRevision.value) return false;
    if (hasLocal && !previousLocal) {
      if (coverReviewQueue.containsReview(review)) {
        coverReviewQueue.recordUpdated(now, local: true);
        coverRecoveryCheckpoint.recordUpdated(now);
      }
      return coverReviewQueue.isLocalUpdated(now.id);
    }
    if (!coverReviewQueue.containsReview(review) ||
        now.poster.isEmpty ||
        now.poster == previousPoster) {
      return false;
    }
    coverReviewQueue.recordUpdated(now);
    coverRecoveryCheckpoint.recordUpdated(now);
    return true;
  }

  Future<bool> _pickReviewedBookCover(
    BuildContext origin,
    BookCoverReview review,
  ) async {
    final scope = MiauCloud.localAccountRevision.value;
    MediaEntry? live() =>
        items.where((item) => item.id == review.book.id).firstOrNull;
    bool active() {
      final item = live();
      return mounted &&
          origin.mounted &&
          scope == MiauCloud.localAccountRevision.value &&
          !savingProgress &&
          coverReviewQueue.containsReview(review) &&
          item != null &&
          review.matches(item) &&
          item.poster.isEmpty &&
          item.kind == MediaKind.book &&
          !item.isFanfic;
    }

    if (!active()) return false;
    final existing = await GalleryBookCovers.hasStored(review.book.id);
    if (!origin.mounted || !active()) return false;
    if (existing) {
      final current = live()!;
      coverReviewQueue.recordUpdated(current, local: true);
      coverRecoveryCheckpoint.recordUpdated(current);
      return false;
    }
    final saved = await GalleryBookCovers.edit(
      origin,
      review.book.id,
      stillCurrent: active,
    );
    if (!saved || !mounted || scope != MiauCloud.localAccountRevision.value) {
      return false;
    }
    final now = live();
    if (now == null || !review.matches(now)) return false;
    if (coverReviewQueue.containsReview(review)) {
      coverReviewQueue.recordUpdated(now, local: true);
      coverRecoveryCheckpoint.recordUpdated(now);
    }
    return coverReviewQueue.isLocalUpdated(now.id);
  }

  // The review screen can search the catalog directly without opening the
  // full work editor. Only chosen cover/synopsis fields are written.
  Future<bool> _searchReviewedBookMetadata(
    BuildContext origin,
    BookCoverReview review,
  ) async {
    if (!origin.mounted ||
        !mounted ||
        savingProgress ||
        !coverReviewQueue.containsReview(review)) {
      return false;
    }
    final scope = MiauCloud.localAccountRevision.value;
    final current = items
        .where((item) => item.id == review.book.id)
        .firstOrNull;
    if (current == null ||
        !review.matches(current) ||
        !_missingBookCover(current)) {
      return false;
    }
    final candidate = await showDialog<MediaEntry>(
      context: origin,
      builder: (dialogContext) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 620,
          height: MediaQuery.sizeOf(dialogContext).height * .82,
          child: CatalogScreen(
            embedded: true,
            kind: MediaKind.book,
            query: current.title,
            matchMode: true,
            existingWork: current,
            mismatchReason: (work) => catalogMatchMismatchReason(
              current,
              work,
              coverOrSynopsisOnly: true,
            ),
            alreadySaved: (_) => false,
          ),
        ),
      ),
    );
    if (!origin.mounted ||
        !mounted ||
        scope != MiauCloud.localAccountRevision.value ||
        candidate == null ||
        catalogMatchMismatchReason(
              current,
              candidate,
              coverOrSynopsisOnly: true,
            ) !=
            null) {
      return false;
    }
    return _applyReviewedBookMetadata(origin, review, candidate);
  }

  Future<bool> _applyReviewedBookMetadata(
    BuildContext origin,
    BookCoverReview review,
    MediaEntry candidate,
  ) async {
    final scope = MiauCloud.localAccountRevision.value;
    MediaEntry? current() =>
        items.where((item) => item.id == review.book.id).firstOrNull;
    bool active() {
      final live = current();
      return mounted &&
          origin.mounted &&
          scope == MiauCloud.localAccountRevision.value &&
          !savingProgress &&
          coverReviewQueue.containsReview(review) &&
          live != null &&
          review.matches(live) &&
          _missingBookCover(live);
    }

    void feedback(String message) {
      if (origin.mounted) {
        ScaffoldMessenger.of(origin)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }

    if (!active()) return false;
    if (await GalleryBookCovers.hasStored(review.book.id)) return false;
    if (!origin.mounted || !active()) return false;
    final original = current()!;
    final url = Uri.tryParse(candidate.poster);
    final cover =
        url != null &&
        url.scheme == 'https' &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty &&
        candidate.poster != original.poster;
    final summaryText = cleanCatalogSynopsis(candidate.synopsis);
    final summary =
        summaryText.isNotEmpty &&
        summaryText != cleanCatalogSynopsis(original.synopsis);
    if (!cover && !summary) {
      feedback('A fonte não trouxe uma capa ou sinopse diferente.');
      return false;
    }
    final selection = await showDialog<({bool cover, bool summary})>(
      context: origin,
      builder: (_) => BookMetadataUpdateDialog(
        candidate: candidate,
        coverAvailable: cover,
        summaryAvailable: summary,
        initialCover: cover,
        initialSummary: summary && original.synopsis.trim().isEmpty,
      ),
    );
    if (!origin.mounted || selection == null || !active()) return false;
    if (await GalleryBookCovers.hasStored(review.book.id)) return false;
    if (!origin.mounted ||
        !active() ||
        current()!.synopsis != original.synopsis ||
        current()!.poster != original.poster) {
      feedback('O livro mudou. Tente novamente.');
      return false;
    }
    final next = items
        .map(
          (item) => item.id == original.id
              ? MediaEntry.fromJson({
                  ...item.toJson(),
                  if (selection.cover) 'poster': candidate.poster,
                  if (selection.summary) 'synopsis': summaryText,
                })
              : item,
        )
        .toList();
    final saved = await _saveRepairedBookCovers(next);
    if (!saved || !mounted || scope != MiauCloud.localAccountRevision.value) {
      feedback('Não foi possível salvar as alterações.');
      return false;
    }
    final updated = current();
    if (updated == null || !review.matches(updated)) return false;
    if (selection.cover &&
        updated.poster == candidate.poster &&
        coverReviewQueue.containsReview(review)) {
      coverReviewQueue.recordUpdated(updated);
      coverRecoveryCheckpoint.recordUpdated(updated);
      return true;
    }
    // Saving just a synopsis must not mark a missing cover as resolved or
    // advance the sequence. The user can keep reviewing the same book.
    feedback('Sinopse atualizada. A capa continua pendente.');
    return false;
  }

  Future<bool> _chooseReviewedBookCover(
    BookCoverReview review,
    BookEdition? edition,
  ) async {
    if (!mounted ||
        savingProgress ||
        !coverReviewQueue.containsReview(review)) {
      return false;
    }
    if (edition == null) {
      coverRecoveryCheckpoint.recordIgnored(review.book);
      coverReviewQueue.remove(review.book.id);
      return true;
    }
    if (!review.options.contains(edition) ||
        !BookCatalog.isTrustedRecoveryCover(edition.coverUrl)) {
      return false;
    }
    // Reuse public descriptions already returned by the bulk lookup; no
    // extra API request is needed to preview and choose both fields.
    if (cleanCatalogSynopsis(edition.description).isNotEmpty) {
      return _applyReviewedBookMetadata(
        context,
        review,
        MediaEntry(
          id: edition.id,
          title: edition.title,
          kind: MediaKind.book,
          poster: edition.coverUrl,
          synopsis: edition.description,
        ),
      );
    }
    final current = items
        .where((item) => item.id == review.book.id)
        .firstOrNull;
    if (current == null || !review.matches(current)) {
      coverReviewQueue.remove(review.book.id);
      return false;
    }
    final ownerRevision = MiauCloud.localAccountRevision.value;
    final local = await GalleryBookCovers.hasStored(current.id);
    if (!mounted ||
        ownerRevision != MiauCloud.localAccountRevision.value ||
        !coverReviewQueue.containsReview(review) ||
        savingProgress) {
      return false;
    }
    final live = items.where((item) => item.id == current.id).firstOrNull;
    if (live == null || !review.matches(live)) return false;
    if (local) {
      coverReviewQueue.recordUpdated(live, local: true);
      coverRecoveryCheckpoint.recordUpdated(live);
      return false;
    }
    if (!_missingBookCover(live)) {
      coverReviewQueue.remove(review.book.id);
      return false;
    }
    final next = items
        .map(
          (item) => item.id == current.id
              ? MediaEntry.fromJson({
                  ...item.toJson(),
                  'poster': edition.coverUrl,
                })
              : item,
        )
        .toList();
    final revision = MiauCloud.localAccountRevision.value;
    final saved = await _saveRepairedBookCovers(next);
    if (saved && mounted && revision == MiauCloud.localAccountRevision.value) {
      final updated = items
          .where((item) => item.id == review.book.id)
          .firstOrNull;
      if (updated != null) {
        coverReviewQueue.recordUpdated(updated);
        coverRecoveryCheckpoint.recordUpdated(updated);
      }
      return true;
    }
    return false;
  }

  Future<bool> _saveRepairedBookCovers(List<MediaEntry> next) async {
    if (savingProgress || !mounted) return false;
    final scope = MiauCloud.localAccountRevision.value;
    rebuild(() => savingProgress = true);
    try {
      final saved = await repository.save(next);
      if (scope != MiauCloud.localAccountRevision.value) return false;
      if (saved && mounted) {
        rebuild(() {
          items
            ..clear()
            ..addAll(next);
        });
        scheduleCloudBackup();
      }
      return saved;
    } finally {
      if (mounted) rebuild(() => savingProgress = false);
    }
  }

  Future<bool> restoreAccountLibrary(List<MediaEntry> next) async {
    if (savingProgress || !mounted) return false;
    final ok = await saveSteamLibrary(
      next,
      assignIncarnations: false,
      replaceLocalMedia: true,
    );
    if (ok && mounted) {
      await calendar.schedule(items);
      refreshCalendar(force: true);
    }
    return ok;
  }

  Future<void> _openSocialNotificationPreferences(BuildContext context) async {
    final client = http.Client();
    String? user;
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      user = cloud.userId;
    } catch (_) {
      // Local notification preferences remain available without an account.
    } finally {
      client.close();
    }
    if (!context.mounted || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SocialNotificationsPage(
          user: user,
          settingsOnly: true,
          badgeCache: _socialBadgeCache,
          onOpen: (entry) => edit(entry),
        ),
      ),
    );
  }

  List<Widget> contextualSettings(BuildContext context, int page) {
    final prefs = view.prefs;
    // Reuse the original settings widgets and callbacks rather than mounting
    // a second complete settings panel. Only selected children are displayed.
    List<Widget> section(String key) {
      for (final card in settingsSections(context).whereType<Card>()) {
        final child = card.child;
        if (child is ExpansionTile &&
            child.key == PageStorageKey<String>(key)) {
          return child.children;
        }
      }
      return const [];
    }

    Widget ordering(MediaKind kind, {bool wishlist = false}) {
      final game = kind == MediaKind.game;
      final value = wishlist
          ? readWishlistOrder(prefs, game)
          : readHomeOrder(prefs, kind);
      return ListTile(
        title: Text(
          wishlist
              ? (game
                    ? 'Quero jogar'
                    : kind == MediaKind.book
                    ? 'Quero ler'
                    : 'Quero assistir')
              : kinds[kind.index],
        ),
        subtitle: Text(
          wishlist && value == HomeOrder.original
              ? 'Ordem de inclusão'
              : homeOrderLabel(value, kind),
        ),
        trailing: HomeSectionOrderButton(
          kind: kind,
          wishlist: wishlist,
          value: value,
          onChanged: (order) async {
            final key = wishlist ? wishlistOrderKey(game) : homeOrderKey(kind);
            if (await prefs.setString(key, order.name) && mounted) {
              rebuild(() => resetCategoryPreviews(page));
            }
          },
        ),
      );
    }

    if (page == 0) {
      return [
        const _SettingsHeading('Notificações e lembretes'),
        ...section('settings-notifications'),
        const _SettingsHeading('Categorias no Início'),
        _HomeCategorySettings(
          key: const ValueKey('home-category-settings'),
          saved: readHomeCategoryLayout(prefs),
          names: {for (final kind in MediaKind.values) kind: kinds[kind.index]},
          onSave: (layout) async {
            if (!await saveHomeCategoryLayout(prefs, layout) || !mounted) {
              return false;
            }
            rebuild(() {
              filtersFor(0).removeAll(layout.hidden);
              resetCategoryPreviews(0);
            });
            return true;
          },
        ),
        const _SettingsHeading('Ordenação dentro das categorias'),
        for (final kind in MediaKind.values) ordering(kind),
        const _SettingsHeading('Experiência'),
        ...section('settings-experience'),
      ];
    }
    if (page == 1) {
      return [
        const _SettingsHeading('Catálogo e disponibilidade'),
        ...section('settings-catalog').where(
          (tile) =>
              tile is! KoSyncSettingsTile &&
              tile is! PersonalBookCatalogSettings &&
              tile.key != const ValueKey('profile-book-cover-repair') &&
              tile.key != const ValueKey('settings-review-metadata'),
        ),
        const _SettingsHeading('Livros'),
        GutenbergCatalogControl(onChanged: () => rebuild(() {})),
        PersonalBookCatalogSettings(
          prefs: prefs,
          onChanged: scheduleCloudBackup,
        ),
        const _SettingsHeading('Busca e recomendações'),
        SwitchListTile(
          title: const Text('Ocultar OVAs e especiais'),
          value: prefs.getBool('discover_hide_specials') ?? false,
          onChanged: (value) async {
            await prefs.setBool('discover_hide_specials', value);
            if (mounted) rebuild(() {});
          },
        ),
        FutureBuilder<SearchIntentStore?>(
          future: currentSearchIntentStore(),
          builder: (context, snapshot) {
            final store = snapshot.data;
            if (store == null) {
              return const ListTile(
                title: Text('Personalização da busca'),
                subtitle: Text(
                  'Disponível quando as preferências locais forem carregadas.',
                ),
              );
            }
            return Column(
              children: [
                SwitchListTile(
                  title: const Text('Busca adaptativa'),
                  subtitle: const Text(
                    'Aprende com os resultados que você abre.',
                  ),
                  value: store.enabled,
                  onChanged: (value) async {
                    await store.setEnabled(value);
                    if (mounted) rebuild(() {});
                  },
                ),
                SwitchListTile(
                  title: const Text('Aprendizado personalizado'),
                  subtitle: const Text(
                    'Usa suas avaliações e preferências localmente.',
                  ),
                  value:
                      prefs.getBool(
                        'discover_adaptive_recommendations:${store.scope}',
                      ) ??
                      prefs.getBool('discover_adaptive_recommendations') ??
                      true,
                  onChanged: (value) async {
                    await prefs.setBool(
                      'discover_adaptive_recommendations:${store.scope}',
                      value,
                    );
                    if (mounted) rebuild(() {});
                  },
                ),
                ListTile(
                  title: const Text('Redefinir aprendizado da busca'),
                  onTap: () async {
                    await store.reset();
                    if (mounted) rebuild(() {});
                  },
                ),
              ],
            );
          },
        ),
      ];
    }
    if (page == 2) {
      return [
        const _SettingsHeading('Ordenação da Lista'),
        ordering(MediaKind.series, wishlist: true),
        ordering(MediaKind.game, wishlist: true),
        const _SettingsHeading('Disponibilidade e biblioteca'),
        AvailabilityCountryTile(prefs: prefs),
        StreamingPreferencesTile(prefs: prefs),
        ...section('settings-catalog').where(
          (tile) => tile.key == const ValueKey('settings-review-metadata'),
        ),
      ];
    }
    return [
      const _SettingsHeading('Visualização do Diário'),
      ListTile(
        title: const Text('Seção padrão'),
        subtitle: const Text('Ao abrir o aplicativo'),
        trailing: DropdownButton<String>(
          value:
              const {
                'history',
                'active',
                'completed',
                'planned',
                'paused',
                'dropped',
                'favorites',
                'notGame',
              }.contains(prefs.getString('diary_default_mode_v1'))
              ? prefs.getString('diary_default_mode_v1')
              : 'history',
          items: const [
            DropdownMenuItem(value: 'history', child: Text('Histórico')),
            DropdownMenuItem(value: 'active', child: Text('Em progresso')),
            DropdownMenuItem(value: 'completed', child: Text('Concluído')),
            DropdownMenuItem(value: 'planned', child: Text('Quero começar')),
            DropdownMenuItem(value: 'paused', child: Text('Pausado')),
            DropdownMenuItem(value: 'dropped', child: Text('Abandonado')),
            DropdownMenuItem(value: 'favorites', child: Text('Favoritos')),
            DropdownMenuItem(value: 'notGame', child: Text('Não é um jogo')),
          ],
          onChanged: (value) async {
            if (value == null) return;
            await prefs.setString('diary_default_mode_v1', value);
            if (mounted) {
              rebuild(() {
                diaryMode = value;
                resetCategoryPreviews(3);
              });
            }
          },
        ),
      ),
      ListTile(
        title: const Text('Período padrão do histórico'),
        trailing: DropdownButton<String>(
          value: prefs.getString('diary_default_period_v1') ?? 'all',
          items: const [
            DropdownMenuItem(value: 'all', child: Text('Todo o histórico')),
            DropdownMenuItem(value: 'week', child: Text('Últimos 7 dias')),
            DropdownMenuItem(value: 'month', child: Text('Este mês')),
            DropdownMenuItem(value: 'year', child: Text('Este ano')),
          ],
          onChanged: (value) async {
            if (value == null) return;
            await prefs.setString('diary_default_period_v1', value);
            if (mounted) {
              rebuild(() {
                diaryPeriod = value;
                resetCategoryPreviews(3);
              });
            }
          },
        ),
      ),
      const _SettingsHeading('Experiência'),
      ...section('settings-experience').where(
        (tile) =>
            tile is SwitchListTile &&
            tile.title is Text &&
            (tile.title as Text).data == 'Feedback tátil',
      ),
    ];
  }

  List<Widget> settingsSections(BuildContext context) => [
    const _SettingsHeading('Conta e privacidade'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-account'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.cloud_outlined),
        title: const Text('Conta Miau'),
        subtitle: const Text('Entrada, sessão e backup na nuvem'),
        children: [
          CloudBackupPanel(
            entries: items,
            resetLocal: resetAccountLibrary,
            onSignedOut: view.onAccountReset,
            onConnected: () {
              unawaited(initializeSocialSync());
              if (cloudAutomaticEnabled(view.prefs)) {
                scheduleCloudBackup(delay: Duration.zero);
                startCloudRevisionPolling();
              }
            },
            onSyncNow: syncCloudNow,
            restore: restoreAccountLibrary,
          ),
        ],
      ),
    ),
    Card(
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.privacy_tip_outlined),
        title: const Text('Privacidade social'),
        subtitle: const Text('Perfil, compartilhamento e sincronização'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => SocialProfilePage(
              privacyOnly: true,
              onSocialChanged: scheduleSocialSync,
              onSyncLibrary: syncSocialLibraryNow,
            ),
          ),
        ),
      ),
    ),
    const _SettingsHeading('Aparência e uso'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-appearance'),
        maintainState: true,
        dense: true,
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
                  const Text('Estilo de cores'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final palette in MiauPalette.values)
                        ChoiceChip(
                          avatar: CircleAvatar(
                            backgroundColor: Color(palette.seed),
                            radius: 9,
                          ),
                          label: Text(palette.label),
                          selected: view.palette == palette,
                          onSelected: (_) =>
                              view.onPaletteChanged?.call(palette),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text('Modo de exibição'),
                  const SizedBox(height: 6),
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
        ],
      ),
    ),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-experience'),
        dense: true,
        leading: const Icon(Icons.visibility_off_outlined),
        title: const Text('Experiência de uso'),
        subtitle: const Text('Antisspoiler e feedback tátil'),
        children: [
          SwitchListTile(
            title: const Text('Modo antisspoiler'),
            subtitle: const Text(
              'Oculta títulos, imagens e sinopses de episódios não assistidos.',
            ),
            value: view.prefs.getBool(spoilerProtectionKey) ?? false,
            onChanged: (value) async {
              await view.prefs.setBool(spoilerProtectionKey, value);
              rebuild(() {});
            },
          ),
          SwitchListTile(
            title: const Text('Feedback tátil'),
            subtitle: const Text(
              'Vibração sutil ao registrar progresso e avaliações.',
            ),
            value: view.prefs.getBool(hapticFeedbackKey) ?? true,
            onChanged: (value) async {
              await view.prefs.setBool(hapticFeedbackKey, value);
              rebuild(() {});
            },
          ),
        ],
      ),
    ),
    const _SettingsHeading('Notificações e widgets'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-notifications'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.widgets_outlined),
        title: const Text('Alertas e lembretes'),
        subtitle: Text(
          isAndroidNative
              ? 'Comunidade, lembretes por obra e widgets'
              : 'Comunidade e lembretes por obra',
        ),
        children: [
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Notificações da comunidade e premiações'),
            subtitle: const Text(
              'Seguidores, curtidas, resumo semanal e avisos',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _openSocialNotificationPreferences(context),
          ),
          if (isWebRuntime)
            WebPushTile(
              onEnabled: () async {
                await syncWorkReminders(items, view.prefs);
                await calendar.schedule(items);
              },
            ),
          if (isAndroidNative)
            HomeWidgetSettings(
              prefs: view.prefs,
              onChanged: () =>
                  publishHomeWidgets(items, calendar.releases, view.prefs),
            ),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: const Text('Lembretes por obra'),
            subtitle: Text(
              '${items.where((item) => item.reminder != null).length} configurados',
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => WorkRemindersPage(
                  entries: items,
                  onOpen: (entry) => edit(entry),
                ),
              ),
            ),
          ),
          if (!isWebRuntime)
            AndroidServicesPanel(
              prefs: view.prefs,
              active: false,
              showUpdates: false,
              onNotificationsChanged: () async {
                await syncWorkReminders(items, view.prefs);
                await calendar.schedule(items);
                calendarChanged();
              },
            ),
        ],
      ),
    ),
    const _SettingsHeading('Catálogo e integrações'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-catalog'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.live_tv_rounded),
        title: const Text('Catálogo e disponibilidade'),
        subtitle: const Text('Fontes dos livros, KOSync, região e streaming'),
        children: [
          AvailabilityCountryTile(prefs: view.prefs),
          StreamingPreferencesTile(prefs: view.prefs),
          PersonalBookCatalogSettings(
            prefs: view.prefs,
            onChanged: scheduleCloudBackup,
          ),
          if (items.any(_missingBookCover))
            KeyedSubtree(
              key: const ValueKey('profile-book-cover-repair'),
              child: _bookCoverRepairTile(context),
            ),
          if (coverReviewQueue.updated.isNotEmpty)
            ListTile(
              key: const ValueKey('settings-cover-updated'),
              leading: const Icon(Icons.check_circle_outline_rounded),
              title: const Text('Capas atualizadas'),
              subtitle: Text(
                '${coverReviewQueue.updated.length} ${coverReviewQueue.updated.length == 1 ? 'livro' : 'livros'}',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () =>
                  _openCoverReviewListFromSettings(context, updated: true),
            ),
          if (coverReviewQueue.unrecognized.isNotEmpty)
            ListTile(
              key: const ValueKey('settings-cover-unrecognized'),
              leading: const Icon(Icons.image_not_supported_outlined),
              title: const Text('Capas sem reconhecimento'),
              subtitle: Text(
                '${coverReviewQueue.unrecognized.length} ${coverReviewQueue.unrecognized.length == 1 ? 'livro' : 'livros'}',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _openCoverReviewListFromSettings(
                context,
                updated: false,
                unrecognized: true,
              ),
            ),
          if (coverReviewQueue.ambiguous.isNotEmpty)
            ListTile(
              key: const ValueKey('settings-cover-ambiguous'),
              leading: const Icon(Icons.image_search_rounded),
              title: const Text('Capas para revisar'),
              subtitle: Text(
                '${coverReviewQueue.ambiguous.length} ${coverReviewQueue.ambiguous.length == 1 ? 'livro' : 'livros'}',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () =>
                  _openCoverReviewListFromSettings(context, updated: false),
            ),
          KoSyncSettingsTile(
            key: ValueKey(view.prefs.getString(cloudLocalOwnerKey) ?? 'device'),
            scope: view.prefs.getString(cloudLocalOwnerKey) ?? 'device',
          ),
          ListTile(
            key: const ValueKey('settings-review-metadata'),
            leading: const Icon(Icons.image_search_outlined),
            title: const Text('Revisar capas e sinopses'),
            subtitle: const Text(
              'Abra uma obra para escolher a capa ou sinopse',
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _MetadataReviewPage(
                  entries: () => List.of(items),
                  onOpen: (entry) => edit(entry),
                ),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.visibility_off_outlined),
            title: const Text('Obras ocultas no Descobrir'),
            subtitle: const Text('Gerenciar obras bloqueadas'),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => HiddenDiscoverPage(
                  prefs: view.prefs,
                  onChanged: scheduleCloudBackup,
                ),
              ),
            ),
          ),
          if (webAccountEnabled)
            const CatalogSettings()
          else
            const ListTile(
              title: Text('Catálogo Miau'),
              subtitle: Text(
                'Use o catálogo compartilhado na prévia web. Chaves pessoais serão liberadas com a Conta Miau.',
              ),
            ),
        ],
      ),
    ),
    if (webAccountEnabled)
      Card(
        child: ExpansionTile(
          key: const PageStorageKey<String>('settings-games'),
          maintainState: true,
          dense: true,
          leading: const Icon(Icons.sports_esports_outlined),
          title: const Text('Integrações de jogos'),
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
            ListTile(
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
            ListTile(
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
          ],
        ),
      ),
    const _SettingsHeading('Viagens'),
    Card(
      child: ListTile(
        leading: const Icon(Icons.luggage_outlined),
        title: const Text('Colar do Miau Viagens'),
        subtitle: const Text(
          'Conferir uma obra para ler ou assistir na viagem',
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: savingProgress || cloudOperationBusy || _openingEntry
            ? null
            : () => _receiveTravelMedia(context),
      ),
    ),
    const _SettingsHeading('Dados e manutenção'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-local-data'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.folder_open_outlined),
        title: const Text('Importar e exportar'),
        subtitle: const Text('Arquivos de backup, CSV e outros serviços'),
        children: [
          BackupPanel(
            entries: items,
            restore: restoreAccountLibrary,
            showCloud: false,
          ),
        ],
      ),
    ),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-about'),
        maintainState: true,
        dense: true,
        leading: const Icon(Icons.info_outline),
        title: const Text('Aplicativo e armazenamento'),
        subtitle: const Text('Instalação, recarga e cache'),
        children: [
          if (!isWebRuntime)
            AndroidServicesPanel(
              prefs: view.prefs,
              active: false,
              showNotifications: false,
            ),
          if (isWebRuntime)
            ListTile(
              leading: const Icon(Icons.install_mobile_outlined),
              title: const Text('Instalar Miauboxd'),
              subtitle: const Text(
                'Usar como aplicativo no celular ou computador',
              ),
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Instalar Miauboxd'),
                  content: const Text(
                    'iPhone/iPad: abra no Safari, toque em Compartilhar e em Adicionar à Tela de Início.\n\n'
                    'Android: abra no Chrome e use Instalar app ou Adicionar à tela inicial.\n\n'
                    'Computador: use o ícone de instalação na barra de endereço ou a opção de instalar site como aplicativo, quando disponível.\n\n'
                    'Você também pode continuar usando normalmente no navegador.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Fechar'),
                    ),
                  ],
                ),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.help_outline_rounded),
            title: const Text('Ver tutorial novamente'),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (context) => MiauOnboarding(
                  prefs: view.prefs,
                  entries: items,
                  onFinished: () => Navigator.pop(context),
                ),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('Recarregar aplicativo'),
            subtitle: const Text('Atualiza as telas sem apagar seus dados'),
            onTap: savingProgress || syncingSteam || syncingPlayStation
                ? null
                : reloadApp,
          ),
          CacheCleanupActions(
            clearEpisodes: () async {
              await EpisodeCache.clear(view.prefs);
            },
            clearCovers: () async {
              await CoverImageCache.clearAll();
            },
          ),
        ],
      ),
    ),
    const _SettingsHeading('Sobre'),
    Card(
      child: ExpansionTile(
        key: const PageStorageKey<String>('settings-credits'),
        dense: true,
        leading: const Icon(Icons.info_outline),
        title: const Text('Sobre o Miauboxd'),
        subtitle: const Text('Versão, licenças e Miau Dev'),
        children: [
          ListTile(
            leading: Image.asset('assets/icon.png', cacheWidth: 320, width: 40),
            title: const Text('Versão do aplicativo'),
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
          ListTile(
            leading: const Icon(Icons.gavel_rounded),
            title: const Text('Licenças de código aberto'),
            subtitle: const Text('Bibliotecas e componentes utilizados'),
            onTap: () =>
                showLicensePage(context: context, applicationName: 'Miauboxd'),
          ),
          ListTile(
            title: const Text('Ícones por Flaticon'),
            subtitle: const Text('UIcons Regular Rounded'),
            onTap: () => launchUrl(
              Uri.https('www.flaticon.com', '/uicons'),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ],
      ),
    ),
  ];
}

class CacheCleanupActions extends StatefulWidget {
  const CacheCleanupActions({
    super.key,
    required this.clearEpisodes,
    required this.clearCovers,
  });
  final Future<void> Function() clearEpisodes;
  final Future<void> Function() clearCovers;

  @override
  State<CacheCleanupActions> createState() => _CacheCleanupActionsState();
}

class _CacheCleanupActionsState extends State<CacheCleanupActions> {
  String? _active;
  String? _failed;
  bool _confirming = false;

  Future<void> _clear(
    String name,
    String explanation,
    Future<void> Function() action,
  ) async {
    if (_active != null || _confirming) return;
    _confirming = true;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Limpar cache de $name?'),
          content: Text(explanation),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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
      if (!mounted || confirmed != true) return;
      setState(() {
        _active = name;
        _failed = null;
      });
      try {
        await action();
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Cache de $name limpo.')));
      } catch (_) {
        if (!mounted) return;
        _failed = name;
      }
    } finally {
      _confirming = false;
      if (mounted && _active != null) setState(() => _active = null);
    }
  }

  Widget _tile(
    IconData icon,
    String name,
    String description,
    String explanation,
    Future<void> Function() action,
  ) => ListTile(
    leading: _active == name
        ? const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(icon),
    title: Text(
      _active == name ? 'Limpando cache de $name…' : 'Limpar cache de $name',
    ),
    subtitle: _failed == name
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Não foi possível limpar o cache de $name.'),
              TextButton(
                onPressed: () => _clear(name, explanation, action),
                child: const Text('Tentar novamente'),
              ),
            ],
          )
        : Text(description),
    onTap: _active == null ? () => _clear(name, explanation, action) : null,
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _tile(
        Icons.cleaning_services_outlined,
        'episódios',
        'Preserva favoritos, avaliações e histórico',
        'Os detalhes serão consultados novamente quando necessário. Seus registros serão preservados.',
        widget.clearEpisodes,
      ),
      _tile(
        Icons.photo_library_outlined,
        'capas',
        'Remove miniaturas e capas em alta resolução temporárias sem apagar sua biblioteca',
        'As capas serão baixadas novamente quando aparecerem na tela. Sua biblioteca e suas capas salvas da galeria serão preservadas.',
        widget.clearCovers,
      ),
    ],
  );
}

/// Reviews local records only. Each provider lookup requires a deliberate
/// choice in the details dialog, never a background sweep of the library.
class _MetadataReviewPage extends StatefulWidget {
  const _MetadataReviewPage({required this.entries, required this.onOpen});
  final List<MediaEntry> Function() entries;
  final Future<void> Function(MediaEntry) onOpen;

  @override
  State<_MetadataReviewPage> createState() => _MetadataReviewPageState();
}

class _MetadataReviewPageState extends State<_MetadataReviewPage> {
  int limit = 10;

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries().where(missingWorkMetadata).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Completar metadados')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('${entries.length} obras sem capa ou sinopse.'),
          const Text(
            'Abra uma obra e escolha a correspondência. Seus dados pessoais não serão substituídos.',
          ),
          if (entries.isEmpty)
            const ListTile(title: Text('Nenhuma obra incompleta.')),
          for (final entry in entries.take(limit))
            ListTile(
              key: ValueKey(entry.id),
              leading: MediaPoster(url: entry.poster, kind: entry.kind),
              title: Text(entry.title),
              subtitle: Text(
                [
                  if (!validCatalogPoster(entry.poster)) 'Sem capa',
                  if (entry.synopsis.trim().isEmpty) 'Sem sinopse',
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await widget.onOpen(entry);
                if (mounted) setState(() {});
              },
            ),
          if (entries.length > limit)
            TextButton(
              onPressed: () => setState(() => limit += 10),
              child: const Text('Ver mais 10 obras'),
            ),
        ],
      ),
    );
  }
}

class _HomeCategorySettings extends StatefulWidget {
  const _HomeCategorySettings({
    super.key,
    required this.saved,
    required this.names,
    required this.onSave,
  });

  final HomeCategoryLayout saved;
  final Map<MediaKind, String> names;
  final Future<bool> Function(HomeCategoryLayout) onSave;

  @override
  State<_HomeCategorySettings> createState() => _HomeCategorySettingsState();
}

class _HomeCategorySettingsState extends State<_HomeCategorySettings> {
  late HomeCategoryLayout draft = widget.saved;
  bool saving = false;

  bool get changed =>
      draft.order.indexed.any(
        (pair) => pair.$2 != widget.saved.order[pair.$1],
      ) ||
      draft.hidden.length != widget.saved.hidden.length ||
      !draft.hidden.containsAll(widget.saved.hidden);

  @override
  void didUpdateWidget(covariant _HomeCategorySettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    final savedChanged =
        oldWidget.saved.order.indexed.any(
          (pair) => pair.$2 != widget.saved.order[pair.$1],
        ) ||
        oldWidget.saved.hidden.length != widget.saved.hidden.length ||
        !oldWidget.saved.hidden.containsAll(widget.saved.hidden);
    if (savedChanged) draft = widget.saved;
  }

  Future<void> _save() async {
    setState(() => saving = true);
    var ok = false;
    try {
      ok = await widget.onSave(draft);
    } catch (_) {
      // Keep the pending layout so the person can retry.
    }
    if (!mounted) return;
    setState(() => saving = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar as categorias.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact =
          constraints.maxWidth < 360 ||
          MediaQuery.textScalerOf(context).scale(1) >= 1.5;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text('A ordem e a visibilidade só mudam no Início.'),
          ),
          for (final (index, kind) in draft.order.indexed)
            Builder(
              builder: (_) {
                final arrows = Wrap(
                  spacing: MiauSpacing.buttonGap,
                  runSpacing: MiauSpacing.buttonGap,
                  children: [
                    IconButton(
                      tooltip: 'Subir ${widget.names[kind]}',
                      icon: const Icon(Icons.keyboard_arrow_up_rounded),
                      onPressed: saving || index == 0
                          ? null
                          : () => setState(() => draft = draft.move(kind, -1)),
                    ),
                    IconButton(
                      tooltip: 'Descer ${widget.names[kind]}',
                      icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      onPressed: saving || index == draft.order.length - 1
                          ? null
                          : () => setState(() => draft = draft.move(kind, 1)),
                    ),
                  ],
                );
                return ListTile(
                  key: ValueKey('home-category-${kind.name}'),
                  title: Text(widget.names[kind]!),
                  horizontalTitleGap: MiauSpacing.buttonGap,
                  leading: compact ? null : arrows,
                  subtitle: compact
                      ? Padding(
                          padding: const EdgeInsets.only(
                            top: MiauSpacing.buttonGap,
                          ),
                          child: arrows,
                        )
                      : null,
                  trailing: Tooltip(
                    message: 'Mostrar ${widget.names[kind]} no Início',
                    child: Switch(
                      value: !draft.hidden.contains(kind),
                      onChanged: saving
                          ? null
                          : (value) => setState(
                              () => draft = draft.setVisible(kind, value),
                            ),
                    ),
                  ),
                );
              },
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: MiauSpacing.buttonGap,
              runSpacing: MiauSpacing.buttonGap,
              alignment: WrapAlignment.end,
              children: [
                TextButton(
                  onPressed: saving || draft.isDefault
                      ? null
                      : () => setState(() => draft = HomeCategoryLayout()),
                  child: const Text('Restaurar padrão'),
                ),
                FilledButton(
                  onPressed: saving || !changed ? null : _save,
                  child: const Text('Salvar categorias'),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

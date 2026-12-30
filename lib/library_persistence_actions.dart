part of 'main.dart';

extension _LibraryPersistenceActions on _LibraryScreenState {
  Future<void> withdrawChangedPrivateReviews(
    List<MediaEntry> next,
    List<MediaEntry> previous,
  ) async {
    final keys = privateSocialReviewKeys(next);
    if (keys.isEmpty) return;
    String identity(Map<String, Object> key) =>
        '${key['kind']}:${key['catalog_id']}:${key['episode']}';
    final previousKeys = privateSocialReviewKeys(previous)
        .map(identity)
        .toSet();
    if (keys.every((key) => previousKeys.contains(identity(key)))) return;
    final snapshot = decodeLibrary(encodeLibrary(next));
    final prefs = view.prefs;
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      if (user == null) return;
      final owner = prefs.getString(cloudLocalOwnerKey);
      if (owner != null && owner != user) return;
      final key = SocialLibrary.privateWithdrawalPendingKey(user);
      await prefs.setBool(key, true);
      final allowed = await SocialLibrary(cloud)
          .withdrawPrivateReviews(snapshot, expectedUser: user, prefs: prefs);
      if (allowed &&
          SocialLocalVersion.read(prefs)?.digest ==
              SocialLocalVersion.fingerprint(snapshot)) {
        await prefs.remove(key);
      }
      if (!allowed && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Avaliação privada neste aparelho. A publicação online ainda precisa ser atualizada.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Privacidade salva neste aparelho. A retirada online depende de conexão e sincronização.',
            ),
          ),
        );
      }
    } finally {
      client.close();
    }
  }

  Future<void> initializeSocialSync() async {
    if (!mounted ||
        socialConsentChecking ||
        view.prefs.getBool(cloudResetPendingKey) == true) {
      return;
    }
    socialConsentChecking = true;
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      final user = cloud.userId;
      if (!mounted || user == null) return;
      final prefs = view.prefs;
      final owner = prefs.getString(cloudLocalOwnerKey);
      if (owner != user &&
          prefs.getString(SocialLibrary.autoOwnerKey) != user) {
        return;
      }
      if (socialConsentCheckedUser != user) {
        final profile = await SocialProfiles(cloud).read(expectedUser: user);
        if (!mounted) return;
        await cloud.requireAccount(expectedUser: user);
        await SocialLibrary.applyAutoConsent(
          prefs,
          user,
          profile,
          invalidate: false,
        );
        socialConsentCheckedUser = user;
      }
      if (mounted) {
        scheduleSocialSync();
        unawaited(AndroidSocialPush.syncDetailed(expectedUser: user));
      }
    } catch (_) {
      // Offline: keep previously authorized local state and retry on resume.
      if (mounted) scheduleSocialSync();
    } finally {
      client.close();
      socialConsentChecking = false;
    }
  }

  // A post is an explicit action. Flush an already authorized pending
  // projection only if the server has no matching work. Never auto-enable
  // sharing or force a stale snapshot over another device.
  Future<bool> syncCommunityWork(String user) async {
    final prefs = view.prefs;
    bool owned() {
      final owner = prefs.getString(cloudLocalOwnerKey);
      return prefs.getBool(cloudResetPendingKey) != true &&
          (owner == user ||
              (owner == null &&
                  prefs.getString(SocialLibrary.autoOwnerKey) == user));
    }

    // A post can race the 2s automatic sync. Wait locally for that same
    // operation instead of starting a second request or requiring another tap.
    // Poll for at most 5 seconds; the account and opt-out gates are checked
    // after every await, and there is no network request inside this loop.
    for (var checks = 0; ; checks++) {
      if (!mounted || !owned()) return false;
      final autoOwner = prefs.getString(SocialLibrary.autoOwnerKey);
      if (autoOwner != user && socialConsentCheckedUser == user) return false;
      if (!savingProgress && !socialSyncBusy && !cloudOperationBusy) {
        // The pending update may have completed while the missing-work query
        // was in flight. Permit that caller one verified lookup, not another
        // sync. Other callers simply continue with their existing reads.
        if (autoOwner == user &&
            !SocialLibrary.needsAutomaticSync(prefs, user)) {
          return true;
        }
        break;
      }
      if (checks == 50) {
        throw const CloudFailure(
          'A atualização ainda está em andamento. Sua publicação não foi enviada.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    socialSyncBusy = true;
    socialTimer?.cancel();
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.requireAccount(expectedUser: user);
      if (!mounted || !owned()) return false;
      if (prefs.getString(SocialLibrary.autoOwnerKey) != user) {
        if (socialConsentCheckedUser == user) return false;
        // Restore server-authorized consent only for the bound local account.
        final profile = await SocialProfiles(cloud).read(expectedUser: user);
        await cloud.requireAccount(expectedUser: user);
        if (!mounted || !owned()) return false;
        await SocialLibrary.applyAutoConsent(
          prefs,
          user,
          profile,
          invalidate: false,
        );
        socialConsentCheckedUser = user;
      }
      if (!mounted ||
          !owned() ||
          !SocialLibrary.needsAutomaticSync(prefs, user)) {
        return false;
      }
      return await SocialLibrary(cloud)
          .sync(List.of(items), expectedUser: user, prefs: prefs);
    } finally {
      client.close();
      socialSyncBusy = false;
      if (mounted) scheduleSocialSync();
    }
  }

  /// Explicit manual sync, sharing the same concurrency guard as auto sync.
  Future<bool> syncSocialLibraryNow(String user) async {
    if (!mounted || savingProgress || socialSyncBusy || cloudOperationBusy) {
      throw const CloudFailure(
        'A biblioteca está sendo atualizada. Tente novamente.',
      );
    }
    socialSyncBusy = true;
    socialTimer?.cancel();
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.requireAccount(expectedUser: user);
      if (!mounted) throw const CloudFailure('A biblioteca foi fechada.');
      return await SocialLibrary(cloud).sync(
        List.of(items),
        expectedUser: user,
        prefs: view.prefs,
        force: true,
      );
    } finally {
      client.close();
      socialSyncBusy = false;
      if (mounted) scheduleSocialSync();
    }
  }

  void scheduleSocialSync({bool retry = false}) {
    final owner = view.prefs.getString(SocialLibrary.autoOwnerKey);
    if (owner == null ||
        !mounted ||
        !SocialLibrary.needsAutomaticSync(view.prefs, owner)) {
      return;
    }
    socialTimer?.cancel();
    final delay = retry
        ? Duration(
            seconds: [
              60,
              120,
              240,
              480,
              600,
            ][socialFailures.clamp(0, 4).toInt()],
          )
        : const Duration(seconds: 2);
    socialTimer = Timer(delay, () async {
      if (!mounted || !SocialLibrary.needsAutomaticSync(view.prefs, owner)) {
        return;
      }
      if (savingProgress || socialSyncBusy || cloudOperationBusy) {
        scheduleSocialSync();
        return;
      }
      socialSyncBusy = true;
      var failed = false;
      final client = http.Client();
      try {
        final cloud = MiauCloud(client);
        await cloud.readSession();
        if (cloud.userId != owner) {
          // Consent never follows another login.
          if (view.prefs.getString(SocialLibrary.autoOwnerKey) == owner) {
            await view.prefs.remove(SocialLibrary.autoOwnerKey);
          }
          return;
        }
        if (!mounted || !SocialLibrary.needsAutomaticSync(view.prefs, owner)) {
          return;
        }
        if (savingProgress || cloudOperationBusy) {
          return;
        }
        await SocialLibrary(cloud)
            .sync(List.of(items), expectedUser: owner, prefs: view.prefs);
        socialFailures = 0;
      } catch (_) {
        failed = true;
        socialFailures = (socialFailures + 1).clamp(0, 4).toInt();
      } finally {
        client.close();
        socialSyncBusy = false;
        if (mounted) scheduleSocialSync(retry: failed);
      }
    });
  }

  void scheduleCloudBackup({
    Duration delay = const Duration(seconds: 3),
    bool revisionCheckFirst = false,
  }) {
    if (!mounted || !cloudAutomaticEnabled(view.prefs) || !cloudForeground) {
      cloudTimer?.cancel();
      cloudSchedulePriority.clear();
      return;
    }
    // A normal save racing a foreground read must retain its own intent,
    // but use the cheap check if that read has already reconciled everything.
    if (foregroundCloudRefresh.isRunning) {
      cloudSchedulePriority.preferRevision();
    }
    if (!cloudSchedulePriority.shouldSchedule(
      revisionCheckFirst: revisionCheckFirst,
      timerActive: cloudTimer?.isActive == true,
      delay: delay,
    )) {
      return;
    }
    cloudTimer?.cancel();
    cloudTimer = Timer(delay, () {
      if (!mounted || !cloudAutomaticEnabled(view.prefs) || !cloudForeground) {
        cloudSchedulePriority.clear();
        return;
      }
      final owner = view.prefs.getString(cloudLocalOwnerKey);
      if (owner != null &&
          (cloudNeedsDecision(view.prefs, owner) ||
              !cloudRetryDue(view.prefs, owner))) {
        cloudSchedulePriority.clear();
        return;
      }
      // Do not discard the only scheduled sync during a save, modal, or
      // another backup. Waiting locally avoids repeated network requests.
      final writerOnly =
          _openingEntry && ModalRoute.of(context)?.isCurrent != true;
      if (savingProgress ||
          rewardsBusy ||
          syncingSteam ||
          syncingPlayStation ||
          cloudOperationBusy ||
          (_openingEntry && !writerOnly) ||
          (ModalRoute.of(context)?.isCurrent != true && !writerOnly)) {
        scheduleCloudBackup(
          delay: const Duration(seconds: 5),
          revisionCheckFirst: cloudSchedulePriority.revisionFirst,
        );
        return;
      }
      unawaited(
        runAutomaticCloudSync(
          revisionCheckFirst: cloudSchedulePriority.consume(),
          allowEntryWrite: writerOnly,
        ),
      );
    });
  }

  Future<void> refreshCloudOnForeground() {
    final epoch = _workLinkLifecycleEpoch;
    final accountRevision = MiauCloud.localAccountRevision.value;
    bool current() =>
        mounted &&
        cloudForeground &&
        _workLinkLifecycleEpoch == epoch &&
        MiauCloud.localAccountRevision.value == accountRevision;
    bool canCheck() {
      if (!current() ||
          !cloudAutomaticEnabled(view.prefs) ||
          cloudSyncBlocked ||
          cloudOperationBusy ||
          _openingEntry ||
          ModalRoute.of(context)?.isCurrent != true) {
        return false;
      }
      final owner = view.prefs.getString(cloudLocalOwnerKey);
      return owner == null ||
          (!cloudNeedsDecision(view.prefs, owner) &&
              cloudRetryDue(view.prefs, owner));
    }

    return foregroundCloudRefresh.request(
      key: (epoch, accountRevision),
      current: current,
      canCheck: canCheck,
      check: () async {
        // Start before Steam/PSN can set their write guards. A healthy
        // unchanged library uses only the existing owner/app revision RPC.
        cloudTimer?.cancel();
        cloudSchedulePriority.clear();
        await runAutomaticCloudSync(
          revisionCheckFirst: true,
          stillCurrent: current,
        );
      },
      defer: () =>
          scheduleCloudBackup(delay: Duration.zero, revisionCheckFirst: true),
      startIntegrations: () {
        unawaited(syncSteamOnOpen());
        unawaited(syncPlayStationOnOpen());
      },
    );
  }

  static const _cloudRevisionPollInterval = Duration(minutes: 2);

  void startCloudRevisionPolling() {
    cloudPollTimer?.cancel();
    if (!mounted || !cloudAutomaticEnabled(view.prefs) || !cloudForeground) {
      return;
    }
    cloudPollTimer = Timer.periodic(_cloudRevisionPollInterval, (_) {
      if (!mounted || !cloudAutomaticEnabled(view.prefs) || !cloudForeground) {
        cloudPollTimer?.cancel();
        return;
      }
      if (cloudTimer?.isActive == true ||
          cloudSyncBlocked ||
          cloudOperationBusy ||
          _openingEntry ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final owner = view.prefs.getString(cloudLocalOwnerKey);
      if (owner != null &&
          (cloudNeedsDecision(view.prefs, owner) ||
              !cloudRetryDue(view.prefs, owner))) {
        return;
      }
      // Pending failures use account-scoped exponential backoff. Healthy idle
      // checks still request only the revision; no bulk refetch.
      unawaited(runAutomaticCloudSync(revisionCheckFirst: true));
    });
  }

  bool get cloudForeground {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  Future<void> runAutomaticCloudSync({
    bool revisionCheckFirst = false,
    bool allowEntryWrite = false,
    bool Function()? stillCurrent,
  }) async {
    final writerOnly = allowEntryWrite && _openingEntry;
    if (!mounted ||
        !cloudForeground ||
        stillCurrent?.call() == false ||
        cloudSyncBlocked ||
        (!writerOnly && ModalRoute.of(context)?.isCurrent != true)) {
      return;
    }
    await automaticCloudBackup(
      List.of(items),
      view.prefs,
      applyRemote: writerOnly
          ? null
          : (payload, digest) async {
              if (stillCurrent?.call() == false) return false;
              return applyAutomaticCloud(payload, digest);
            },
      deferRemoteApply: writerOnly,
      revisionCheckFirst: revisionCheckFirst,
      canContinue: () =>
          mounted &&
          cloudForeground &&
          stillCurrent?.call() != false &&
          cloudAutomaticEnabled(view.prefs),
    );
    if (!mounted || writerOnly || stillCurrent?.call() == false) return;
    final status = view.prefs.getString(cloudStatusKey) ?? '';
    if (!status.contains('Use Mesclar dispositivos.')) {
      cloudConflictNotified = false;
      return;
    }
    if (cloudConflictNotified || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    cloudConflictNotified = true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('Há alterações diferentes na Conta Miau.'),
        action: SnackBarAction(
          label: 'Revisar',
          onPressed: () => openTabSettings(page: 4),
        ),
      ),
    );
  }

  Future<void> syncCloudNow() async {
    if (!mounted || cloudSyncBlocked || cloudOperationBusy) {
      throw const CloudFailure(
        'Sincronização indisponível neste instante. Tente novamente.',
      );
    }
    cloudTimer?.cancel();
    cloudSchedulePriority.clear();
    await automaticCloudBackup(
      List.of(items),
      view.prefs,
      force: true,
      canContinue: () => mounted && cloudForeground,
      applyRemote: (payload, digest) =>
          applyAutomaticCloud(payload, digest, allowSettings: true),
    );
    if (mounted) startCloudRevisionPolling();
  }

  bool get cloudSyncBlocked =>
      savingProgress || rewardsBusy || syncingSteam || syncingPlayStation;

  Future<bool> applyAutomaticCloud(
    Map<String, dynamic> payload,
    String expectedDigest, {
    bool allowSettings = false,
  }) async {
    if (!mounted ||
        !cloudForeground ||
        savingProgress ||
        rewardsBusy ||
        syncingSteam ||
        syncingPlayStation ||
        (ModalRoute.of(context)?.isCurrent != true &&
            !(allowSettings &&
                _settingsRouteContext?.mounted == true &&
                ModalRoute.of(_settingsRouteContext!)?.isCurrent == true)) ||
        cloudDigest(cloudPayload(items, view.prefs)) != expectedDigest) {
      return false;
    }
    final next = validateCloudPayload(payload);
    rebuild(() => savingProgress = true);
    try {
      if (!await writeLibrary(
        next,
        evaluateRewards: false,
        reconcileRewards: false,
        scheduleBackup: false,
        assignIncarnations: false,
        replaceLocalMedia: true,
      )) {
        return false;
      }
      await restoreCloudExtras(payload, view.prefs);
      if (!mounted) return false;
      rebuild(() {
        items.clear();
        items.addAll(next);
      });
      await checkMiauRewards(next, announce: false);
      await calendar.schedule(items);
      return true;
    } finally {
      if (mounted) rebuild(() => savingProgress = false);
    }
  }

  Future<void> checkMiauRewards(
    List<MediaEntry> entries, {
    bool announce = true,
  }) async {
    if (!mounted) return;
    pendingRewardCheck = (
      entries: List.of(entries),
      announce: announce,
      ownerRevision: MiauCloud.localAccountRevision.value,
    );
    if (rewardsBusy) return;
    rewardsBusy = true;
    try {
      while (mounted && pendingRewardCheck != null) {
        final next = pendingRewardCheck!;
        pendingRewardCheck = null;
        if (next.ownerRevision != MiauCloud.localAccountRevision.value) {
          continue;
        }
        try {
          final unlocked = await MiauRewardStore(view.prefs)
              .unlock(next.entries);
          if (!mounted ||
              next.ownerRevision != MiauCloud.localAccountRevision.value) {
            continue;
          }
          final completedGoals = await unlockMiauGoals(
            view.prefs,
            next.entries,
          );
          if (!next.announce || (unlocked.isEmpty && completedGoals.isEmpty)) {
            continue;
          }
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            if (!mounted ||
                next.ownerRevision != MiauCloud.localAccountRevision.value) {
              return;
            }
            final progress = rewardProgress(items);
            final stillEligible = unlocked
                .where((reward) => progress[reward.metric]! >= reward.target)
                .toList();
            if (stillEligible.isNotEmpty) {
              await showMiauRewardPopup(context, stillEligible);
            }
            if (!mounted ||
                next.ownerRevision != MiauCloud.localAccountRevision.value) {
              return;
            }
            final stillCompleted = completedGoals
                .where((goal) => goal.progress(items) >= goal.target)
                .toList();
            if (stillCompleted.isNotEmpty) {
              await showMiauGoalPopup(context, stillCompleted);
            }
          });
        } catch (_) {
          // Rewards must not interfere with library persistence.
        }
      }
    } finally {
      rewardsBusy = false;
    }
  }

  Future<bool> writeLibrary(
    List<MediaEntry> next, {
    bool evaluateRewards = true,
    bool reconcileRewards = true,
    bool scheduleBackup = true,
    bool assignIncarnations = true,
    bool replaceLocalMedia = false,
  }) async {
    final watchBefore = priceAlertsEnabled ? plannedSteamIds(items) : <int>{};
    final ok = await repository.save(
      next,
      assignIncarnations: assignIncarnations,
      replaceLocalMedia: replaceLocalMedia,
    );
    if (ok) {
      if (!assignIncarnations) {
        _clearMiauyomiDiary();
      } else if (_miauyomiDiary.isNotEmpty || _miauyomiDiaryBusy) {
        final owner = view.prefs.getString(cloudLocalOwnerKey);
        final cachedIds = _miauyomiDiary.keys.toSet();
        final matches = <String, List<MediaEntry>>{};
        for (final entry in next) {
          if (cachedIds.contains(entry.id)) {
            matches.putIfAbsent(entry.id, () => []).add(entry);
          }
        }
        _miauyomiDiary.removeWhere((id, receipts) {
          final entries = matches[id];
          return entries == null ||
              entries.length != 1 ||
              receipts.values.any(
                (receipt) => !receipt.matches(entries.single, owner),
              );
        });
        if (_miauyomiDiaryBusy) {
          _miauyomiDiaryEpoch++;
          _miauyomiDiaryBusy = false;
          _miauyomiDiaryFailed = true;
        }
      }
      try {
        await SocialLocalVersion.record(view.prefs, next);
      } catch (_) {
        /* local save remains valid */
      }
      if (priceAlertsEnabled) {
        try {
          await PriceWatchCancellation.enqueue(
            view.prefs,
            watchBefore,
            plannedSteamIds(next),
          );
          unawaited(PriceWatchCancellation.flush(view.prefs));
        } catch (_) {
          // A failed alert preference write must never undo the saved library.
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Biblioteca salva. Não foi possível registrar o cancelamento do alerta de preço.',
                ),
              ),
            );
          }
        }
      }
      unawaited(withdrawChangedPrivateReviews(next, items));
      await syncWorkReminders(next, view.prefs);
      await calendar.syncInbox(next);
      await publishHomeWidgets(next, calendar.releases, view.prefs);
      if (mounted) {
        if (reconcileRewards) {
          unawaited(checkMiauRewards(next, announce: evaluateRewards));
        }
        if (scheduleBackup) scheduleCloudBackup();
        scheduleSocialSync();
      }
    }
    return ok;
  }

  Future<bool> writeEntry(
    int index,
    MediaEntry next, {
    LocalReviewMediaChange? media,
  }) async {
    if (index < 0 || index >= items.length || items[index].id != next.id) {
      return false;
    }
    final before = items[index];
    final owner = view.prefs.getString(cloudLocalOwnerKey);
    final revision = MiauCloud.localAccountRevision.value;
    final updated = [...items]..[index] = next;
    final watchBefore = priceAlertsEnabled ? plannedSteamIds(items) : <int>{};
    final ok = await repository.saveEntry(items, index, next, media: media);
    if (ok) {
      if (MiauyomiChapterHistory.editionIdentity(before) !=
          MiauyomiChapterHistory.editionIdentity(next)) {
        _miauyomiDiary.remove(next.id);
        if (_miauyomiDiaryBusy) {
          _miauyomiDiaryEpoch++;
          _miauyomiDiaryBusy = false;
          _miauyomiDiaryFailed = true;
        }
      }
      if (mounted) {
        _friendsWorkAuto.enqueue(
          owner: owner,
          revision: revision,
          before: before,
          after: next,
          library: updated,
        );
      }
      try {
        await SocialLocalVersion.record(view.prefs, updated);
      } catch (_) {
        /* local save remains valid */
      }
      if (priceAlertsEnabled) {
        try {
          await PriceWatchCancellation.enqueue(
            view.prefs,
            watchBefore,
            plannedSteamIds(updated),
          );
          unawaited(PriceWatchCancellation.flush(view.prefs));
        } catch (_) {
          // A failed alert preference write must never undo the saved library.
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Biblioteca salva. Não foi possível registrar o cancelamento do alerta de preço.',
                ),
              ),
            );
          }
        }
      }
      unawaited(withdrawChangedPrivateReviews(updated, items));
      await syncWorkReminders(updated, view.prefs);
      await calendar.syncInbox(updated);
      await publishHomeWidgets(updated, calendar.releases, view.prefs);
      if (mounted) {
        unawaited(checkMiauRewards(updated));
        scheduleCloudBackup();
        scheduleSocialSync();
      }
    }
    return ok;
  }

  /// Undo only the exact version that was committed, not subsequent edits.
  void offerEntryUndo(
    MediaEntry previous,
    MediaEntry committed,
    String message,
  ) {
    if (!mounted || encodeLibrary([previous]) == encodeLibrary([committed])) {
      return;
    }
    final expected = encodeLibrary([committed]);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        miauActionSnackBar(
          context,
          message: message,
          onUndo: () async {
            if (!mounted || savingProgress) return;
            final position = items.indexWhere(
              (item) => item.id == committed.id,
            );
            if (position < 0 || encodeLibrary([items[position]]) != expected) {
              return;
            }
            await persistOpenedEntry(position, previous);
          },
        ),
      );
  }

  Future<bool> saveArtistCollection(
    List<MediaEntry> works,
    String? collectionId,
    String? newTitle,
  ) async {
    if (!mounted || savingProgress || cloudOperationBusy) return false;
    final prefs = view.prefs;
    const key = 'media_collections_v1';
    var librarySaved = false;
    try {
      if (!await canAccessArtistFavorites(prefs) ||
          !mounted ||
          savingProgress ||
          cloudOperationBusy) {
        return false;
      }
      final raw = prefs.getString(key);
      final owner = prefs.getString(cloudLocalOwnerKey);
      final collections = decodeCollections(raw ?? '[]');
      final id =
          collectionId ?? DateTime.now().microsecondsSinceEpoch.toString();
      final plan = planArtistCollection(
        library: List.of(items),
        collections: collections,
        works: works,
        collectionId: id,
        newTitle: newTitle,
      );
      // Keep the library and collection references consistent: store works first.
      // On a preference failure retain the saved works and allow retry.
      if (plan.addedWorks > 0) {
        if (!await commitCollectionChange(
          plan.entries,
          evaluateRewards: false,
          refreshReleases: false,
        )) {
          throw StateError('Library write failed');
        }
        librarySaved = true;
      }
      if (!mounted ||
          savingProgress ||
          cloudOperationBusy ||
          owner != prefs.getString(cloudLocalOwnerKey) ||
          raw != prefs.getString(key) ||
          !await canAccessArtistFavorites(prefs) ||
          !mounted ||
          savingProgress ||
          cloudOperationBusy ||
          owner != prefs.getString(cloudLocalOwnerKey) ||
          raw != prefs.getString(key) ||
          !plan.entries.every((e) => items.any((item) => item.id == e.id))) {
        throw StateError('Collection changed');
      }
      final nextRaw = encodeCollections(plan.collections);
      if (nextRaw == raw) return true;
      if (!await prefs.setString(key, nextRaw)) {
        throw StateError('Collection write failed');
      }
      if (mounted) scheduleCloudBackup();
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              librarySaved
                  ? 'Obras salvas na biblioteca. Não foi possível salvar a coleção; tente novamente.'
                  : 'Não foi possível salvar a coleção. Tente novamente.',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<bool> commitCollectionChange(
    List<MediaEntry> next, {
    String? undoMessage,
    bool explicitNativeRemoval = false,
    bool evaluateRewards = true,
    bool refreshReleases = true,
  }) async {
    if (!mounted || savingProgress) return false;
    final previous = decodeLibrary(encodeLibrary(items));
    // Removing works cannot earn a new reward. Do not interrupt the undo
    // window with a reward dialog for an unrelated, previously saved work.
    final previousIds = previous.map((entry) => entry.id).toSet();
    final added = next.any((entry) => !previousIds.contains(entry.id));
    rebuild(() => savingProgress = true);
    final generation = MiauCloud.localAccountRevision.value;
    final prefs = view.prefs;
    final owner = prefs.getString(cloudLocalOwnerKey);
    Map<String, String>? previousIntents;
    bool committed = false;
    try {
      final nextIds = next.map((e) => e.id).toSet();
      final removedNative = [
        for (final e in previous)
          if (isNativeMiauyomiRecord(e.id) &&
              e.incarnationId != null &&
              !nextIds.contains(e.id))
            e,
      ];
      if (explicitNativeRemoval && owner != null && removedNative.isNotEmpty) {
        previousIntents = nativeRemovalIntents(prefs, owner);
        final updated = {
          ...previousIntents,
          for (final e in removedNative) e.id: e.incarnationId!,
        };
        if (!await saveNativeRemovalIntents(prefs, owner, updated)) {
          return false;
        }
      }
      if (generation != MiauCloud.localAccountRevision.value) return false;
      if (!await writeLibrary(
        next,
        evaluateRewards: evaluateRewards && added,
      )) {
        return false;
      }
      committed = true;
      if (!mounted) return true;
      rebuild(() {
        items
          ..clear()
          ..addAll(next);
      });
      if (undoMessage != null) {
        final expected = encodeLibrary(next);
        final remaining = next.map((entry) => entry.id).toSet();
        unawaited(miauHaptic(view.prefs));
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            miauActionSnackBar(
              context,
              message: undoMessage,
              onUndo: () async {
                if (!mounted ||
                    savingProgress ||
                    generation != MiauCloud.localAccountRevision.value ||
                    encodeLibrary(items) != expected) {
                  return;
                }
                await commitCollectionChange([
                  for (final entry in previous)
                    if (remaining.contains(entry.id))
                      entry
                    else
                      restoreRemovedWorkIdentity(entry),
                ], evaluateRewards: false);
              },
            ),
          );
      }
      if (refreshReleases) {
        try {
          await calendar.schedule(items);
          refreshCalendar(force: true);
        } catch (_) {
          // Notification scheduling must not invalidate a successful write.
        }
      }
      return true;
    } on CloudFailure {
      return false;
    } finally {
      if (!committed &&
          owner != null &&
          previousIntents != null &&
          generation == MiauCloud.localAccountRevision.value) {
        try {
          await saveNativeRemovalIntents(prefs, owner, previousIntents);
        } catch (_) {
          // A stale intent still cannot remove a present record or another owner.
        }
      }
      if (mounted) rebuild(() => savingProgress = false);
    }
  }

  Future<bool> saveSteamLibrary(
    List<MediaEntry> next, {
    bool assignIncarnations = true,
    bool replaceLocalMedia = false,
  }) async {
    if (savingProgress || !mounted) return false;
    rebuild(() => savingProgress = true);
    try {
      final ok = await writeLibrary(
        next,
        assignIncarnations: assignIncarnations,
        replaceLocalMedia: replaceLocalMedia,
      );
      if (ok && mounted) {
        rebuild(() {
          items.clear();
          items.addAll(next);
        });
      }
      return ok;
    } finally {
      if (mounted) rebuild(() => savingProgress = false);
    }
  }

  Future<void> save() async {
    rebuild(() {});
    final ok = await writeLibrary(items);
    if (ok && mounted) {
      await calendar.schedule(items);
      refreshCalendar(force: true);
    }
    if (!ok && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text(AppFailure.storageMessage)));
    }
  }
}

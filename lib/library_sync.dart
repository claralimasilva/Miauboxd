part of 'main.dart';

extension _LibrarySync on _LibraryScreenState {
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
      final games =
          full ||
              (widget.prefs.getStringList('steam_achievement_pending') ?? [])
                  .isNotEmpty
          ? await api.owned()
          : await api.recentlyPlayed();
      final tracked = {
        for (final item in items)
          if (item.steamAppId != null) item.steamAppId!: item,
      };
      var refreshed = 0;
      final pending =
          (widget.prefs.getStringList('steam_achievement_pending') ?? [])
              .toSet();
      final nextPending = <String>{};
      var partialAchievements = false;
      for (final game in games) {
        final old = tracked[game.steamAppId];
        if (old == null) continue;
        if (!force &&
            !pending.contains('${game.steamAppId}') &&
            game.steamMinutes == old.steamMinutes &&
            old.steamAchievements != null &&
            old.steamUnlocked != null) {
          continue;
        }
        if (!force && refreshed >= 5) {
          nextPending.add('${game.steamAppId}');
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
            nextPending.add('${game.steamAppId}');
          }
        } catch (_) {
          partialAchievements = true;
          nextPending.add('${game.steamAppId}');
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
        await widget.prefs.setStringList(
          'steam_achievement_pending',
          nextPending.toList(),
        );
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
        trackedPlayedIds: items
            .expand((entry) => entry.playStation.keys)
            .where((id) => id.startsWith('played:'))
            .toSet(),
        fullLinks: force,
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
}

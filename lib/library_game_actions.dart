part of 'main.dart';

extension _LibraryGameActions on _LibraryScreenState {
  Future<void> editGameCompletion(String id) async {
    if (savingProgress) return;
    final item = items.firstWhere((entry) => entry.id == id);
    if (item.isSoftware) return;
    var story = item.status == MediaStatus.completed;
    var full = item.gameHundredPercent;
    var platinum = item.gamePlatinum;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Conclusão do jogo'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CheckboxListTile(
                title: const Text('Zerei a história'),
                value: story,
                onChanged: (value) => update(() => story = value ?? false),
              ),
              CheckboxListTile(
                title: const Text('Completei 100% do jogo'),
                value: full,
                onChanged: (value) => update(() => full = value ?? false),
              ),
              CheckboxListTile(
                title: const Text('Platinei (registro manual)'),
                value: platinum,
                onChanged: (value) => update(() => platinum = value ?? false),
              ),
              const Text(
                'As conquistas sincronizadas são exibidas separadamente.',
              ),
            ],
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result != true || savingProgress) return;
    final index = items.indexWhere((entry) => entry.id == id);
    if (index < 0) return;
    final next = MediaEntry.fromJson(items[index].toJson());
    if (story && next.status != MediaStatus.completed) {
      next.recordActivity(DateTime.now());
    } else if (!story && next.status == MediaStatus.completed) {
      next.status = MediaStatus.active;
    }
    next.gameHundredPercent = full;
    next.gamePlatinum = platinum;
    await persistOpenedEntry(index, next, undoMessage: 'Conclusão atualizada');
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
        ).achievementDetails(item.steamAppId!, includeRarity: true);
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

    var trophyGames = item.playStation.values.toList();
    if (trophyGames.any((game) => game.id.startsWith('played:')) &&
        !trophyGames.any((game) => game.id.startsWith('trophy:'))) {
      final client = http.Client();
      try {
        final token = await PsnSession.access(client);
        if (token != null) {
          final resolved = await PlayStationApi(
            client,
            token,
          ).resolveEntryTrophies(item);
          if (resolved.isNotEmpty && mounted) {
            final index = items.indexWhere((entry) => entry.id == item.id);
            if (index >= 0 && !savingProgress) {
              final next = MediaEntry.fromJson(items[index].toJson());
              for (final game in resolved) {
                next.playStation[game.id] =
                    next.playStation[game.id]?.merge(game) ?? game;
              }
              if (await writeEntry(index, next) && mounted) {
                rebuild(() => items[index] = next);
              }
            }
            trophyGames = [...trophyGames, ...resolved];
          }
        }
      } catch (_) {
        // Keep existing data; opening again retries the missing link.
      } finally {
        client.close();
      }
    }
    if (!mounted) return;
    final trophies = {
      for (final game in trophyGames)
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
                if (trophyGames.isNotEmpty && trophies.isEmpty)
                  const Text(
                    'Troféus ainda não vinculados pela PSN. Verifique a conexão e tente novamente.',
                  ),
                for (final game in trophyGames) ...[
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
                        if (rows.isEmpty) {
                          return const Text(
                            'Nenhum troféu retornado pela PSN.',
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
      if (item.isSoftware) {
        await edit(item);
        return;
      }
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
                  GameCompletionSummary(entry: item),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, -4),
                    icon: const Icon(Icons.flag_outlined),
                    label: const Text('Editar conclusão do jogo'),
                  ),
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
                  const SizedBox(height: MiauSpacing.buttonGap),
                  TextButton(
                    onPressed: () => Navigator.pop(context, -2),
                    child: const Text('Editar obra'),
                  ),
                  if (hasGameAchievements(item)) ...[
                    const SizedBox(height: MiauSpacing.buttonGap),
                    TextButton(
                      onPressed: () => Navigator.pop(context, -3),
                      child: const Text('Conquistas e troféus'),
                    ),
                  ],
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
      if (action == -4) {
        await editGameCompletion(item.id);
        continue;
      }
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
        await persistOpenedEntry(
          currentIndex,
          next,
          undoMessage: 'Registro de jogo atualizado',
        );
        continue;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Excluir registro manual?'),
          content: const Text(
            'As horas sincronizadas e o progresso da obra serão mantidos.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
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
        await persistOpenedEntry(
          currentIndex,
          next,
          undoMessage: 'Registro de jogo atualizado',
        );
      }
    }
  }
}

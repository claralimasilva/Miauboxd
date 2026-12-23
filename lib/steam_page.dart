import 'app_failure.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'catalog_screen.dart';
import 'library.dart';
import 'game_details_cache.dart';
import 'miau_spacing.dart';
import 'steam.dart';

class SteamPage extends StatefulWidget {
  const SteamPage({
    super.key,
    required this.entries,
    required this.prefs,
    required this.save,
  });
  final List<MediaEntry> entries;
  final SharedPreferences prefs;
  final Future<bool> Function(List<MediaEntry>) save;

  @override
  State<SteamPage> createState() => _SteamPageState();
}

class _SteamPageState extends State<SteamPage> {
  final key = TextEditingController();
  final steamId = TextEditingController();
  final selected = <int>{};
  List<MediaEntry> games = [];
  bool busy = false;
  bool ready = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final savedKey = await storage.read(key: 'steam_api_key') ?? '';
      final savedId = await storage.read(key: 'steam_id') ?? '';
      if (!mounted) return;
      key.text = savedKey;
      steamId.text = savedId;
    } catch (_) {
      if (mounted) message = 'Não foi possível carregar as credenciais.';
    }
    if (mounted) setState(() => ready = true);
  }

  @override
  void dispose() {
    key.dispose();
    steamId.dispose();
    super.dispose();
  }

  bool get valid =>
      RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(key.text.trim()) &&
      RegExp(r'^\d{17}$').hasMatch(steamId.text.trim());

  Future<void> sync() async {
    if (busy || !valid) {
      setState(
        () => message = 'Informe uma chave válida e o SteamID64 de 17 dígitos.',
      );
      return;
    }
    setState(() {
      busy = true;
      message = '';
    });
    final client = http.Client();
    try {
      final api = SteamApi(client, key.text.trim(), steamId.text.trim());
      final loaded = await api.owned();
      if (!mounted) return;
      await storage.write(key: 'steam_api_key', value: key.text.trim());
      await storage.write(key: 'steam_id', value: steamId.text.trim());
      final merged = mergeSteam(widget.entries, loaded, addNew: false);
      if (!await widget.save(merged)) {
        throw const AppFailure(FailureKind.storage);
      }
      await widget.prefs.setInt(
        'steam_full_sync:${GameDetailsCache.fingerprint(steamId.text.trim())}',
        DateTime.now().millisecondsSinceEpoch,
      );
      await widget.prefs.setInt(
        'steam_last_sync',
        DateTime.now().millisecondsSinceEpoch,
      );
      if (!mounted) return;
      setState(() {
        games = loaded;
        selected.clear();
        message =
            '${loaded.length} jogos encontrados. Selecione os que deseja importar.';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => message = AppFailure.classify(error) == FailureKind.unknown
              ? 'Não foi possível sincronizar. Verifique a chave, SteamID e a privacidade dos detalhes de jogos.'
              : AppFailure.describe(error),
        );
      }
    } finally {
      client.close();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importSelected() async {
    if (busy || selected.isEmpty) return;
    setState(() => busy = true);
    try {
      final merged = mergeSteam(
        widget.entries,
        games.where((game) => selected.contains(game.steamAppId)).toList(),
      );
      final ok = await widget.save(merged);
      if (mounted) {
        setState(() {
          message = ok
              ? 'Jogos importados.'
              : AppFailure.message(FailureKind.storage);
          if (ok) selected.clear();
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> link(MediaEntry game) async {
    final candidates = widget.entries
        .where(
          (entry) =>
              entry.kind == MediaKind.game &&
              entry.steamAppId == null &&
              entry.playStation.isEmpty,
        )
        .toList();
    final target = await showDialog<MediaEntry>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Associar ${game.title}'),
        children: [
          if (candidates.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Não há jogos sem associação.'),
            ),
          for (final entry in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry),
              child: Text(entry.title),
            ),
        ],
      ),
    );
    if (!mounted || target == null) return;
    if (widget.entries.any((entry) => entry.steamAppId == game.steamAppId)) {
      return;
    }
    final copy = widget.entries
        .map((entry) => MediaEntry.fromJson(entry.toJson()))
        .toList();
    copy.firstWhere((entry) => entry.id == target.id).steamAppId =
        game.steamAppId;
    final ok = await widget.save(mergeSteam(copy, [game], addNew: false));
    if (mounted) {
      setState(
        () => message = ok
            ? 'Jogo associado.'
            : AppFailure.message(FailureKind.storage),
      );
    }
  }

  Future<void> achievements(MediaEntry game) async {
    if (busy || !valid || game.steamAppId == null) return;
    setState(() => busy = true);
    final client = http.Client();
    try {
      final result = await SteamApi(
        client,
        key.text.trim(),
        steamId.text.trim(),
        cache: GameDetailsCache(widget.prefs),
      ).achievements(game.steamAppId!, force: true);
      if (!mounted) return;
      if (result == null) {
        setState(() => message = 'Conquistas indisponíveis para este jogo.');
        return;
      }
      game.steamUnlocked = result.unlocked;
      game.steamAchievements = result.total;
      final ok = await widget.save(
        mergeSteam(widget.entries, [game], addNew: false),
      );
      if (mounted) {
        setState(
          () => message = ok
              ? 'Conquistas atualizadas.'
              : AppFailure.message(FailureKind.storage),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => message = AppFailure.classify(error) == FailureKind.unknown
              ? 'Não foi possível consultar conquistas. Confira a privacidade do perfil.'
              : AppFailure.describe(error),
        );
      }
    } finally {
      client.close();
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> repairImportedStatus() async {
    final candidates = widget.entries
        .where(
          (entry) =>
              entry.id.startsWith('steam:') &&
              entry.status == MediaStatus.planned &&
              (entry.steamMinutes ?? 0) > 0 &&
              entry.history.isEmpty,
        )
        .toList();
    if (candidates.isEmpty) {
      setState(() => message = 'Nenhum jogo importado precisa de correção.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Corrigir jogos importados?'),
        content: Text(
          '${candidates.length} jogos com horas registradas serão movidos de Quero jogar para Jogando.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Corrigir'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final ids = candidates.map((entry) => entry.id).toSet();
    setState(() => busy = true);
    try {
      final updated = widget.entries.map((entry) {
        final copy = MediaEntry.fromJson(entry.toJson());
        if (ids.contains(copy.id)) {
          copy.status = MediaStatus.active;
        }
        return copy;
      }).toList();
      final ok = await widget.save(updated);
      if (mounted) {
        setState(
          () => message = ok
              ? 'Status corrigidos.'
              : AppFailure.message(FailureKind.storage),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = widget.entries
        .where((entry) => entry.steamAppId != null)
        .map((entry) => entry.steamAppId)
        .toSet();
    return Scaffold(
      appBar: AppBar(title: const Text('Steam')),
      body: ListView(
        padding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(context).width > 640
              ? (MediaQuery.sizeOf(context).width - 608) / 2
              : 16,
          vertical: 16,
        ),
        children: [
          const Text(
            'Conecte sua biblioteca Steam. Os detalhes de jogos precisam estar públicos. As credenciais ficam no armazenamento seguro do celular.',
          ),
          TextButton(
            onPressed: () => launchUrl(
              Uri.https('steamcommunity.com', '/dev/apikey'),
              mode: LaunchMode.externalApplication,
            ),
            child: const Text('Obter Steam API Key'),
          ),
          TextField(
            controller: key,
            obscureText: true,
            enabled: ready && !busy,
            decoration: const InputDecoration(labelText: 'Steam API Key'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: steamId,
            enabled: ready && !busy,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'SteamID64 (17 dígitos)',
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'O SteamID64 é diferente da chave API. Abra os detalhes da sua conta Steam e copie o número de 17 dígitos exibido abaixo do nome da conta.',
          ),
          TextButton.icon(
            onPressed: () => launchUrl(
              Uri.https('store.steampowered.com', '/account/'),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: const Text('Encontrar meu SteamID64'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: ready && !busy ? sync : null,
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Sincronizar biblioteca'),
          ),
          const SizedBox(height: MiauSpacing.buttonGap),
          TextButton(
            onPressed: !ready || busy
                ? null
                : () async {
                    await storage.delete(key: 'steam_api_key');
                    await storage.delete(key: 'steam_id');
                    await widget.prefs.remove('steam_last_sync');
                    await GameDetailsCache.clear(widget.prefs, 'steam');
                    if (!mounted) return;
                    setState(() {
                      key.clear();
                      steamId.clear();
                      games.clear();
                      selected.clear();
                      message = 'Credenciais removidas. Dados importados preservados.';
                    });
                  },
            child: const Text('Desconectar Steam'),
          ),
          const SizedBox(height: MiauSpacing.buttonGap),
          OutlinedButton(
            onPressed: busy ? null : repairImportedStatus,
            child: const Text('Corrigir status de jogos importados'),
          ),
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty)
            Padding(padding: const EdgeInsets.all(8), child: Text(message)),
          if (games.isNotEmpty) ...[
            FilledButton(
              onPressed: busy || selected.isEmpty ? null : importSelected,
              child: Text('Importar selecionados (${selected.length})'),
            ),
            const SizedBox(height: MiauSpacing.buttonGap),
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      selected.addAll(
                        games
                            .where((game) => !linked.contains(game.steamAppId))
                            .map((game) => game.steamAppId!),
                      );
                    }),
              child: const Text('Selecionar todos os novos'),
            ),
            for (final game in games)
              Card(
                child: ListTile(
                  title: Text(game.title),
                  subtitle: Text(
                    '${(game.steamMinutes ?? 0) ~/ 60}h ${(game.steamMinutes ?? 0) % 60}min · Steam${game.steamAchievements == null ? '' : ' · ${game.steamUnlocked}/${game.steamAchievements} conquistas'}',
                  ),
                  leading: linked.contains(game.steamAppId)
                      ? const Icon(Icons.check_circle_outline)
                      : Checkbox(
                          value: selected.contains(game.steamAppId),
                          onChanged: busy
                              ? null
                              : (value) => setState(() {
                                  if (value == true) {
                                    selected.add(game.steamAppId!);
                                  } else {
                                    selected.remove(game.steamAppId);
                                  }
                                }),
                        ),
                  trailing: PopupMenuButton<String>(
                    enabled: !busy,
                    onSelected: (value) {
                      if (value == 'link') {
                        link(game);
                      } else {
                        achievements(game);
                      }
                    },
                    itemBuilder: (_) => [
                      if (!linked.contains(game.steamAppId))
                        const PopupMenuItem(
                          value: 'link',
                          child: Text('Associar a jogo existente'),
                        ),
                      const PopupMenuItem(
                        value: 'achievements',
                        child: Text('Atualizar conquistas'),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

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
import 'playstation.dart';
import 'psn_auth.dart';
import 'psn_session.dart';

class PlayStationPage extends StatefulWidget {
  const PlayStationPage({
    super.key,
    required this.entries,
    required this.prefs,
    required this.save,
  });
  final List<MediaEntry> entries;
  final SharedPreferences prefs;
  final Future<bool> Function(List<MediaEntry>) save;

  @override
  State<PlayStationPage> createState() => _PlayStationPageState();
}

class _PlayStationPageState extends State<PlayStationPage> {
  final token = TextEditingController();
  bool connected = false;
  final selected = <String>{};
  List<MediaEntry> games = [];
  bool ready = false;
  bool busy = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final saved = await storage.read(key: PsnSession.key);
      final legacy = await storage.read(key: PsnSession.legacyKey);
      if (mounted) connected = saved != null || (legacy?.isNotEmpty ?? false);
    } catch (_) {
      if (mounted) message = 'Não foi possível ler a autorização.';
    }
    if (mounted) setState(() => ready = true);
  }

  @override
  void dispose() {
    token.dispose();
    super.dispose();
  }

  Future<void> sync() async {
    if (busy) return;
    if (token.text.trim().isEmpty && !connected) {
      setState(() => message = 'Informe o NPSSO da sua conta.');
      return;
    }
    setState(() {
      busy = true;
      message = '';
    });
    final client = http.Client();
    try {
      final input = token.text.trim();
      if (input.isNotEmpty) {
        final auth = await PsnAuth(client).exchangeNpsso(input);
        if (!mounted) return;
        await GameDetailsCache.clear(widget.prefs, 'psn');
        await widget.prefs.remove('psn_last_full_sync');
        await widget.prefs.remove('psn_last_sync');
        await PsnSession.connect(auth);
        if (!mounted) return;
        setState(() {
          connected = true;
          token.clear();
        });
      }
      final access = await PsnSession.access(client);
      if (access == null || access.isEmpty) {
        throw StateError('Autorização indisponível');
      }
      final api = PlayStationApi(client, access);
      final result = await api.syncLibrary();
      final played = result.played;
      final trophies = result.trophies;
      final partial = result.partial;
      if (!mounted) return;
      final loaded = [...played, ...trophies];
      if (await PsnSession.access(client) != access) return;
      if (!mounted) return;
      final ok = await widget.save(
        mergePlayStation(widget.entries, loaded, addNew: false),
      );
      if (!ok) throw const AppFailure(FailureKind.storage);
      if (!partial) {
        await widget.prefs.setInt(
          'psn_last_full_sync',
          DateTime.now().millisecondsSinceEpoch,
        );
        await widget.prefs.setInt(
          'psn_last_sync',
          DateTime.now().millisecondsSinceEpoch,
        );
      }
      if (!mounted) return;
      setState(() {
        games = loaded;
        selected.clear();
        message = partial
            ? 'Sincronização parcial. Os dados anteriores foram preservados.'
            : 'Jogos e listas de troféus carregados. Associe as listas de troféus ao jogo correspondente para evitar duplicatas.';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => message = AppFailure.classify(error) == FailureKind.unknown
              ? 'Não foi possível conectar. A autorização pode ter expirado; confira também a privacidade da conta.'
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
      final ok = await widget.save(
        mergePlayStation(
          widget.entries,
          games.where((game) => selected.contains(game.id)).toList(),
        ),
      );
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
          (entry) => entry.kind == MediaKind.game && entry.steamAppId == null,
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
              child: Text('Importe ou cadastre um jogo primeiro.'),
            ),
          for (final entry in candidates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry),
              child: Text(entry.title),
            ),
        ],
      ),
    );
    if (!mounted || target == null || busy) return;
    if (widget.entries.any(
      (entry) =>
          entry.id != target.id &&
          game.playStation.keys.any(entry.playStation.containsKey),
    )) {
      return;
    }
    final copy = widget.entries
        .map((entry) => MediaEntry.fromJson(entry.toJson()))
        .toList();
    final match = copy.firstWhere((entry) => entry.id == target.id);
    for (final pair in game.playStation.entries) {
      match.playStation[pair.key] =
          match.playStation[pair.key]?.merge(pair.value) ?? pair.value;
    }
    final ok = await widget.save(copy);
    if (mounted) {
      setState(() {
        message = ok
            ? 'Dados associados.'
            : AppFailure.message(FailureKind.storage);
        if (ok) selected.remove(game.id);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final linked = widget.entries
        .expand((entry) => entry.playStation.keys)
        .toSet();
    return Scaffold(
      appBar: AppBar(title: const Text('PlayStation')),
      body: ListView(
        padding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(context).width > 640
              ? (MediaQuery.sizeOf(context).width - 608) / 2
              : 16,
          vertical: 16,
        ),
        children: [
          const Text(
            'Entre na sua conta PlayStation pelo navegador, obtenha o NPSSO e cole abaixo. A autorização será renovada automaticamente enquanto o refresh token for válido. Nunca informe sua senha ao Miauboxd. Integração experimental e não oficial.',
          ),
          TextButton(
            onPressed: () => launchUrl(
              Uri.https('psn-api.achievements.app', '/'),
              mode: LaunchMode.externalApplication,
            ),
            child: const Text('Documentação da psn-api'),
          ),
          const SizedBox(height: MiauSpacing.buttonGap),
          TextButton.icon(
            onPressed: () => launchUrl(
              Uri.https('ca.account.sony.com', '/api/v1/ssocookie'),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Obter NPSSO na Sony'),
          ),
          if (connected)
            const Text(
              'Conta autorizada. Cole um novo NPSSO somente para reconectar.',
            ),
          TextField(
            controller: token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enabled: ready && !busy,
            decoration: const InputDecoration(
              labelText: 'NPSSO (64 caracteres)',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: ready && !busy ? sync : null,
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Sincronizar PlayStation'),
          ),
          const SizedBox(height: MiauSpacing.buttonGap),
          TextButton(
            onPressed: ready && !busy
                ? () async {
                    await PsnSession.disconnect();
                    await widget.prefs.remove('psn_last_sync');
                    await widget.prefs.remove('psn_last_full_sync');
                    await GameDetailsCache.clear(widget.prefs, 'psn');
                    if (!mounted) return;
                    setState(() {
                      token.clear();
                      connected = false;
                      games.clear();
                      selected.clear();
                      message = 'Desconectado. Dados locais preservados.';
                    });
                  }
                : null,
            child: const Text('Desconectar PlayStation'),
          ),
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty)
            Padding(padding: const EdgeInsets.all(8), child: Text(message)),
          if (games.isNotEmpty) ...[
            FilledButton(
              onPressed: selected.isEmpty || busy ? null : importSelected,
              child: Text('Importar jogos selecionados (${selected.length})'),
            ),
            for (final game in games)
              Card(
                child: ListTile(
                  title: Text(game.title),
                  subtitle: Text(playStationSummary(game.playStation.values)),
                  leading: game.playStation.keys.any(linked.contains)
                      ? const Icon(Icons.check_circle_outline)
                      : game.id.startsWith('psn:trophy:')
                      ? const Icon(Icons.emoji_events_outlined)
                      : Checkbox(
                          value: selected.contains(game.id),
                          onChanged: busy
                              ? null
                              : (value) => setState(() {
                                  if (value == true) {
                                    selected.add(game.id);
                                  } else {
                                    selected.remove(game.id);
                                  }
                                }),
                        ),
                  trailing: game.playStation.keys.any(linked.contains)
                      ? null
                      : IconButton(
                          tooltip: 'Associar a jogo existente',
                          onPressed: busy ? null : () => link(game),
                          icon: const Icon(Icons.link_rounded),
                        ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

String playStationSummary(Iterable<PlayStationGame> games) => games
    .map((game) {
      final minutes = game.minutes;
      return [
        game.platform,
        if (minutes != null) '${minutes ~/ 60}h ${minutes % 60}min',
        if (game.progress != null) '${game.progress}% dos troféus',
        if (game.platinum != null) '${game.platinum} platina(s)',
      ].join(' · ');
    })
    .join('\n');

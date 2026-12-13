// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'catalog_screen.dart';
import 'library.dart';
import 'playstation.dart';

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
      final saved = await storage.read(key: 'psn_access_token');
      if (mounted) token.text = saved ?? '';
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
    if (token.text.trim().isEmpty) {
      setState(() => message = 'Informe um token de acesso.');
      return;
    }
    setState(() {
      busy = true;
      message = '';
    });
    final client = http.Client();
    try {
      final api = PlayStationApi(client, token.text.trim());
      final played = await api.played();
      List<MediaEntry> trophies = [];
      bool partial = false;
      try {
        trophies = await api.trophies();
      } catch (_) {
        partial = true;
      }
      if (!mounted) return;
      final loaded = [...played, ...trophies];
      await storage.write(key: 'psn_access_token', value: token.text.trim());
      if (!mounted) return;
      final ok = await widget.save(
        mergePlayStation(widget.entries, loaded, addNew: false),
      );
      if (!ok) throw StateError('save');
      await widget.prefs.setInt(
        'psn_last_sync',
        DateTime.now().millisecondsSinceEpoch,
      );
      if (!mounted) return;
      setState(() {
        games = loaded;
        selected.clear();
        message = partial
            ? 'Horas atualizadas. Troféus indisponíveis nesta consulta.'
            : 'Jogos e listas de troféus carregados. Associe as listas de troféus ao jogo correspondente para evitar duplicatas.';
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Não foi possível conectar. A autorização pode ter expirado; confira também a privacidade da conta.',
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
          message = ok ? 'Jogos importados.' : 'Não foi possível salvar.';
          if (ok) selected.clear();
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> link(MediaEntry game) async {
    final candidates = widget.entries
        .where((entry) => entry.kind == MediaKind.game)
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
        message = ok ? 'Dados associados.' : 'Não foi possível salvar.';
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
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Integração experimental e não oficial. Use uma autorização da sua própria conta, obtida localmente. Não informe sua senha. O token é armazenado de forma segura e enviado somente à PlayStation.',
          ),
          TextButton(
            onPressed: () => launchUrl(
              Uri.https('psn-api.achievements.app', '/'),
              mode: LaunchMode.externalApplication,
            ),
            child: const Text('Documentação da psn-api'),
          ),
          TextField(
            controller: token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enabled: ready && !busy,
            decoration: const InputDecoration(labelText: 'Token de acesso PSN'),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: ready && !busy ? sync : null,
            icon: const Icon(Icons.sync_rounded),
            label: const Text('Sincronizar PlayStation'),
          ),
          TextButton(
            onPressed: ready && !busy
                ? () async {
                    await storage.delete(key: 'psn_access_token');
                    await widget.prefs.remove('psn_last_sync');
                    if (!mounted) return;
                    setState(() {
                      token.clear();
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

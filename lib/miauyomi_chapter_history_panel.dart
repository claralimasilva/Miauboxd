import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';
import 'miauyomi_chapter_history.dart';

const miauyomiHistoryEnabled = bool.fromEnvironment(
  'MIAUYOMI_CHAPTER_HISTORY_ENABLED',
);

enum MiauyomiMonitoring { disabled, pending, linked }

Future<Object?> _callMonitor({
  required String route,
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
  bool? enabled,
}) async {
  if (!miauyomiHistoryEnabled || !current()) {
    throw StateError('Monitor indisponível.');
  }
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    if (!current() ||
        cloud.userId != ownerId ||
        cloud.oauth == null ||
        cloud.session?['oauth_client_id'] != cloud.oauth!.clientId) {
      throw StateError('Conta Miau indisponível.');
    }
    final headers = await cloud.headers(expectedUser: ownerId);
    if (!current()) throw StateError('Conta alterada.');
    final response = await IntegrationHttp(client, const Duration(seconds: 20))
        .post(
          Uri.parse('$cloudUrl/rest/v1/rpc/$route'),
          headers: headers,
          body: jsonEncode({
            'p_record_id': entry.id,
            'p_incarnation_id': entry.incarnationId,
            'p_identity': MiauyomiChapterHistory.identity(entry),
            if (enabled != null) 'p_enabled': enabled,
          }),
        );
    await cloud.requireAccount(expectedUser: ownerId);
    if (!current() ||
        cloud.session?['oauth_client_id'] != cloud.oauth!.clientId ||
        response.statusCode != 200 ||
        response.bodyBytes.length > 128 * 1024) {
      throw StateError('Monitor indisponível.');
    }
    return response.bodyBytes.isEmpty ? null : jsonDecode(response.body);
  } finally {
    client.close();
  }
}

/// Read only on explicit expansion, never from an app-wide scan.
Future<MiauyomiHistoryResult?> fetchMiauyomiHistory({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
}) async {
  final payload = await _callMonitor(
    route: 'miauboxd_miauyomi_history_v1',
    entry: entry,
    ownerId: ownerId,
    current: current,
  );
  if (payload == null) return null;
  return MiauyomiHistoryResult.parse(payload, ownerId: ownerId, entry: entry);
}

Future<MiauyomiMonitoring> updateMiauyomiMonitoring({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
  bool? enabled,
}) async {
  final payload = await _callMonitor(
    route: 'miauboxd_miauyomi_work_consent_v1',
    entry: entry,
    ownerId: ownerId,
    current: current,
    enabled: enabled,
  );
  return switch (payload) {
    'disabled' => MiauyomiMonitoring.disabled,
    'pending' => MiauyomiMonitoring.pending,
    'linked' => MiauyomiMonitoring.linked,
    _ => throw const FormatException('Estado do monitor inválido.'),
  };
}

class MiauyomiChapterHistoryPanel extends StatefulWidget {
  const MiauyomiChapterHistoryPanel({
    super.key,
    required this.entry,
    required this.ownerId,
    required this.current,
  });
  final MediaEntry entry;
  final String ownerId;
  final bool Function() current;

  @override
  State<MiauyomiChapterHistoryPanel> createState() =>
      _MiauyomiChapterHistoryPanelState();
}

class _MiauyomiChapterHistoryPanelState
    extends State<MiauyomiChapterHistoryPanel> {
  int _epoch = 0;
  bool _open = false;
  bool _busy = false;
  bool _failed = false;
  MiauyomiMonitoring? _monitoring;
  MiauyomiHistoryResult? _result;

  @override
  void dispose() {
    _epoch++;
    _result?.history.dispose();
    super.dispose();
  }

  void _changed(bool open) {
    _epoch++;
    setState(() {
      _open = open;
      _result?.history.dispose();
      _result = null;
      _monitoring = null;
      _failed = false;
      _busy = false;
    });
    if (open) _refresh();
  }

  Future<void> _refresh({bool? enabled}) async {
    if (_busy || !_open || !widget.current()) return;
    final epoch = ++_epoch;
    bool current() => mounted && epoch == _epoch && widget.current();
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final monitoring = await updateMiauyomiMonitoring(
        entry: widget.entry,
        ownerId: widget.ownerId,
        current: current,
        enabled: enabled,
      );
      if (!current()) return;
      setState(() => _monitoring = monitoring);
      if (enabled != null) return;
      final result = await fetchMiauyomiHistory(
        entry: widget.entry,
        ownerId: widget.ownerId,
        current: current,
      );
      if (!current()) {
        result?.history.dispose();
        return;
      }
      setState(() {
        _result?.history.dispose();
        _result = result;
      });
    } catch (_) {
      if (current()) {
        setState(() {
          _failed = true;
          if (enabled != null) _monitoring = null;
        });
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  Future<void> _confirmChange(bool enabled) async {
    final epoch = _epoch;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          enabled ? 'Ativar monitoramento?' : 'Desativar monitoramento?',
        ),
        content: Text(
          enabled
              ? 'Você autoriza a Conta Miau a localizar esta obra no Miauyomi '
                    'e registrar os capítulos lidos após confirmar o vínculo por lá.'
              : 'A Conta Miau revogará a autorização desta obra. '
                    'Os capítulos já registrados continuarão no histórico.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(enabled ? 'Autorizar' : 'Revogar'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted && epoch == _epoch) {
      await _refresh(enabled: enabled);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MiauCloud.localAccountRevision,
    builder: (context, _, _) {
      if (!widget.current()) return const SizedBox.shrink();
      final result = _result;
      final chapters =
          result?.history.forWork(
            [widget.entry],
            activeOwner: widget.ownerId,
            id: widget.entry.id,
          ) ??
          const <MiauyomiChapterRead>[];
      final monitoring = _monitoring;
      return ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Monitoramento pelo Miauyomi'),
        onExpansionChanged: _changed,
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (monitoring != null)
            ListTile(
              title: Text(switch (monitoring) {
                MiauyomiMonitoring.disabled => 'Monitoramento desativado',
                MiauyomiMonitoring.pending => 'Aguardando vínculo no Miauyomi',
                MiauyomiMonitoring.linked => 'Monitoramento ativo',
              }),
              subtitle: monitoring == MiauyomiMonitoring.pending
                  ? const Text('Confirme o vínculo desta obra no Miauyomi.')
                  : null,
              trailing: TextButton(
                onPressed: _busy
                    ? null
                    : () => _confirmChange(
                        monitoring == MiauyomiMonitoring.disabled,
                      ),
                child: Text(
                  monitoring == MiauyomiMonitoring.disabled
                      ? 'Ativar'
                      : 'Desativar',
                ),
              ),
            ),
          if (_failed)
            ListTile(
              title: const Text('Não foi possível atualizar o monitor.'),
              trailing: TextButton(
                onPressed: _busy ? null : () => _refresh(),
                child: const Text('Tentar novamente'),
              ),
            ),
          if (result != null && chapters.isEmpty)
            const ListTile(
              title: Text('Nenhum capítulo registrado nesta obra.'),
            ),
          for (final chapter in chapters)
            ListTile(
              leading: const Icon(Icons.check_circle_outline),
              title: Text(chapter.label),
              subtitle: Text(
                'Registrado em ${MaterialLocalizations.of(context).formatShortDate(chapter.at.toLocal())}',
              ),
            ),
          if (result?.truncated == true)
            const ListTile(
              title: Text(
                'Exibindo os 100 capítulos registrados mais recentes.',
              ),
            ),
        ],
      );
    },
  );
}

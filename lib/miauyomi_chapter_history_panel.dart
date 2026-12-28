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

class MiauyomiMonitoringStatus {
  const MiauyomiMonitoringStatus(this.state, this.revision);
  final MiauyomiMonitoring state;
  final String revision;

  static MiauyomiMonitoringStatus parse(Object? payload) {
    if (payload is! Map ||
        payload['revision'] is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(payload['revision'] as String)) {
      throw const FormatException('Estado do monitor inválido.');
    }
    final state = switch (payload['state']) {
      'disabled' => MiauyomiMonitoring.disabled,
      'pending' => MiauyomiMonitoring.pending,
      'linked' => MiauyomiMonitoring.linked,
      _ => throw const FormatException('Estado do monitor inválido.'),
    };
    return MiauyomiMonitoringStatus(state, payload['revision'] as String);
  }
}

class MiauyomiConsentConflict implements Exception {
  const MiauyomiConsentConflict();
}

Future<Object?> _callMonitor({
  required String route,
  MediaEntry? entry,
  required String ownerId,
  required bool Function() current,
  Map<String, Object?>? cursor,
  bool? enabled,
  String? expectedRevision,
}) async {
  if (!miauyomiHistoryEnabled || !current()) {
    throw StateError('Monitor indisponível.');
  }
  if ((enabled == null) != (expectedRevision == null) ||
      (expectedRevision != null &&
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedRevision))) {
    throw const FormatException('Revisão do monitor inválida.');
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
          body: jsonEncode(
            entry == null
                ? {'p_cursor': cursor}
                : {
                    'p_record_id': entry.id,
                    'p_incarnation_id': entry.incarnationId,
                    'p_identity': MiauyomiChapterHistory.identity(entry),
                    'p_enabled': ?enabled,
                    'p_expected_revision': ?expectedRevision,
                  },
          ),
        );
    await cloud.requireAccount(expectedUser: ownerId);
    if (!current() ||
        cloud.session?['oauth_client_id'] != cloud.oauth!.clientId ||
        response.bodyBytes.length > 128 * 1024) {
      throw StateError('Monitor indisponível.');
    }
    if (response.statusCode == 409 && enabled != null) {
      throw const MiauyomiConsentConflict();
    }
    if (response.statusCode != 200) throw StateError('Monitor indisponível.');
    return response.bodyBytes.isEmpty ? null : jsonDecode(response.body);
  } finally {
    client.close();
  }
}

/// Read only for a work opened by its owner, never from an app-wide scan.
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

Future<MiauyomiMonitoringStatus> updateMiauyomiMonitoring({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
  bool? enabled,
  String? expectedRevision,
}) async {
  final payload = await _callMonitor(
    route: 'miauboxd_miauyomi_work_consent_v1',
    entry: entry,
    ownerId: ownerId,
    current: current,
    enabled: enabled,
    expectedRevision: expectedRevision,
  );
  return MiauyomiMonitoringStatus.parse(payload);
}

Future<MiauyomiDiaryPage> fetchMiauyomiDiary({
  required String ownerId,
  required bool Function() current,
  Map<String, Object?>? cursor,
}) async {
  final payload = await _callMonitor(
    route: 'miauboxd_miauyomi_diary_v1',
    ownerId: ownerId,
    current: current,
    cursor: cursor,
  );
  return MiauyomiDiaryPage.parse(payload, ownerId);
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
  bool _busy = false;
  bool _failed = false;
  MiauyomiMonitoringStatus? _monitoring;
  bool _conflict = false;
  MiauyomiHistoryResult? _result;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    _epoch++;
    _result?.history.dispose();
    super.dispose();
  }

  void _changed(bool open) {
    // Keep the last verified summary when the drawer is collapsed.
    if (open && !_busy) _refresh();
  }

  Future<void> _refresh({bool? enabled, String? expectedRevision}) async {
    if (_busy || !widget.current()) return;
    if (enabled != null && expectedRevision == null) return;
    final epoch = ++_epoch;
    bool current() => mounted && epoch == _epoch && widget.current();
    setState(() {
      _busy = true;
      _failed = false;
      _conflict = false;
    });
    try {
      final monitoring = await updateMiauyomiMonitoring(
        entry: widget.entry,
        ownerId: widget.ownerId,
        current: current,
        enabled: enabled,
        expectedRevision: expectedRevision,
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
    } on MiauyomiConsentConflict {
      if (current()) {
        setState(() {
          _conflict = true;
          _monitoring = null;
        });
      }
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
    final observed = _monitoring;
    if (observed == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        actionsOverflowButtonSpacing: 8,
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
    if (confirmed == true &&
        mounted &&
        epoch == _epoch &&
        identical(observed, _monitoring)) {
      await _refresh(enabled: enabled, expectedRevision: observed.revision);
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
      final monitoring = _monitoring?.state;
      final progress = chapters.isEmpty ? null : result?.progress;
      final maximum = progress?.maxChapterNumber;
      final latest = progress?.latestChapterLabel;
      final maximumLabel = maximum == null
          ? 'Número não informado'
          : 'Maior capítulo registrado: ${maximum.toString().replaceFirst(RegExp(r'\.0$'), '').replaceAll('.', ',')}';
      return ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Monitoramento pelo Miauyomi'),
        subtitle: progress == null
            ? null
            : Text(
                'Progresso no Miauyomi: $maximumLabel · Último: $latest',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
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
          if (_failed || _conflict)
            ListTile(
              title: Text(
                _conflict
                    ? 'O monitoramento mudou. Atualize o estado antes de decidir novamente.'
                    : 'Não foi possível atualizar o monitor.',
              ),
              trailing: TextButton(
                onPressed: _busy ? null : () => _refresh(),
                child: const Text('Atualizar estado'),
              ),
            ),
          if (result != null && chapters.isEmpty)
            const ListTile(
              title: Text('Nenhum capítulo registrado nesta obra.'),
            ),
          if (progress != null)
            ListTile(
              title: const Text('Progresso no Miauyomi'),
              subtitle: Text(
                '$maximumLabel\nÚltimo registro: $latest\n'
                'Apenas capítulos recebidos. Não altera o progresso manual.',
              ),
              trailing: IconButton(
                tooltip: 'Atualizar monitoramento',
                onPressed: _busy ? null : () => _refresh(),
                icon: const Icon(Icons.refresh),
              ),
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

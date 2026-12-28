import 'dart:async';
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

/// User-facing states, without exposing identifiers or RPC response details.
enum MiauyomiMonitorIssue implements Exception {
  legacySession,
  accountUnavailable,
  featureUnavailable,
  identityUnavailable,
  connection,
  conflict,
  unavailable;

  String get message => switch (this) {
    legacySession =>
      'Reconecte a Conta Miau para ativar. Em Ajustes › Conta Miau, '
          'toque em Reconectar Conta Miau. Sua biblioteca será preservada.',
    accountUnavailable =>
      'Não foi possível confirmar sua conta. Confira Ajustes › Conta Miau.',
    featureUnavailable =>
      'O monitoramento ainda não está disponível para esta obra.',
    identityUnavailable => 'Não foi possível confirmar a identidade da obra salva. Confira a ficha e reabra.',
    connection => 'Não foi possível consultar o monitor. Confira sua conexão e tente novamente.',
    conflict =>
      'O monitoramento mudou. Atualize o estado antes de decidir novamente.',
    unavailable => 'Não foi possível consultar o monitor. Sua biblioteca local não foi alterada.',
  };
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
    throw MiauyomiMonitorIssue.featureUnavailable;
  }
  if (entry != null && !MiauyomiChapterHistory.supports(entry)) {
    throw MiauyomiMonitorIssue.identityUnavailable;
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
    if (!current() || cloud.userId != ownerId) {
      throw MiauyomiMonitorIssue.accountUnavailable;
    }
    final oauth = cloud.oauth;
    if (oauth == null) throw MiauyomiMonitorIssue.featureUnavailable;
    final sessionClient = cloud.session?['oauth_client_id'];
    if (sessionClient == null) throw MiauyomiMonitorIssue.legacySession;
    if (sessionClient != oauth.clientId) {
      throw MiauyomiMonitorIssue.accountUnavailable;
    }
    final headers = await cloud.headers(expectedUser: ownerId);
    if (!current() ||
        cloud.userId != ownerId ||
        cloud.session?['oauth_client_id'] != oauth.clientId) {
      throw MiauyomiMonitorIssue.accountUnavailable;
    }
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
    if (!current() || cloud.session?['oauth_client_id'] != oauth.clientId) {
      throw MiauyomiMonitorIssue.accountUnavailable;
    }
    if (response.bodyBytes.length > 128 * 1024) {
      throw MiauyomiMonitorIssue.unavailable;
    }
    if (response.statusCode == 409 && enabled != null) {
      throw const MiauyomiConsentConflict();
    }
    if (response.statusCode == 401) {
      throw MiauyomiMonitorIssue.accountUnavailable;
    }
    if (response.statusCode == 403 || response.statusCode == 404) {
      throw MiauyomiMonitorIssue.featureUnavailable;
    }
    if (response.statusCode != 200) throw MiauyomiMonitorIssue.unavailable;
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

/// Compact status next to the reading actions. Only the chapter history is
/// collapsible, so activation never depends on discovering a second drawer.
class MiauyomiMonitorSummary extends StatelessWidget {
  const MiauyomiMonitorSummary({
    super.key,
    this.monitoring,
    this.issue,
    this.busy = false,
    this.onToggle,
    this.onRefresh,
  });

  final MiauyomiMonitoring? monitoring;
  final MiauyomiMonitorIssue? issue;
  final bool busy;
  final VoidCallback? onToggle;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final loading = busy || (monitoring == null && issue == null);
    return Padding(
      key: const ValueKey('miauyomi-monitor-summary'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Monitoramento pelo Miauyomi',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (monitoring != null && onRefresh != null)
                IconButton(
                  tooltip: 'Atualizar monitoramento',
                  onPressed: busy ? null : onRefresh,
                  icon: const Icon(Icons.refresh),
                ),
            ],
          ),
          if (monitoring != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(switch (monitoring!) {
                      MiauyomiMonitoring.disabled => 'Desativado',
                      MiauyomiMonitoring.pending => 'Aguardando vínculo',
                      MiauyomiMonitoring.linked => 'Ativo',
                    }),
                  ),
                ),
                TextButton(
                  onPressed: loading ? null : onToggle,
                  child: Text(
                    monitoring == MiauyomiMonitoring.disabled
                        ? 'Ativar'
                        : 'Desativar',
                  ),
                ),
              ],
            ),
          if (loading) ...[
            Semantics(
              liveRegion: true,
              child: Text(
                monitoring == null
                    ? 'Consultando monitoramento…'
                    : 'Atualizando monitoramento…',
              ),
            ),
            const SizedBox(height: 4),
            const LinearProgressIndicator(minHeight: 2),
          ] else if (issue != null) ...[
            const SizedBox(height: 4),
            Semantics(liveRegion: true, child: Text(issue!.message)),
            if (onRefresh != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: onRefresh,
                  child: const Text('Atualizar estado'),
                ),
              ),
          ] else if (monitoring == MiauyomiMonitoring.pending)
            const Text('Confirme o vínculo desta obra no Miauyomi.'),
        ],
      ),
    );
  }
}

typedef MiauyomiMonitoringRequest = Future<MiauyomiMonitoringStatus> Function({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
  bool? enabled,
  String? expectedRevision,
});

typedef MiauyomiHistoryRequest = Future<MiauyomiHistoryResult?> Function({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
});

class MiauyomiChapterHistoryPanel extends StatefulWidget {
  const MiauyomiChapterHistoryPanel({
    super.key,
    required this.entry,
    required this.ownerId,
    required this.current,
    this.loadMonitoring = updateMiauyomiMonitoring,
    this.loadHistory = fetchMiauyomiHistory,
  });
  final MediaEntry entry;
  final String ownerId;
  final bool Function() current;
  final MiauyomiMonitoringRequest loadMonitoring;
  final MiauyomiHistoryRequest loadHistory;

  @override
  State<MiauyomiChapterHistoryPanel> createState() =>
      _MiauyomiChapterHistoryPanelState();
}

class _MiauyomiChapterHistoryPanelState
    extends State<MiauyomiChapterHistoryPanel> {
  int _epoch = 0;
  bool _busy = false;
  MiauyomiMonitorIssue? _issue;
  bool _historyUnavailable = false;
  MiauyomiMonitoringStatus? _monitoring;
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

  Future<void> _refresh({bool? enabled, String? expectedRevision}) async {
    if (_busy || !widget.current()) return;
    if (enabled != null && expectedRevision == null) return;
    final epoch = ++_epoch;
    bool current() => mounted && epoch == _epoch && widget.current();
    setState(() {
      _busy = true;
      _issue = null;
      _historyUnavailable = false;
    });
    try {
      final monitoring = await widget.loadMonitoring(
        entry: widget.entry,
        ownerId: widget.ownerId,
        current: current,
        enabled: enabled,
        expectedRevision: expectedRevision,
      );
      if (!current()) return;
      setState(() => _monitoring = monitoring);
      // Only a linked work can receive chapter receipts. A secondary read
      // must never hide a status or activation proven by the first RPC.
      if (enabled != null || monitoring.state != MiauyomiMonitoring.linked) {
        return;
      }
      try {
        final result = await widget.loadHistory(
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
        if (current()) setState(() => _historyUnavailable = true);
      }
    } on MiauyomiConsentConflict {
      if (current()) _showIssue(MiauyomiMonitorIssue.conflict);
    } on MiauyomiMonitorIssue catch (issue) {
      if (current()) _showIssue(issue);
    } on TimeoutException {
      if (current()) _showIssue(MiauyomiMonitorIssue.connection);
    } on http.ClientException {
      if (current()) _showIssue(MiauyomiMonitorIssue.connection);
    } on CloudFailure {
      if (current()) _showIssue(MiauyomiMonitorIssue.accountUnavailable);
    } catch (_) {
      if (current()) _showIssue(MiauyomiMonitorIssue.unavailable);
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _showIssue(MiauyomiMonitorIssue issue) {
    // A failed read or mutation is not proof of a current consent state.
    // Keep previously received chapters, but do not offer a stale mutation.
    setState(() {
      _issue = issue;
      _monitoring = null;
    });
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
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MiauyomiMonitorSummary(
            monitoring: monitoring,
            issue: _issue,
            busy: _busy,
            onToggle: monitoring == null
                ? null
                : () =>
                      _confirmChange(monitoring == MiauyomiMonitoring.disabled),
            onRefresh: () => _refresh(),
          ),
          if (_historyUnavailable)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Não foi possível consultar os capítulos registrados. '
                'Atualize o monitoramento para tentar novamente.',
              ),
            ),
          if (!_historyUnavailable &&
              result != null &&
              chapters.isEmpty &&
              monitoring == MiauyomiMonitoring.linked)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Nenhum capítulo recebido ainda.'),
            ),
          if (chapters.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('Capítulos registrados'),
              subtitle: progress == null
                  ? null
                  : Text(
                      '$maximumLabel · Último: $latest',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
              children: [
                const Text(
                  'Apenas capítulos recebidos. Não altera o progresso manual.',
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
            ),
        ],
      );
    },
  );
}

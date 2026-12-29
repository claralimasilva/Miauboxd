import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';
import 'miau_spacing.dart';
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

class MiauyomiCatalogRevisionConflict implements Exception {
  const MiauyomiCatalogRevisionConflict();
}

class MiauyomiChaptersRouteUnavailable implements Exception {
  const MiauyomiChaptersRouteUnavailable();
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
  int? expectedCatalogRevision,
  int? offset,
  int? limit,
}) async {
  if (!miauyomiHistoryEnabled || !current()) {
    throw StateError('Monitor indisponível.');
  }
  if (entry != null && !MiauyomiChapterHistory.supports(entry)) {
    throw MiauyomiMonitorIssue.identityUnavailable;
  }
  if ((enabled == null) != (expectedRevision == null) ||
      (expectedRevision != null &&
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedRevision))) {
    throw const FormatException('Revisão do monitor inválida.');
  }
  if ((expectedCatalogRevision != null && expectedCatalogRevision < 0) ||
      (offset != null && offset < 0) ||
      (limit != null && (limit < 1 || limit > 100))) {
    throw const FormatException('Paginação do monitor inválida.');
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
                    'p_expected_revision':
                        ?(expectedRevision ?? expectedCatalogRevision),
                    'p_offset': ?offset,
                    'p_limit': ?limit,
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
    if (response.statusCode == 409 && expectedCatalogRevision != null) {
      throw const MiauyomiCatalogRevisionConflict();
    }
    if (response.statusCode == 404 &&
        route == 'miauboxd_miauyomi_chapters_v1') {
      throw const MiauyomiChaptersRouteUnavailable();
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

/// Read paginated chapter catalog + completion receipts under one consistent revision.
Future<MiauyomiChaptersPage?> fetchMiauyomiChapters({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
  int? expectedRevision,
  int offset = 0,
  int limit = 100,
}) async {
  final payload = await _callMonitor(
    route: 'miauboxd_miauyomi_chapters_v1',
    entry: entry,
    ownerId: ownerId,
    current: current,
    expectedCatalogRevision: expectedRevision,
    offset: offset,
    limit: limit,
  );
  if (payload == null) return null;
  return MiauyomiChaptersPage.parse(payload, ownerId: ownerId, entry: entry);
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

/// Compact status next to the reading actions. Only the chapter drawer is
/// collapsible, so activation never depends on discovering a second drawer.
class MiauyomiMonitorSummary extends StatelessWidget {
  const MiauyomiMonitorSummary({
    super.key,
    this.monitoring,
    this.issue,
    this.busy = false,
    this.publicUrl,
    this.onToggle,
    this.onRefresh,
    this.onOpenUrl,
    this.onCopyLink,
    this.onTrackPrivately,
    this.onRemove,
  });

  final MiauyomiMonitoring? monitoring;
  final MiauyomiMonitorIssue? issue;
  final bool busy;
  final Uri? publicUrl;
  final VoidCallback? onToggle;
  final VoidCallback? onRefresh;
  final VoidCallback? onOpenUrl;
  final VoidCallback? onCopyLink;
  final VoidCallback? onTrackPrivately;
  final VoidCallback? onRemove;

  bool get _hasMenu =>
      publicUrl != null || onTrackPrivately != null || onRemove != null;

  @override
  Widget build(BuildContext context) {
    final loading = busy || (monitoring == null && issue == null);
    final colors = Theme.of(context).colorScheme;
    final canRemove =
        onRemove != null &&
        monitoring != null &&
        monitoring != MiauyomiMonitoring.disabled;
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
                  'Monitoramento pelo Miauyomi [BETA]',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (monitoring != null && onRefresh != null)
                IconButton(
                  tooltip: 'Atualizar monitoramento',
                  onPressed: busy ? null : onRefresh,
                  icon: const Icon(Icons.refresh),
                ),
              if (_hasMenu)
                PopupMenuButton<String>(
                  key: const ValueKey('miauyomi-monitor-menu'),
                  tooltip: 'Opções do monitoramento',
                  enabled: !busy,
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (value) {
                    switch (value) {
                      case 'open_browser':
                        onOpenUrl?.call();
                      case 'copy_link':
                        onCopyLink?.call();
                      case 'track_private':
                        onTrackPrivately?.call();
                      case 'remove':
                        onRemove?.call();
                    }
                  },
                  itemBuilder: (context) => [
                    if (publicUrl != null) ...[
                      const PopupMenuItem(
                        value: 'open_browser',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.open_in_new_rounded),
                          title: Text('Abrir no navegador'),
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'copy_link',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.copy_rounded),
                          title: Text('Copiar link'),
                        ),
                      ),
                    ],
                    if (onTrackPrivately != null)
                      const PopupMenuItem(
                        value: 'track_private',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.visibility_off_outlined),
                          title: Text('Rastrear privadamente'),
                        ),
                      ),
                    if (canRemove)
                      PopupMenuItem(
                        value: 'remove',
                        child: ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.delete_outline_rounded,
                            color: colors.error,
                          ),
                          title: Text(
                            'Remover',
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                      ),
                  ],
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

typedef MiauyomiChaptersRequest = Future<MiauyomiChaptersPage?> Function({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
  int? expectedRevision,
  int offset,
  int limit,
});

enum _ChapterFilter { all, unread, read }

String _formatChapterNumber(double number) =>
    number.toString().replaceFirst(RegExp(r'\.0$'), '').replaceAll('.', ',');

String _chapterDisplayTitle(MiauyomiCatalogChapter chapter) {
  final number = chapter.chapterNumber;
  if (number == null) return chapter.label;
  final formatted = _formatChapterNumber(number);
  final dotNumber = number.toString().replaceFirst(RegExp(r'\.0$'), '');
  final lower = chapter.label.toLowerCase();
  if (lower.contains(formatted.toLowerCase()) ||
      lower.contains(dotNumber.toLowerCase())) {
    return chapter.label;
  }
  return 'Cap. $formatted · ${chapter.label}';
}

class MiauyomiChapterHistoryPanel extends StatefulWidget {
  const MiauyomiChapterHistoryPanel({
    super.key,
    required this.entry,
    required this.ownerId,
    required this.current,
    this.loadMonitoring = updateMiauyomiMonitoring,
    this.loadHistory = fetchMiauyomiHistory,
    this.loadChapters,
    this.onOpenUrl,
    this.onCopyLink,
  });
  final MediaEntry entry;
  final String ownerId;
  final bool Function() current;
  final MiauyomiMonitoringRequest loadMonitoring;
  final MiauyomiHistoryRequest loadHistory;
  final MiauyomiChaptersRequest? loadChapters;
  final Future<bool> Function(Uri url)? onOpenUrl;
  final Future<void> Function(Uri url)? onCopyLink;

  @override
  State<MiauyomiChapterHistoryPanel> createState() =>
      _MiauyomiChapterHistoryPanelState();
}

class _MiauyomiChapterHistoryPanelState
    extends State<MiauyomiChapterHistoryPanel> {
  int _epoch = 0;
  bool _busy = false;
  bool _loadingMore = false;
  bool _expanded = false;
  bool _revisionReloaded = false;
  _ChapterFilter _filter = _ChapterFilter.all;
  MiauyomiMonitorIssue? _issue;
  bool _historyUnavailable = false;
  MiauyomiMonitoringStatus? _monitoring;
  MiauyomiChaptersPage? _page;
  List<MiauyomiCatalogChapter> _chapters = const [];

  bool get _useCatalogRoute =>
      widget.loadChapters != null ||
      identical(widget.loadHistory, fetchMiauyomiHistory);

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
    super.dispose();
  }

  Future<MiauyomiChaptersPage?> _fetchPage({
    required bool Function() current,
    required bool linkActive,
    int? expectedRevision,
    int offset = 0,
  }) async {
    if (_useCatalogRoute) {
      final loader = widget.loadChapters ?? fetchMiauyomiChapters;
      try {
        return await loader(
          entry: widget.entry,
          ownerId: widget.ownerId,
          current: current,
          expectedRevision: expectedRevision,
          offset: offset,
          limit: 100,
        );
      } on MiauyomiChaptersRouteUnavailable {
        if (offset > 0) return null;
      }
    }
    final legacy = await widget.loadHistory(
      entry: widget.entry,
      ownerId: widget.ownerId,
      current: current,
    );
    if (legacy == null) return null;
    try {
      return MiauyomiChaptersPage.fromLegacyHistory(
        legacy,
        entry: widget.entry,
        ownerId: widget.ownerId,
        linkActive: linkActive,
      );
    } finally {
      legacy.history.dispose();
    }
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
      _revisionReloaded = false;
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
      // Only a linked work fetches chapters automatically. A secondary read
      // must never hide a status or activation proven by the first RPC.
      if (enabled != null || monitoring.state != MiauyomiMonitoring.linked) {
        return;
      }
      try {
        final page = await _fetchPage(
          current: current,
          linkActive: monitoring.state == MiauyomiMonitoring.linked,
        );
        if (!current()) return;
        setState(() {
          _page = page;
          _chapters = page?.chapters ?? const [];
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

  Future<void> _loadMoreChapters() async {
    final page = _page;
    if (_busy ||
        _loadingMore ||
        page == null ||
        !page.hasMore ||
        page.nextOffset == null ||
        !widget.current()) {
      return;
    }
    final epoch = _epoch;
    bool current() => mounted && epoch == _epoch && widget.current();
    setState(() {
      _loadingMore = true;
      _historyUnavailable = false;
      _revisionReloaded = false;
    });
    try {
      final next = await _fetchPage(
        current: current,
        linkActive: _monitoring?.state == MiauyomiMonitoring.linked,
        expectedRevision: page.catalogRevision,
        offset: page.nextOffset!,
      );
      if (!current() || next == null) return;
      final merged = [..._chapters, ...next.chapters];
      setState(() {
        _page = next;
        _chapters = List.unmodifiable(merged);
      });
    } on MiauyomiCatalogRevisionConflict {
      if (!current()) return;
      try {
        final fresh = await _fetchPage(
          current: current,
          linkActive: _monitoring?.state == MiauyomiMonitoring.linked,
          offset: 0,
        );
        if (!current()) return;
        setState(() {
          _page = fresh;
          _chapters = fresh?.chapters ?? const [];
          _revisionReloaded = true;
        });
      } catch (_) {
        if (current()) setState(() => _historyUnavailable = true);
      }
    } catch (_) {
      if (current()) setState(() => _historyUnavailable = true);
    } finally {
      if (current()) setState(() => _loadingMore = false);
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
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        title: Text(
          enabled ? 'Ativar monitoramento?' : 'Desativar monitoramento?',
        ),
        content: Text(
          enabled
              ? 'Você autoriza a Conta Miau a localizar esta obra no Miauyomi '
                    'e sincronizar os capítulos após confirmar o vínculo por lá.'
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

  Widget _buildChaptersDrawer(BuildContext context, MiauyomiChaptersPage page) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final localizations = MaterialLocalizations.of(context);
    final progress = page.progress;
    final total = progress.totalChapters;
    final read = progress.readChapters;
    final unread = progress.unreadChapters;
    final ratio = total > 0 ? (read / total).clamp(0.0, 1.0) : 0.0;
    final filtered = switch (_filter) {
      _ChapterFilter.all => _chapters,
      _ChapterFilter.unread => _chapters.where((c) => !c.isRead).toList(),
      _ChapterFilter.read => _chapters.where((c) => c.isRead).toList(),
    };
    final summaryText = total > 0
        ? '$read/$total lidos · $unread pendentes'
        : 'Nenhum capítulo sincronizado ainda';
    final extraDetails = <String>[
      if (progress.maxChapterNumber != null)
        'Maior capítulo: ${_formatChapterNumber(progress.maxChapterNumber!)}',
      if (page.updatedAt != null)
        'Atualizado em ${localizations.formatShortDate(page.updatedAt!.toLocal())}',
    ];

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Card(
        key: const ValueKey('miauyomi-chapters-drawer'),
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              key: const ValueKey('miauyomi-chapters-drawer-toggle'),
              title: const Text('Capítulos'),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(summaryText),
                  if (total > 0) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        key: const ValueKey('miauyomi-chapters-progress'),
                        value: ratio,
                        minHeight: 4,
                      ),
                    ),
                  ],
                  if (extraDetails.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      extraDetails.join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
              trailing: Icon(
                _expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
              onTap: () => setState(() => _expanded = !_expanded),
            ),
            if (_expanded) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Apenas capítulos do Miauyomi. Não altera seu progresso manual.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: MiauSpacing.buttonGap,
                      runSpacing: MiauSpacing.buttonGap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ChoiceChip(
                          label: Text('Todos ($total)'),
                          selected: _filter == _ChapterFilter.all,
                          onSelected: (_) =>
                              setState(() => _filter = _ChapterFilter.all),
                        ),
                        ChoiceChip(
                          label: Text('Pendentes ($unread)'),
                          selected: _filter == _ChapterFilter.unread,
                          onSelected: (_) =>
                              setState(() => _filter = _ChapterFilter.unread),
                        ),
                        ChoiceChip(
                          label: Text('Lidos ($read)'),
                          selected: _filter == _ChapterFilter.read,
                          onSelected: (_) =>
                              setState(() => _filter = _ChapterFilter.read),
                        ),
                        OutlinedButton.icon(
                          onPressed: (_busy || _loadingMore)
                              ? null
                              : () => _refresh(),
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('Atualizar'),
                        ),
                      ],
                    ),
                    if (_revisionReloaded) ...[
                      const SizedBox(height: 8),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          'O catálogo foi atualizado e recarregado.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.primary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Text(
                    total == 0
                        ? 'Nenhum capítulo sincronizado ainda. Abra a obra no Miauyomi ou atualize em instantes.'
                        : _filter == _ChapterFilter.unread
                        ? 'Nenhum capítulo pendente nesta lista.'
                        : 'Nenhum capítulo lido nesta lista.',
                  ),
                )
              else
                for (final chapter in filtered)
                  ListTile(
                    key: ValueKey('miauyomi-chapter-${chapter.position}'),
                    dense: true,
                    title: Text(_chapterDisplayTitle(chapter)),
                    subtitle: Text(switch (chapter.readSource) {
                      MiauyomiChapterReadSource.event =>
                        'Lido · Registrado em ${localizations.formatShortDate(chapter.recordedAt!.toLocal())}',
                      MiauyomiChapterReadSource.imported => 'Lido',
                      MiauyomiChapterReadSource.unread => 'Pendente',
                    }),
                    trailing: Semantics(
                      label: chapter.isRead
                          ? 'Capítulo lido'
                          : 'Capítulo pendente',
                      child: Tooltip(
                        message: chapter.isRead ? 'Lido' : 'Pendente',
                        child: Icon(
                          chapter.isRead
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          color: chapter.isRead
                              ? colors.primary
                              : colors.outline,
                        ),
                      ),
                    ),
                  ),
              if (_loadingMore)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (page.hasMore)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: OutlinedButton(
                    onPressed: (_busy || _loadingMore)
                        ? null
                        : _loadMoreChapters,
                    child: const Text('Carregar mais capítulos'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openPublicUrl(Uri url) async {
    bool opened = false;
    try {
      opened =
          await (widget.onOpenUrl?.call(url) ??
              launchUrl(url, mode: LaunchMode.externalApplication));
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Não foi possível abrir o link no navegador.'),
        ),
      );
    }
  }

  Future<void> _copyPublicLink(Uri url) async {
    try {
      if (widget.onCopyLink != null) {
        await widget.onCopyLink!(url);
      } else {
        await Clipboard.setData(ClipboardData(text: url.toString()));
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Link público copiado.')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível copiar o link.')),
      );
    }
  }

  Future<void> _handleTrackPrivately() async {
    final monitoring = _monitoring?.state;
    if (monitoring == null) return;
    if (monitoring == MiauyomiMonitoring.disabled) {
      await _confirmChange(true);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rastreamento privado ativo'),
        content: const Text(
          'O monitoramento pelo Miauyomi é privado desta conta e desta obra. '
          'Capítulos e progresso não aparecem no perfil público nem no feed, '
          'e o progresso manual continua independente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MiauCloud.localAccountRevision,
    builder: (context, _, _) {
      if (!widget.current()) return const SizedBox.shrink();
      final monitoring = _monitoring?.state;
      final page = _page;
      final publicUrl = verifiablePublicMangaUrl(widget.entry);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MiauyomiMonitorSummary(
            monitoring: monitoring,
            issue: _issue,
            busy: _busy,
            publicUrl: publicUrl,
            onToggle: monitoring == null
                ? null
                : () =>
                      _confirmChange(monitoring == MiauyomiMonitoring.disabled),
            onRefresh: () => _refresh(),
            onOpenUrl: publicUrl == null
                ? null
                : () => _openPublicUrl(publicUrl),
            onCopyLink: publicUrl == null
                ? null
                : () => _copyPublicLink(publicUrl),
            onTrackPrivately: monitoring == null ? null : _handleTrackPrivately,
            onRemove:
                monitoring == null || monitoring == MiauyomiMonitoring.disabled
                ? null
                : () => _confirmChange(false),
          ),
          if (_historyUnavailable)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Não foi possível consultar os capítulos registrados. '
                    'Atualize o monitoramento para tentar novamente.',
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _refresh(),
                    child: const Text('Tentar novamente'),
                  ),
                ],
              ),
            ),
          if (page != null)
            _buildChaptersDrawer(context, page)
          else if (!_historyUnavailable &&
              !_busy &&
              monitoring == MiauyomiMonitoring.linked)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('Nenhum capítulo recebido ainda.'),
            ),
        ],
      );
    },
  );
}

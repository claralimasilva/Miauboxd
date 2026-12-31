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

class MiauyomiLogicalChaptersRouteUnavailable implements Exception {
  const MiauyomiLogicalChaptersRouteUnavailable();
}

bool isMiauyomiMissingChaptersRoute(int status, String body, String route) {
  const routes = {
    'miauboxd_miauyomi_chapters_v1',
    'miauboxd_miauyomi_chapters_v2',
  };
  if (status != 404 || !routes.contains(route)) return false;
  try {
    final payload = jsonDecode(body);
    if (payload is! Map || payload['code'] != 'PGRST202') return false;
    final message = payload['message'];
    return message is String &&
        message.startsWith('Could not find the function public.$route(') &&
        message.contains('schema cache');
  } catch (_) {
    return false;
  }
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
  String? expectedProgressDigest,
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
      (limit != null && (limit < 1 || limit > 100)) ||
      (expectedProgressDigest != null &&
          (route != 'miauboxd_miauyomi_chapters_v2' ||
              !RegExp(r'^[0-9a-f]{64}$').hasMatch(expectedProgressDigest))) ||
      (route == 'miauboxd_miauyomi_chapters_v2' &&
          (offset ?? 0) > 0 &&
          (expectedCatalogRevision == null ||
              expectedProgressDigest == null))) {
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
                    'p_expected_progress_digest': ?expectedProgressDigest,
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
    if (response.statusCode == 409 &&
        (expectedCatalogRevision != null || expectedProgressDigest != null)) {
      throw const MiauyomiCatalogRevisionConflict();
    }
    if (response.statusCode == 404 &&
        isMiauyomiMissingChaptersRoute(
          response.statusCode,
          response.body,
          route,
        )) {
      if (route == 'miauboxd_miauyomi_chapters_v2') {
        throw const MiauyomiLogicalChaptersRouteUnavailable();
      }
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

Future<MiauyomiChaptersPage?> fetchMiauyomiLogicalChapters({
  required MediaEntry entry,
  required String ownerId,
  required bool Function() current,
  int? expectedRevision,
  String? expectedProgressDigest,
  int offset = 0,
  int limit = 100,
}) async {
  final payload = await _callMonitor(
    route: 'miauboxd_miauyomi_chapters_v2',
    entry: entry,
    ownerId: ownerId,
    current: current,
    expectedCatalogRevision: expectedRevision,
    expectedProgressDigest: expectedProgressDigest,
    offset: offset,
    limit: limit,
  );
  if (payload == null) return null;
  return MiauyomiChaptersPage.parseLogical(
    payload,
    ownerId: ownerId,
    entry: entry,
  );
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

typedef MiauyomiLogicalChaptersRequest =
    Future<MiauyomiChaptersPage?> Function({
      required MediaEntry entry,
      required String ownerId,
      required bool Function() current,
      int? expectedRevision,
      String? expectedProgressDigest,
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

/// Presents the already mounted chapter panel's monitor controls on demand.
/// A route captures one binding token, never a replacement work or account.
class MiauyomiMonitorActionsController {
  Object? _token;
  Object? _boundIdentity;
  bool Function()? _current;
  Widget Function(BuildContext)? _summary;
  bool _disposed = false;
  ValueNotifier<int>? _routeUpdates;

  void _bind(
    Object token,
    Object identity,
    bool Function() current,
    Widget Function(BuildContext) summary,
  ) {
    if (_disposed) return;
    _token = token;
    _boundIdentity = identity;
    _current = current;
    _summary = summary;
  }

  void _unbind(Object token) {
    if (!identical(token, _token)) return;
    _token = null;
    _boundIdentity = null;
    _current = null;
    _summary = null;
    _notifyAfterFrame();
  }

  // The route owns the notifier until it closes. It remains able to report
  // that a panel was unmounted even if the enclosing EntryDialog was disposed.
  void _notifyAfterFrame() {
    final route = _routeUpdates;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(route, _routeUpdates)) route.value++;
    });
  }

  void _changed(Object token) {
    final route = _routeUpdates;
    if (!_disposed && identical(token, _token) && route != null) {
      route.value++;
    }
  }

  Future<void> open(
    BuildContext context, {
    required MiauyomiChapterHistoryPanel expected,
  }) async {
    if (_disposed || _routeUpdates != null) return;
    final expectedIdentity = _monitorPanelIdentity(expected);
    final captured = _boundIdentity == expectedIdentity ? _token : null;
    final route = ValueNotifier<int>(0);
    _routeUpdates = route;
    final page = MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('Miauyomi [BETA]')),
        body: SafeArea(
          child: AnimatedBuilder(
            animation: Listenable.merge([
              route,
              MiauCloud.localAccountRevision,
            ]),
            builder: (context, _) {
              if (_disposed ||
                  captured == null ||
                  !identical(captured, _token) ||
                  _current?.call() != true) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Monitoramento indisponível. Volte à ficha da obra.',
                  ),
                );
              }
              return SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: _summary!(context),
              );
            },
          ),
        ),
      ),
    );
    try {
      await Navigator.of(context).push<void>(page);
      await page.completed;
    } finally {
      _routeUpdates = null;
      route.dispose();
    }
  }

  void dispose() {
    _token = null;
    _boundIdentity = null;
    _current = null;
    _summary = null;
    _disposed = true;
    _notifyAfterFrame();
  }
}

/// Optional presentation scope. Without it, existing panel callers retain
/// the original combined summary and chapter drawer.
class MiauyomiMonitorActionsScope extends InheritedWidget {
  const MiauyomiMonitorActionsScope({
    super.key,
    required this.controller,
    required this.current,
    required super.child,
  });

  final MiauyomiMonitorActionsController controller;
  final bool Function() current;

  static MiauyomiMonitorActionsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MiauyomiMonitorActionsScope>();

  @override
  bool updateShouldNotify(MiauyomiMonitorActionsScope oldWidget) =>
      !identical(controller, oldWidget.controller) ||
      current != oldWidget.current;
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
    this.loadLogicalChapters,
    this.onOpenUrl,
    this.onCopyLink,
  });
  final MediaEntry entry;
  final String ownerId;
  final bool Function() current;
  final MiauyomiMonitoringRequest loadMonitoring;
  final MiauyomiHistoryRequest loadHistory;
  final MiauyomiChaptersRequest? loadChapters;
  final MiauyomiLogicalChaptersRequest? loadLogicalChapters;
  final Future<bool> Function(Uri url)? onOpenUrl;
  final Future<void> Function(Uri url)? onCopyLink;

  @override
  State<MiauyomiChapterHistoryPanel> createState() =>
      _MiauyomiChapterHistoryPanelState();
}

Object _monitorPanelIdentity(MiauyomiChapterHistoryPanel panel) => (
  panel.ownerId,
  panel.entry.id,
  panel.entry.incarnationId,
  MiauyomiChapterHistory.editionIdentity(panel.entry),
);

class _MiauyomiChapterHistoryPanelState
    extends State<MiauyomiChapterHistoryPanel>
    with WidgetsBindingObserver {
  bool _backgrounded = false;
  bool _refreshOnReturn = false;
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
  MiauyomiMonitorActionsController? _actionsController;
  Object _actionsToken = Object();
  int? _actionsAccountRevision;
  Object? _actionsIdentity;
  bool Function()? _actionsHostCurrent;

  Object get _identity => _monitorPanelIdentity(widget);

  bool _actionsCurrent(Object token) =>
      mounted &&
      identical(token, _actionsToken) &&
      _actionsIdentity == _identity &&
      _actionsAccountRevision == MiauCloud.localAccountRevision.value &&
      _actionsHostCurrent?.call() == true &&
      widget.current();

  bool get _currentWork => _actionsController == null
      ? mounted && widget.current()
      : _actionsCurrent(_actionsToken);

  void _bindActions(MiauyomiMonitorActionsController? controller) {
    _actionsController?._unbind(_actionsToken);
    _actionsController = controller;
    _actionsToken = Object();
    _actionsIdentity = _identity;
    _actionsAccountRevision = MiauCloud.localAccountRevision.value;
    final token = _actionsToken;
    controller?._bind(
      token,
      _identity,
      () => _actionsCurrent(token),
      (context) => _buildMonitorSummary(context, actionToken: token),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = MiauyomiMonitorActionsScope.maybeOf(context);
    _actionsHostCurrent = scope?.current;
    final controller = scope?.controller;
    if (!identical(controller, _actionsController)) {
      _bindActions(controller);
    }
  }

  @override
  void didUpdateWidget(covariant MiauyomiChapterHistoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_actionsController != null && _actionsIdentity != _identity) {
      // Even an unkeyed caller cannot reuse a previous edition's projection.
      _epoch++;
      _busy = false;
      _loadingMore = false;
      _expanded = false;
      _revisionReloaded = false;
      _filter = _ChapterFilter.all;
      _issue = null;
      _historyUnavailable = false;
      _monitoring = null;
      _page = null;
      _chapters = const [];
      _bindActions(_actionsController);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }
  }

  void _update(VoidCallback change) {
    setState(change);
    _actionsController?._changed(_actionsToken);
  }

  bool get _useCatalogRoute =>
      widget.loadLogicalChapters != null ||
      widget.loadChapters != null ||
      identical(widget.loadHistory, fetchMiauyomiHistory);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgrounded = true;
    }
    if (state != AppLifecycleState.resumed || !_backgrounded) return;
    _backgrounded = false;
    _refreshOnReturn = true;
    _drainReturnRefresh();
  }

  void _drainReturnRefresh() {
    if (!_refreshOnReturn ||
        !_currentWork ||
        _busy ||
        _loadingMore ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _refreshOnReturn = false;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _epoch++;
    _actionsController?._unbind(_actionsToken);
    super.dispose();
  }

  Future<MiauyomiChaptersPage?> _fetchPage({
    required bool Function() current,
    required bool linkActive,
    MiauyomiChaptersPage? previous,
    int offset = 0,
  }) async {
    if (_useCatalogRoute) {
      final useLogical =
          previous?.isLogical ??
          (widget.loadLogicalChapters != null || widget.loadChapters == null);
      if (useLogical) {
        final loader =
            widget.loadLogicalChapters ?? fetchMiauyomiLogicalChapters;
        try {
          final result = await loader(
            entry: widget.entry,
            ownerId: widget.ownerId,
            current: current,
            expectedRevision: offset > 0 ? previous?.catalogRevision : null,
            expectedProgressDigest: offset > 0
                ? previous?.progressDigest
                : null,
            offset: offset,
            limit: 100,
          );
          if (result != null &&
              (!result.isLogical || result.offset != offset)) {
            throw const FormatException('Projeção lógica inválida.');
          }
          return result;
        } on MiauyomiLogicalChaptersRouteUnavailable {
          if (previous != null || offset > 0) rethrow;
          if (!current()) return null;
        }
      }
      final loader = widget.loadChapters ?? fetchMiauyomiChapters;
      try {
        final result = await loader(
          entry: widget.entry,
          ownerId: widget.ownerId,
          current: current,
          expectedRevision: offset > 0 ? previous?.catalogRevision : null,
          offset: offset,
          limit: 100,
        );
        if (result != null && (result.isLogical || result.offset != offset)) {
          throw const FormatException('Projeção de variantes inválida.');
        }
        return result;
      } on MiauyomiChaptersRouteUnavailable {
        if (previous != null || offset > 0) rethrow;
        if (!current()) return null;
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
    if (_busy || _loadingMore || !_currentWork) return;
    if (enabled != null && expectedRevision == null) return;
    final epoch = ++_epoch;
    bool current() => epoch == _epoch && _currentWork;
    _update(() {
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
      _update(() {
        _monitoring = monitoring;
        if (monitoring.state != MiauyomiMonitoring.linked) {
          _page = null;
          _chapters = const [];
        }
      });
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
        _update(() {
          _page = page;
          _chapters = page?.chapters ?? const [];
        });
      } catch (_) {
        if (current()) _update(() => _historyUnavailable = true);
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
      if (current()) {
        _update(() => _busy = false);
        _drainReturnRefresh();
      }
    }
  }

  Future<void> _loadMoreChapters() async {
    final page = _page;
    if (_busy ||
        _loadingMore ||
        page == null ||
        !page.hasMore ||
        page.nextOffset == null ||
        !_currentWork) {
      return;
    }
    final epoch = _epoch;
    bool current() => epoch == _epoch && _currentWork;
    _update(() {
      _loadingMore = true;
      _historyUnavailable = false;
      _revisionReloaded = false;
    });
    try {
      final next = await _fetchPage(
        current: current,
        linkActive: _monitoring?.state == MiauyomiMonitoring.linked,
        previous: page,
        offset: page.nextOffset!,
      );
      if (!current()) return;
      if (next == null) {
        _update(() {
          _page = null;
          _chapters = const [];
          _historyUnavailable = true;
        });
        return;
      }
      final merged = MiauyomiChaptersPage.mergeContinuation(
        page,
        _chapters,
        next,
      );
      _update(() {
        _page = next;
        _chapters = List.unmodifiable(merged);
      });
    } on MiauyomiCatalogRevisionConflict {
      if (!current()) return;
      _update(() {
        _page = null;
        _chapters = const [];
      });
      try {
        final fresh = await _fetchPage(
          current: current,
          linkActive: _monitoring?.state == MiauyomiMonitoring.linked,
          previous: page,
          offset: 0,
        );
        if (!current()) return;
        _update(() {
          _page = fresh;
          _chapters = fresh?.chapters ?? const [];
          _revisionReloaded = true;
        });
      } catch (_) {
        if (current()) _update(() => _historyUnavailable = true);
      }
    } catch (_) {
      if (current()) _update(() => _historyUnavailable = true);
    } finally {
      if (current()) {
        _update(() => _loadingMore = false);
        _drainReturnRefresh();
      }
    }
  }

  void _showIssue(MiauyomiMonitorIssue issue) {
    // A failed read or mutation is not proof of a current consent state.
    // Keep previously received chapters, but do not offer a stale mutation.
    _update(() {
      _issue = issue;
      _monitoring = null;
    });
  }

  Future<void> _confirmChange(bool enabled) async {
    if (!_currentWork) return;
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
        _currentWork &&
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
    final summaryText = total == 0
        ? 'Nenhum capítulo sincronizado ainda'
        : page.catalogRevision == 0
        ? '$read registros de leitura'
        : page.isLogical
        ? '$read/$total lidos · $unread pendentes'
        : '$read/$total variantes lidas · $unread pendentes';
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
              onTap: () => _update(() => _expanded = !_expanded),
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
                              _update(() => _filter = _ChapterFilter.all),
                        ),
                        ChoiceChip(
                          label: Text('Pendentes ($unread)'),
                          selected: _filter == _ChapterFilter.unread,
                          onSelected: (_) =>
                              _update(() => _filter = _ChapterFilter.unread),
                        ),
                        ChoiceChip(
                          label: Text('Lidos ($read)'),
                          selected: _filter == _ChapterFilter.read,
                          onSelected: (_) =>
                              _update(() => _filter = _ChapterFilter.read),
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
                    key: ValueKey('miauyomi-chapter-${chapter.displayKey}'),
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
    if (!_currentWork) return;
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
    if (!_currentWork) return;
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
    if (!_currentWork) return;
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

  Widget _buildMonitorSummary(BuildContext _, {Object? actionToken}) {
    final monitoring = _monitoring?.state;
    final publicUrl = verifiablePublicMangaUrl(widget.entry);
    bool allowed() =>
        actionToken == null ? _currentWork : _actionsCurrent(actionToken);
    // Even a tap on a stale route's last rendered button cannot target a new
    // binding that has replaced this route's token.
    return MiauyomiMonitorSummary(
      monitoring: monitoring,
      issue: _issue,
      busy: _busy || _loadingMore,
      publicUrl: publicUrl,
      onToggle: monitoring == null
          ? null
          : () {
              if (allowed()) {
                _confirmChange(monitoring == MiauyomiMonitoring.disabled);
              }
            },
      onRefresh: () {
        if (allowed()) _refresh();
      },
      onOpenUrl: publicUrl == null
          ? null
          : () {
              if (allowed()) _openPublicUrl(publicUrl);
            },
      onCopyLink: publicUrl == null
          ? null
          : () {
              if (allowed()) _copyPublicLink(publicUrl);
            },
      onTrackPrivately: monitoring == null
          ? null
          : () {
              if (allowed()) _handleTrackPrivately();
            },
      onRemove: monitoring == null || monitoring == MiauyomiMonitoring.disabled
          ? null
          : () {
              if (allowed()) _confirmChange(false);
            },
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MiauCloud.localAccountRevision,
    builder: (context, _, _) {
      if (!_currentWork) {
        return const SizedBox.shrink();
      }
      final monitoring = _monitoring?.state;
      final page = _page;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_actionsController == null) _buildMonitorSummary(context),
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
          else if (_loadingMore)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(minHeight: 2),
            )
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

import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_failure.dart';
import 'bulk_delete_page.dart';
import 'cloud_backup.dart';
import 'cloud_backup_panel.dart';
import 'library.dart';
import 'miau_accept_decline.dart';
import 'miau_spacing.dart';
import 'personal_profile.dart';
import 'profile_summary.dart';
import 'profile_library_status.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_connections_page.dart';
import 'social_profile_page.dart';
import 'social_profiles.dart';
import 'social_profile_link.dart';

import 'package:share_plus/share_plus.dart';

import 'social_hidden_works_page.dart';
import 'social_library.dart';
import 'social_remote_library.dart';
import 'social_report_button.dart';
import 'social_notifications.dart';
import 'social_notifications_page.dart';
import 'catalog_screen.dart';

const _sections = <(MediaStatus?, IconData)>[
  (MediaStatus.active, Icons.play_circle_outline),
  (MediaStatus.completed, Icons.check_circle_outline),
  (MediaStatus.planned, Icons.bookmark_border),
  (MediaStatus.paused, Icons.pause_circle_outline),
  (MediaStatus.dropped, Icons.cancel_outlined),
  (MediaStatus.notGame, Icons.apps_rounded),
  (null, Icons.favorite_border),
];

bool _matchesProfileSection(MediaEntry entry, MediaStatus? status) =>
    status == null ? entry.favorite : entry.status == status;

String _kindLabel(MediaKind kind) => switch (kind) {
  MediaKind.series => 'Séries',
  MediaKind.film => 'Filmes',
  MediaKind.anime => 'Animes',
  MediaKind.game => 'Jogos',
  MediaKind.book => 'Livros',
};

typedef ProfileBatchWorks = Future<bool> Function(
  Map<String, String> expected,
  BulkWorkSelection selection,
);

/// Identical header and library grouping for owner and visitor. The caller
/// supplies only entries authorized for that audience, never a private backup.
class SocialProfileView extends StatelessWidget {
  const SocialProfileView({
    super.key,
    required this.name,
    this.username,
    this.biography = '',
    this.avatar = 0,
    this.photoPng,
    this.entries,
    this.onOpen,
    this.unavailableMessage = 'Biblioteca não compartilhada.',
    this.remoteLibrary,
    this.counts,
    this.onFollowers,
    this.onFollowing,
    this.headerAction,
    this.usernameActions = const [],
    this.onBatchWorks,
    this.readOwnEntries,
    this.batchOwner,
  });

  final String name;
  final String? username;
  final String biography;
  final int avatar;
  final String? photoPng;
  final List<MediaEntry>? entries;
  final FutureOr<void> Function(MediaEntry)? onOpen;
  final String unavailableMessage;
  final Widget? remoteLibrary;
  final (int, int)? counts;
  final VoidCallback? onFollowers;
  final VoidCallback? onFollowing;
  final Widget? headerAction;
  final List<Widget> usernameActions;
  final ProfileBatchWorks? onBatchWorks;
  final List<MediaEntry> Function()? readOwnEntries;
  final String? Function()? batchOwner;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              SocialAvatar(index: avatar, radius: 42, photoPng: photoPng),
              const SizedBox(height: 8),
              Text(name, style: Theme.of(context).textTheme.headlineSmall),
              if (username != null)
                if (usernameActions.isEmpty)
                  Text('@$username')
                else
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: MiauSpacing.buttonGap,
                    runSpacing: MiauSpacing.buttonGap,
                    children: [Text('@$username'), ...usernameActions],
                  ),
              if (counts != null && onFollowers == null && onFollowing == null)
                Text('${counts!.$1} seguidores · ${counts!.$2} seguindo')
              else if (counts != null)
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: MiauSpacing.buttonGap,
                  children: [
                    TextButton(
                      onPressed: onFollowers,
                      child: Text('${counts!.$1} seguidores'),
                    ),
                    TextButton(
                      onPressed: onFollowing,
                      child: Text('${counts!.$2} seguindo'),
                    ),
                  ],
                ),
              if (biography.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(biography, textAlign: TextAlign.center),
              ],
              ?headerAction,
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text('Biblioteca', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      if (remoteLibrary != null)
        remoteLibrary!
      else if (entries == null)
        Text(unavailableMessage)
      else
        for (final (status, icon) in _sections)
          _ProfileStatusTile(
            status: status,
            icon: icon,
            entries: entries!
                .where((entry) => _matchesProfileSection(entry, status))
                .toList(growable: false),
            onOpen: onOpen,
            onBatchWorks: onBatchWorks,
            batchOwner: batchOwner,
            readOwnEntries: readOwnEntries == null
                ? null
                : () => readOwnEntries!()
                      .where((entry) => _matchesProfileSection(entry, status))
                      .toList(growable: false),
          ),
    ],
  );
}

class _ProfileShortcut extends StatelessWidget {
  const _ProfileShortcut({
    required this.onPressed,
    required this.icon,
    required this.label,
  });

  final VoidCallback? onPressed;
  final Widget icon;
  final Widget label;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 98,
    child: InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
              foregroundColor: Theme.of(context)
                  .colorScheme
                  .onSecondaryContainer,
              child: icon,
            ),
            const SizedBox(height: 5),
            DefaultTextStyle(
              style: Theme.of(context).textTheme.labelSmall!
                  .copyWith(fontSize: 12),
              textAlign: TextAlign.center,
              child: SizedBox(
                width: double.infinity,
                child: FittedBox(fit: BoxFit.scaleDown, child: label),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Compact, explicitly sized sync settings; no hidden expanded subtree.
class ProfileSyncOptions extends StatelessWidget {
  const ProfileSyncOptions({
    super.key,
    required this.expanded,
    required this.automatic,
    required this.busy,
    required this.publishing,
    required this.onToggle,
    required this.onAutomatic,
    required this.onSync,
  });

  final bool expanded, automatic, busy, publishing;
  final VoidCallback onToggle, onSync;
  final ValueChanged<bool> onAutomatic;

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.sync_rounded),
          title: const Text('Sincronização da biblioteca'),
          trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
          onTap: onToggle,
        ),
        if (expanded) ...[
          SwitchListTile(
            title: const Text('Sincronização automática'),
            subtitle: const Text('Reenvia alterações quando houver conexão.'),
            value: automatic,
            onChanged: busy ? null : onAutomatic,
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: OutlinedButton.icon(
              onPressed: busy ? null : onSync,
              icon: const Icon(Icons.sync_rounded),
              label: Text(publishing ? 'Sincronizando…' : 'Sincronizar agora'),
            ),
          ),
        ],
      ],
    ),
  );
}

class _ProfileStatusTile extends StatelessWidget {
  const _ProfileStatusTile({
    required this.status,
    required this.icon,
    required this.entries,
    this.onOpen,
    this.onBatchWorks,
    this.readOwnEntries,
    this.batchOwner,
  });

  final MediaStatus? status;
  final IconData icon;
  final List<MediaEntry> entries;
  final FutureOr<void> Function(MediaEntry)? onOpen;
  final ProfileBatchWorks? onBatchWorks;
  final List<MediaEntry> Function()? readOwnEntries;
  final String? Function()? batchOwner;

  @override
  Widget build(BuildContext context) => Card(
    child: ExpansionTile(
      key: PageStorageKey('profile-status-${status?.name ?? 'favorites'}'),
      leading: Icon(icon),
      title: Text(profileStatusLabel(status)),
      trailing: Text('${entries.length}'),
      children: [
        for (final kind in MediaKind.values)
          Builder(
            builder: (context) {
              final works = entries.where((e) => e.kind == kind).toList();
              return ListTile(
                title: Text(_kindLabel(kind)),
                subtitle: Text(
                  profileCategoryCount(status, kind, works.length),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  final owner = batchOwner?.call();
                  final canReadOwnEntries =
                      readOwnEntries != null && batchOwner != null;
                  final canEdit = onBatchWorks != null && canReadOwnEntries;
                  final ownerRevision = MiauCloud.localAccountRevision.value;
                  bool valid() =>
                      batchOwner?.call() == owner &&
                      MiauCloud.localAccountRevision.value == ownerRevision;
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => _ProfileWorksPage(
                        title:
                            '${profileCategoryStatus(status, kind) ?? profileStatusLabel(status)} · ${_kindLabel(kind)}',
                        works: works,
                        onOpen: onOpen == null
                            ? null
                            : (work) async {
                                if (!canReadOwnEntries) {
                                  await onOpen!(work);
                                } else if (valid()) {
                                  final current = readOwnEntries!()
                                      .where((entry) => entry.id == work.id)
                                      .firstOrNull;
                                  if (current != null) await onOpen!(current);
                                }
                              },
                        isCurrentOwner: canReadOwnEntries ? valid : null,
                        readWorks: canReadOwnEntries
                            ? () => valid()
                                  ? readOwnEntries!()
                                        .where((e) => e.kind == kind)
                                        .toList()
                                  : const []
                            : null,
                        onApply: canEdit
                            ? (expected, selection) async {
                                if (!valid()) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'A conta da biblioteca mudou.',
                                        ),
                                      ),
                                    );
                                  }
                                  return false;
                                }
                                return onBatchWorks!(expected, selection);
                              }
                            : null,
                      ),
                    ),
                  );
                },
              );
            },
          ),
      ],
    ),
  );
}

class _ProfileWorksPage extends StatefulWidget {
  const _ProfileWorksPage({
    required this.title,
    required this.works,
    this.onOpen,
    this.readWorks,
    this.isCurrentOwner,
    this.onApply,
  });

  final String title;
  final List<MediaEntry> works;
  final FutureOr<void> Function(MediaEntry)? onOpen;
  final List<MediaEntry> Function()? readWorks;
  final bool Function()? isCurrentOwner;
  final ProfileBatchWorks? onApply;

  @override
  State<_ProfileWorksPage> createState() => _ProfileWorksPageState();
}

class _ProfileWorksPageState extends State<_ProfileWorksPage> {
  late var _works = widget.works;
  final _selected = <String, String>{};
  bool _selecting = false, _busy = false, _opening = false;

  Future<void> _open(MediaEntry work) async {
    if (_opening || widget.onOpen == null) return;
    _opening = true;
    try {
      await widget.onOpen!(work);
      if (!mounted || widget.readWorks == null) return;
      // Re-read persisted data in place; the route and its scroll position stay.
      final next = widget.readWorks!();
      if (!listEquals(_works, next)) setState(() => _works = next);
    } finally {
      _opening = false;
    }
  }

  void _toggle(MediaEntry work) => setState(() {
    _selecting = true;
    if (_selected.remove(work.id) == null) {
      _selected[work.id] = encodeLibrary([work]);
    }
  });

  void _closeSelection() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  Future<void> _apply(BulkWorkAction action) async {
    if (_busy || _selected.isEmpty || widget.onApply == null) return;
    final expected = Map<String, String>.of(_selected);
    final selection = BulkWorkSelection(action, expected.keys.toSet());
    setState(() => _busy = true);
    try {
      if (!await confirmBulkWorkAction(context, action, expected.length) ||
          !mounted) {
        return;
      }
      final saved = await widget.onApply!(expected, selection);
      if (!mounted || (!saved && (widget.isCurrentOwner?.call() ?? true))) {
        return;
      }
      setState(() {
        _works = widget.readWorks!();
        _selecting = false;
        _selected.clear();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.onApply != null && widget.readWorks != null;
    final canMove = !_works.any(
      (entry) => _selected.containsKey(entry.id) && entry.isSoftware,
    );
    return PopScope(
      canPop: !_selecting && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting && !_busy) _closeSelection();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _selecting
                ? (_selected.length == 1
                      ? '1 selecionada'
                      : '${_selected.length} selecionadas')
                : widget.title,
          ),
          actions: [
            if (_selecting)
              PopupMenuButton<BulkWorkAction>(
                enabled: !_busy && _selected.isNotEmpty,
                tooltip: 'Ações em lote',
                onSelected: _apply,
                icon: const Icon(Icons.more_vert_rounded),
                itemBuilder: (_) => [
                  for (final action in BulkWorkAction.values)
                    if (action.status == null || canMove)
                      PopupMenuItem(value: action, child: Text(action.label)),
                ],
              ),
            if (_selecting)
              IconButton(
                tooltip: 'Cancelar seleção',
                onPressed: _busy ? null : _closeSelection,
                icon: const Icon(Icons.close_rounded),
              )
            else if (edit && _works.isNotEmpty)
              IconButton(
                tooltip: 'Selecionar obras',
                onPressed: () => setState(() => _selecting = true),
                icon: const Icon(Icons.checklist_rounded),
              ),
          ],
        ),
        body: _works.isEmpty
            ? const Center(child: Text('Nenhuma obra nesta categoria.'))
            : ListView.builder(
                itemCount: _works.length,
                itemBuilder: (context, index) {
                  final work = _works[index];
                  final cover = MediaPoster(
                    url: work.poster,
                    kind: work.kind,
                    height: 52,
                  );
                  if (_selecting) {
                    return CheckboxListTile(
                      key: ValueKey('profile-batch-${work.id}'),
                      title: Text(work.title),
                      secondary: cover,
                      value: _selected.containsKey(work.id),
                      onChanged: _busy ? null : (_) => _toggle(work),
                    );
                  }
                  return ListTile(
                    key: ValueKey('profile-work-${work.id}'),
                    leading: cover,
                    title: Text(work.title),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: widget.onOpen == null ? null : () => _open(work),
                    onLongPress: edit ? () => _toggle(work) : null,
                  );
                },
              ),
      ),
    );
  }
}

class MySocialProfileTab extends StatefulWidget {
  const MySocialProfileTab({
    super.key,
    required this.active,
    required this.entries,
    required this.prefs,
    required this.onOpen,
    required this.onSettings,
    this.clientFactory,
    this.restoreAccountLibrary,
    this.onAccountConnected,
    this.readOwnEntries,
    this.onSocialChanged,
    this.onBatchWorks,
    this.batchOwner,
    this.onOpenEpisode,
  });

  final bool active;
  final List<MediaEntry> entries;
  final SharedPreferences prefs;
  final SocialOpenWork onOpen;
  final SocialOpenEpisode? onOpenEpisode;
  final VoidCallback onSettings;
  final http.Client Function()? clientFactory;
  final Future<bool> Function(List<MediaEntry>)? restoreAccountLibrary;
  final VoidCallback? onAccountConnected;
  final List<MediaEntry> Function()? readOwnEntries;
  final VoidCallback? onSocialChanged;
  final ProfileBatchWorks? onBatchWorks;
  final String? Function()? batchOwner;

  @override
  State<MySocialProfileTab> createState() => _MySocialProfileTabState();
}

class _MySocialProfileTabState extends State<MySocialProfileTab>
    with AutomaticKeepAliveClientMixin<MySocialProfileTab> {
  final _feedCache = SocialFeedCache();
  final _hiddenCache = HiddenWorksCache();
  SocialProfileDraft? _profile;
  String? _user;
  String? _error;
  bool _busy = false;
  int _generation = 0;
  DateTime? _lastLoaded;
  int? _loadedConnectionRevision;
  Future<void>? _activationLoad;
  DateTime? _lastManualRefresh;

  Future<void> _refreshOwnProfile() async {
    if (_busy || _activationLoad != null) return;
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    await _load();
  }

  static const _refreshInterval = Duration(minutes: 2);

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.active) _load(force: false);
  }

  @override
  void didUpdateWidget(covariant MySocialProfileTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load(force: false);
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  Future<void> _load({bool force = true}) {
    final pending = _activationLoad;
    if (!force && pending != null) return pending;
    final task = _loadProfile(force: force);
    _activationLoad = task;
    return task.whenComplete(() {
      if (identical(_activationLoad, task)) _activationLoad = null;
    });
  }

  Future<void> _loadProfile({required bool force}) async {
    final generation = ++_generation;
    final client = widget.clientFactory?.call() ?? http.Client();
    var sessionVerified = false;
    try {
      // Revalidate the local account on activation before reusing its cache.
      final cloud = MiauCloud(client);
      await cloud.readSession();
      if (!mounted || generation != _generation) return;
      final user = cloud.userId;
      sessionVerified = true;
      if (_user != user) {
        _feedCache.clear();
        _hiddenCache.clear();
        setState(() {
          _user = user;
          _profile = null;
          _lastLoaded = null;
          _loadedConnectionRevision = null;
          _error = null;
        });
      }
      final lastLoaded = _lastLoaded;
      if (!force &&
          lastLoaded != null &&
          _loadedConnectionRevision == SocialConnections.revision &&
          DateTime.now().difference(lastLoaded) < _refreshInterval) {
        return;
      }
      if (user == null) {
        setState(() {
          _profile = null;
          _error = null;
          _lastLoaded = DateTime.now();
          _loadedConnectionRevision = SocialConnections.revision;
        });
        return;
      }
      setState(() {
        _busy = true;
        _error = null;
      });
      final connectionRevision = SocialConnections.revision;
      final profile = await SocialProfiles(cloud).read(expectedUser: user);
      if (!mounted || generation != _generation) return;
      await cloud.requireAccount(expectedUser: user);
      if (!mounted || generation != _generation) return;
      setState(() {
        _profile = profile;
        _lastLoaded = DateTime.now();
        _loadedConnectionRevision = connectionRevision;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      // Keep the last successful view only while the same account is verified.
      if (sessionVerified && _user != null) {
        try {
          await MiauCloud(client).requireAccount(expectedUser: _user);
        } catch (_) {
          sessionVerified = false;
        }
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        if (!sessionVerified) {
          _feedCache.clear();
          _hiddenCache.clear();
          _user = null;
          _profile = null;
          _lastLoaded = null;
          _loadedConnectionRevision = null;
        }
        _error = AppFailure.describe(error);
      });
    } finally {
      client.close();
      if (mounted && generation == _generation && _busy) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _editProfile() async {
    var changed = false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SocialProfilePage(
          onOpen: widget.onOpen,
          onSocialChanged: () {
            changed = true;
            widget.onSocialChanged?.call();
          },
        ),
      ),
    );
    if (mounted && widget.active && changed) await _load();
  }

  Future<void> _confirmRemoval() async {
    final user = _user;
    final generation = _generation;
    if (user == null || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir perfil online?'),
        content: const Text(
          'Sua Conta Miau, biblioteca local e backups serão preservados.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        generation != _generation ||
        _user != user ||
        _busy) {
      return;
    }
    await _removeProfile(user);
  }

  Future<void> _removeProfile(String user) async {
    if (_busy || _user != user) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    final client = widget.clientFactory?.call() ?? http.Client();
    final cloud = MiauCloud(client);
    try {
      await cloud.requireAccount(expectedUser: user);
      if (!mounted || generation != _generation) return;
      await SocialProfiles(cloud).remove(expectedUser: user);
      await cloud.requireAccount(expectedUser: user);
      await SocialLibrary.applyAutoConsent(
        widget.prefs,
        user,
        null,
        invalidate: true,
        explicitDeviceConsent: false,
      );
      widget.onSocialChanged?.call();
      if (!mounted || generation != _generation) return;
      setState(() {
        _profile = null;
        _feedCache.clear();
        _hiddenCache.clear();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Perfil removido.')));
    } catch (error) {
      if (!mounted || generation != _generation) return;
      // Never leave another account's profile editable after a session change.
      try {
        await cloud.requireAccount(expectedUser: user);
      } catch (_) {
        if (mounted && generation == _generation) {
          setState(() {
            _feedCache.clear();
            _hiddenCache.clear();
            _user = null;
            _profile = null;
            _lastLoaded = null;
            _loadedConnectionRevision = null;
          });
        }
      }
      if (mounted && generation == _generation) {
        setState(
          () => _error = error is CloudFailure
              ? error.message
              : AppFailure.describe(error),
        );
      }
    } finally {
      client.close();
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final profile = _profile;
    return RefreshIndicator(
      onRefresh: _refreshOwnProfile,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        key: const PageStorageKey('my-profile-scroll'),
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Meu perfil',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (_user != null && profile != null)
                SocialInboxButton(
                  user: _user!,
                  onOpen: widget.onOpen,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              if (_user != null)
                PopupMenuButton<String>(
                  tooltip: 'Opções do perfil',
                  enabled: !_busy,
                  onSelected: (action) {
                    if (action == 'refresh') {
                      _refreshOwnProfile();
                    } else if (action == 'remove') {
                      _confirmRemoval();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'refresh',
                      child: Text('Atualizar perfil'),
                    ),
                    if (profile != null)
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(
                          'Excluir perfil online',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
          if (_busy && profile == null) const LinearProgressIndicator(),
          if (_error != null)
            Text('Não foi possível atualizar o perfil. $_error'),
          if (_user == null &&
              !_busy &&
              _lastLoaded != null &&
              widget.restoreAccountLibrary != null) ...[
            CloudBackupPanel(
              entries: widget.entries,
              restore: widget.restoreAccountLibrary!,
              accountOnly: true,
              onConnected: () async {
                await _load();
                if (mounted && _user != null) widget.onAccountConnected?.call();
              },
            ),
            const SizedBox(height: 12),
          ],
          SocialProfileView(
            name:
                profile?.displayName ??
                profileDisplayName(
                  widget.prefs.getString(profileNameKey) ?? '',
                ),
            username: profile?.username,
            usernameActions: profile == null
                ? const []
                : [
                    IconButton(
                      tooltip: 'Copiar username',
                      onPressed: _busy
                          ? null
                          : () async {
                              await Clipboard.setData(
                                ClipboardData(text: '@${profile.username}'),
                              );
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Username copiado.'),
                                ),
                              );
                            },
                      icon: const Icon(Icons.copy_rounded),
                    ),
                    IconButton(
                      tooltip: 'Compartilhar perfil',
                      onPressed: _busy
                          ? null
                          : () => SharePlus.instance.share(
                              ShareParams(
                                text: profileInvitation(profile.username),
                              ),
                            ),
                      icon: const Icon(Icons.share_rounded),
                    ),
                  ],
            biography: profile?.biography ?? '',
            avatar: profile?.avatar ?? 0,
            photoPng: profile?.photoPng,

            entries: widget.entries,
            onBatchWorks: widget.onBatchWorks,
            readOwnEntries: widget.readOwnEntries ?? () => widget.entries,
            batchOwner: widget.batchOwner,

            headerAction: Column(
              children: [
                if (_user != null)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _editProfile,
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(
                      profile == null
                          ? 'Configurar perfil online'
                          : 'Editar perfil',
                    ),
                  ),
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 10,
                  children: [
                    if (_user != null && profile != null)
                      _ProfileShortcut(
                        onPressed: () async {
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => SocialFeedPage(
                                user: _user!,
                                cache: _feedCache,
                                onOpen: widget.onOpen,
                                onOpenEpisode: widget.onOpenEpisode,
                                library: widget.entries,
                              ),
                            ),
                          );
                          if (mounted && widget.active) {
                            await _load(force: false);
                          }
                        },
                        icon: const Icon(Icons.dynamic_feed_rounded),
                        label: const Text('Atividades'),
                      ),
                    if (_user != null && profile != null)
                      _ProfileShortcut(
                        onPressed: () async {
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => SocialConnectionsPage(
                                expectedUser: _user!,
                                onOpen: widget.onOpen,
                              ),
                            ),
                          );
                          if (mounted && widget.active) {
                            await _load(force: false);
                          }
                        },
                        icon: const Icon(Icons.people_outline_rounded),
                        label: const Text('Amigos'),
                      ),
                    if (_user != null && profile != null)
                      _ProfileShortcut(
                        onPressed: _busy
                            ? null
                            : () async {
                                final user = _user!;
                                await Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => SocialHiddenWorksPage(
                                      expectedUser: user,
                                      entries: List.of(widget.entries),
                                      cache: _hiddenCache,
                                      onChanged: () {
                                        _feedCache.clear();
                                        widget.prefs
                                            .remove(
                                              SocialLibrary.syncedLocalKey(
                                                user,
                                              ),
                                            )
                                            .then(
                                              (_) => widget.onSocialChanged
                                                  ?.call(),
                                            );
                                      },
                                    ),
                                  ),
                                );
                                if (mounted && widget.active) {
                                  await _load(force: false);
                                }
                              },
                        icon: const Icon(Icons.visibility_off_outlined),
                        label: const Text('Ocultas'),
                      ),
                    _ProfileShortcut(
                      onPressed: () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => PersonalProfilePage(
                              entries: List.of(widget.entries),
                              prefs: widget.prefs,
                            ),
                          ),
                        );
                        if (mounted) setState(() {});
                      },
                      icon: const Icon(Icons.badge_outlined),
                      label: const Text('Cartão do perfil'),
                    ),
                    if (profile != null)
                      _ProfileShortcut(
                        onPressed: () => SharePlus.instance.share(
                          ShareParams(
                            text: profileInvitation(profile.username),
                          ),
                        ),
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Compartilhar'),
                      ),
                    _ProfileShortcut(
                      onPressed: widget.onSettings,
                      icon: const Icon(Icons.settings_outlined),
                      label: const Text('Ajustes'),
                    ),
                  ],
                ),
              ],
            ),
            onOpen: widget.onOpen,
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

class VisitorSocialProfilePage extends StatefulWidget {
  const VisitorSocialProfilePage({
    super.key,
    required this.profileId,
    required this.expectedUser,
    this.onOpen,
    this.clientFactory,
  });

  final SocialOpenWork? onOpen;
  final http.Client Function()? clientFactory;
  final String profileId;
  final String expectedUser;

  @override
  State<VisitorSocialProfilePage> createState() =>
      _VisitorSocialProfilePageState();
}

typedef _VisitorProfileData = (
  SocialPerson?,
  (int, int)?,
  List<SharedWorkCount>,
  bool?,
  FriendshipRelation?,
);

class _VisitorSocialProfilePageState extends State<VisitorSocialProfilePage> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _connections = SocialConnections(MiauCloud(_client));
  late final _library = SocialLibrary(MiauCloud(_client));
  late Future<_VisitorProfileData> _person = _load();
  late final _friendships = SocialNotifications(MiauCloud(_client));
  bool _changing = false;
  bool _relationshipUnknown = false;
  bool _libraryReadFailed = false;
  bool _refreshing = false;
  DateTime? _loadedAt;
  int _loadedRevision = -1;

  Future<_VisitorProfileData> _load() async {
    _refreshing = true;
    try {
      return await _readProfile();
    } finally {
      _refreshing = false;
    }
  }

  Future<_VisitorProfileData> _readProfile() async {
    final revision = SocialConnections.revision;
    final person = await _connections.profile(
      widget.profileId,
      expectedUser: widget.expectedUser,
    );
    if (person == null) return (null, null, <SharedWorkCount>[], null, null);
    final friendship = person.id == widget.expectedUser
        ? null
        : await _friendships.friendship(widget.expectedUser, person.id);
    final statuses = friendship == null
        ? await _connections.followingStatus([
            person,
          ], expectedUser: widget.expectedUser)
        : const <String, bool>{};
    final status = friendship == null
        ? statuses[person.id]
        : friendship.$1 == FriendshipState.friends;
    final allowed =
        person.id == widget.expectedUser || !person.isPrivate || status == true;
    final (counts, works) = await (
      allowed && friendship == null
          ? _library.counts(widget.profileId, expectedUser: widget.expectedUser)
          : Future<(int, int)?>.value(null),
      allowed && person.shareLibrary != false
          ? _library.summary(
              widget.profileId,
              expectedUser: widget.expectedUser,
            )
          : Future<List<SharedWorkCount>>.value(const []),
    ).wait;
    _loadedAt = DateTime.now();
    _loadedRevision = revision;
    return (person, counts, works, status, friendship);
  }

  void _refresh() {
    if (_refreshing || _changing) return;
    setState(() {
      _relationshipUnknown = false;
      _libraryReadFailed = false;
      _person = _load();
    });
  }

  DateTime? _lastManualRefresh;

  Future<void> _refreshFromGesture() async {
    if (_refreshing || _changing) return;
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    _refresh();
    try {
      await _person;
    } catch (_) {
      // The FutureBuilder presents the error and explicit retry.
    }
  }

  void _refreshIfStale() {
    final loadedAt = _loadedAt;
    if (loadedAt == null ||
        _loadedRevision != SocialConnections.revision ||
        DateTime.now().difference(loadedAt) >= const Duration(minutes: 2)) {
      _refresh();
    }
  }

  void _updateRelationship(
    SocialPerson person,
    (int, int)? counts,
    List<SharedWorkCount> works,
    bool? status,
  ) {
    setState(() {
      _person = SynchronousFuture((person, counts, works, status, null));
    });
  }

  Future<void> _toggleFollow(
    SocialPerson person,
    (int, int)? counts,
    List<SharedWorkCount> works,
    bool? status,
  ) async {
    if (_changing || _relationshipUnknown || person.id == widget.expectedUser) {
      return;
    }
    setState(() => _changing = true);
    var changed = false;
    var statusVerified = false;
    bool? nextStatus = status;
    try {
      if (status == null) {
        await _connections.follow(person.id, expectedUser: widget.expectedUser);
      } else {
        await _connections.remove(
          person.id,
          expectedUser: widget.expectedUser,
          incoming: false,
        );
      }
      changed = true;
      if (!mounted) return;

      // Revoked private access must not retain the old library on screen.
      if (status == true && person.isPrivate) {
        _updateRelationship(person, null, const [], null);
      }

      final statuses = await _connections.followingStatus([
        person,
      ], expectedUser: widget.expectedUser);
      nextStatus = statuses[person.id];
      statusVerified = true;
      if (!mounted) return;

      if ((status == true) != (nextStatus == true)) {
        // Only an accepted relationship changes access and follower counts.
        // Keep the profile mounted while the server revalidates those fields.
        final restricted = person.isPrivate && nextStatus != true;
        _updateRelationship(
          person,
          restricted ? null : counts,
          restricted ? const [] : works,
          nextStatus,
        );
        if (restricted) {
          counts = null;
          works = const [];
        } else {
          counts = await _library.counts(
            widget.profileId,
            expectedUser: widget.expectedUser,
          );
          // Public-library visibility does not depend on following.
          if (person.isPrivate && person.shareLibrary != false) {
            works = await _library.summary(
              widget.profileId,
              expectedUser: widget.expectedUser,
            );
          }
        }
      }
      if (mounted) {
        _libraryReadFailed = false;
        _loadedRevision = SocialConnections.revision;
        _updateRelationship(person, counts, works, nextStatus);
      }
    } catch (error) {
      if (mounted) {
        if (changed) {
          // Do not keep potentially restricted data after a failed refresh.
          _updateRelationship(person, null, const [], nextStatus);
          setState(() {
            _relationshipUnknown = !statusVerified;
            _libraryReadFailed = true;
          });
        }
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(AppFailure.describe(error))));
      }
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  Future<void> _changeFriendship(
    SocialPerson person,
    FriendshipRelation relation,
    FriendshipAction action,
  ) async {
    if (_changing || _refreshing) return;
    setState(() => _changing = true);
    try {
      await _friendships.changeFriendship(
        widget.expectedUser,
        person.id,
        action,
        relation.$2,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(AppFailure.describe(error))));
      }
    } finally {
      if (mounted) {
        setState(() {
          _changing = false;
          _person = _load();
        });
      }
    }
  }

  Widget _friendshipActions(
    SocialPerson person,
    FriendshipRelation relation, {
    required bool refreshing,
  }) {
    final enabled = !_changing && !refreshing;
    final (label, action) = switch (relation.$1) {
      FriendshipState.none => (
        'Adicionar como amigo',
        FriendshipAction.request,
      ),
      FriendshipState.sent => ('Cancelar pedido', FriendshipAction.cancel),
      FriendshipState.received => ('Aceitar', FriendshipAction.accept),
      FriendshipState.friends => ('Desfazer amizade', FriendshipAction.remove),
    };
    if (relation.$1 == FriendshipState.received) {
      return MiauAcceptDecline(
        alignment: WrapAlignment.center,
        onAccept: enabled
            ? () => _changeFriendship(person, relation, action)
            : null,
        onDecline: enabled
            ? () =>
                  _changeFriendship(person, relation, FriendshipAction.decline)
            : null,
      );
    }
    return Wrap(
      spacing: MiauSpacing.buttonGap,
      runSpacing: MiauSpacing.buttonGap,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (relation.$1 == FriendshipState.sent) const Text('Pedido enviado'),
        if (relation.$1 == FriendshipState.friends) const Text('Amigos'),
        FilledButton(
          onPressed: enabled
              ? () => _changeFriendship(person, relation, action)
              : null,
          child: Text(label),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Perfil')),
    body: FutureBuilder<_VisitorProfileData>(
      future: _person,
      builder: (context, snapshot) {
        final refreshing = snapshot.connectionState != ConnectionState.done;
        if (refreshing && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final person = snapshot.data?.$1;
        if (snapshot.hasError || person == null) {
          return RefreshIndicator(
            onRefresh: _refreshFromGesture,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                const Center(child: Text('Perfil indisponível.')),
                Center(
                  child: TextButton(
                    onPressed: _refresh,
                    child: const Text('Tentar novamente'),
                  ),
                ),
              ],
            ),
          );
        }
        final works = snapshot.data!.$3;
        final status = snapshot.data!.$4;
        final friendship = snapshot.data!.$5;
        final allowed =
            person.id == widget.expectedUser ||
            !person.isPrivate ||
            status == true;
        final showLibrary =
            allowed &&
            !_relationshipUnknown &&
            !_libraryReadFailed &&
            (!refreshing || !person.isPrivate) &&
            person.shareLibrary != false &&
            (person.shareLibrary == true || works.isNotEmpty);
        return RefreshIndicator(
          onRefresh: _refreshFromGesture,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (refreshing) const LinearProgressIndicator(),
              if (person.id != widget.expectedUser)
                Align(
                  alignment: Alignment.centerRight,
                  child: SocialReportButton(
                    user: widget.expectedUser,
                    target: person.id,
                    scope: 4,
                  ),
                ),
              SocialProfileView(
                name: person.name,
                username: person.username,
                biography: person.biography,
                avatar: person.avatar,
                photoPng: refreshing ? null : person.photoPng,
                counts: snapshot.data?.$2,
                headerAction: Column(
                  children: [
                    if (person.id != widget.expectedUser && friendship != null)
                      _friendshipActions(
                        person,
                        friendship,
                        refreshing: refreshing,
                      )
                    else if (person.id != widget.expectedUser)
                      FilledButton(
                        onPressed: _changing || refreshing
                            ? null
                            : _relationshipUnknown
                            ? _refresh
                            : () => _toggleFollow(
                                person,
                                snapshot.data!.$2,
                                snapshot.data!.$3,
                                snapshot.data!.$4,
                              ),
                        child: Text(
                          _relationshipUnknown
                              ? 'Atualizar relação'
                              : snapshot.data?.$4 == true
                              ? 'Seguindo'
                              : snapshot.data?.$4 == false
                              ? 'Solicitado'
                              : person.isPrivate
                              ? 'Solicitar para seguir'
                              : 'Seguir',
                        ),
                      ),
                    if (normalizeProfileHandle(person.username) != null)
                      OutlinedButton.icon(
                        onPressed: () => SharePlus.instance.share(
                          ShareParams(
                            text: profileShareMessage(person.username),
                          ),
                        ),
                        icon: const Icon(Icons.share_outlined),
                        label: const Text('Compartilhar perfil'),
                      ),
                  ],
                ),
                remoteLibrary: showLibrary
                    ? RemoteLibrarySections(
                        owner: widget.profileId,
                        user: widget.expectedUser,
                        counts: works,
                        onOpen: widget.onOpen,
                        onReturn: () async {
                          if (mounted && !_changing) _refreshIfStale();
                        },
                      )
                    : null,
                unavailableMessage: refreshing
                    ? 'Atualizando biblioteca…'
                    : _libraryReadFailed
                    ? 'Não foi possível atualizar a biblioteca.'
                    : !allowed
                    ? friendship == null
                          ? 'Biblioteca privada. Disponível para seguidores aprovados.'
                          : 'Biblioteca privada.'
                    : person.shareLibrary == false
                    ? 'Este perfil não compartilha a biblioteca.'
                    : 'Nenhuma obra compartilhada ou acesso restrito.',
              ),
            ],
          ),
        );
      },
    ),
  );
}

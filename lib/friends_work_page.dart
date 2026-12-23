// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'cloud_backup.dart';
import 'catalog_screen.dart' show MediaPoster;
import 'friends_contributions.dart';
import 'social_library.dart' show SharedWork;
import 'social_remote_library.dart' show resolveSharedCatalog, SocialOpenWork;
import 'friends_work.dart';
import 'friends_work_auto_sync.dart';
import 'library.dart';
import 'social_connections.dart';
import 'social_notifications.dart';

class FriendsWorkPanel extends StatefulWidget {
  const FriendsWorkPanel({
    super.key,
    required this.service,
    required this.user,
    required this.library,
    required this.onFocus,
    this.focus,
    this.openGroup,
    this.onOpenWork,
    this.loadContributions,
    this.openContribution,
    this.autoSync,
  });

  final FriendsWorkAccess service;
  final String user;
  final List<MediaEntry> library;
  final FriendsWorkReference? focus;

  /// Focuses this group's work when it is still available; otherwise the list
  /// stays as it is, because the invitation may have been answered or removed.
  final String? openGroup;
  final ValueChanged<FriendsWorkReference?> onFocus;
  final SocialOpenWork? onOpenWork;
  final LoadFriendsContributions? loadContributions;
  final Future<void> Function(
    BuildContext,
    FriendsWorkReference,
    FriendsContribution,
  )?
  openContribution;
  final FriendsWorkAutoSync? autoSync;

  @override
  State<FriendsWorkPanel> createState() => _FriendsWorkPanelState();
}

class _FriendsWorkPanelState extends State<FriendsWorkPanel> {
  List<FriendsWorkGroup> _groups = const [];
  List<FriendsContribution> _contributions = const [];

  /// The server ignores a repeated invitation for five minutes.
  static const _resendAfter = Duration(minutes: 5);
  final _sentThisSession = <String, Map<String, DateTime>>{};
  bool _openingInvite = false;
  int _permissionRevision = SocialConnections.revision;
  var _busy = false;
  var _saving = false;
  var _invalidAccount = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    MiauCloud.localAccountRevision.addListener(_accountChanged);
    _load();
  }

  @override
  void dispose() {
    MiauCloud.localAccountRevision.removeListener(_accountChanged);
    super.dispose();
  }

  void _accountChanged() => setState(() {
    _invalidAccount = true;
    _groups = const [];
    _contributions = const [];
    _sentThisSession.clear();
  });

  bool get _available => mounted && !_invalidAccount;

  Future<void> _load() async {
    if (!_available || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final groups = await widget.service.list(
        widget.user,
        workKey: widget.focus?.key,
      );
      if (!_available) return;
      final revision = SocialConnections.revision;
      setState(() {
        _groups = groups;
        _contributions = const [];
        _permissionRevision = revision;
      });
      final focus = widget.focus;
      final wanted = widget.openGroup;
      if (focus == null && wanted != null) {
        final group = groups.where((group) => group.id == wanted).firstOrNull;
        if (group != null) {
          widget.onFocus(group.work);
          return;
        }
      }
      final load = widget.loadContributions;
      if (focus != null && load != null) {
        final people = {
          for (final group in groups)
            if (group.accepted)
              for (final member in group.members) member.id,
        };
        if (people.isNotEmpty) {
          try {
            final rows = await load(widget.user, focus, people);
            if (_available && revision == SocialConnections.revision) {
              setState(() => _contributions = rows);
            }
          } catch (_) {
            // Progress remains usable when a contribution lookup fails.
          }
        }
      }
    } catch (_) {
      if (_available) {
        setState(() => _error = 'Não foi possível carregar. Tente de novo.');
      }
    } finally {
      if (_available) setState(() => _busy = false);
    }
  }

  Widget? _contributionArrow(FriendsWorkReference work, String memberId) {
    final open = widget.openContribution;
    if (open == null || _permissionRevision != SocialConnections.revision) {
      return null;
    }
    final choices = _contributions
        .where((row) => row.author == memberId)
        .toList();
    if (choices.isEmpty) return null;
    if (choices.length == 1) {
      final item = choices.single;
      return IconButton(
        tooltip: item.review
            ? 'Abrir resenha'
            : 'Abrir publicação ou comentário',
        icon: const Icon(Icons.arrow_outward_rounded),
        onPressed: () {
          if (_available && _permissionRevision == SocialConnections.revision) {
            open(context, work, item);
          }
        },
      );
    }
    return PopupMenuButton<FriendsContribution>(
      tooltip: 'Abrir resenha ou comentário',
      icon: const Icon(Icons.arrow_outward_rounded),
      onSelected: (item) {
        if (_available && _permissionRevision == SocialConnections.revision) {
          open(context, work, item);
        }
      },
      itemBuilder: (_) => [
        for (final item in choices)
          PopupMenuItem(
            value: item,
            child: Text(
              item.review ? 'Abrir resenha' : 'Abrir publicação ou comentário',
            ),
          ),
      ],
    );
  }

  Future<void> _mutate(Future<void> Function() action) async {
    if (!_available || _saving || _busy) return;
    setState(() => _saving = true);
    try {
      await action();
      await _load();
    } catch (error) {
      if (mounted && !_invalidAccount) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is FriendsInviteLimit
                  ? 'Limite de convites atingido. Tente de novo amanhã.'
                  : 'Não foi possível concluir. Tente de novo.',
            ),
          ),
        );
      }
    } finally {
      if (_available) setState(() => _saving = false);
    }
  }

  Future<void> _invite(FriendsWorkReference work) async {
    if (_openingInvite) return;
    _openingInvite = true;
    try {
      await _openInvite(work);
    } finally {
      _openingInvite = false;
    }
  }

  Future<void> _openInvite(FriendsWorkReference work) async {
    final access = widget.service;
    final invited = <String, bool>{
      for (final id in _sentThisSession[work.key]?.keys ?? const <String>[])
        id: false,
      for (final group in _groups)
        if (group.ownerId == widget.user && group.work.key == work.key)
          for (final member in group.members)
            if (member.id != widget.user) member.id: true,
    };
    if (access is FriendsWorkService) {
      try {
        invited.addAll(await access.invited(widget.user, work));
      } catch (_) {
        // Continue to mark confirmed sends from this session on older servers.
      }
    }
    if (!mounted || _invalidAccount) return;
    final candidate = await showDialog<SocialPerson>(
      context: context,
      builder: (_) => _InviteFriendDialog(
        load: (offset) => widget.service.friends(widget.user, offset: offset),
        invited: invited,
        recent: {
          for (final MapEntry(:key, :value)
              in (_sentThisSession[work.key] ?? const <String, DateTime>{})
                  .entries)
            if (DateTime.now().difference(value) < _resendAfter) key,
        },
      ),
    );
    if (candidate == null || !mounted || _invalidAccount) return;
    final again = invited.containsKey(candidate.id);
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(again ? 'Enviar o convite de novo?' : 'Enviar convite?'),
        content: Text(
          '${candidate.name} verá o título “${work.title}”. Seu progresso '
          'só será enviado se você o compartilhar depois.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(again ? 'Enviar de novo' : 'Convidar'),
          ),
        ],
      ),
    );
    if (send == true && _available) {
      await _mutate(() async {
        await widget.service.invite(widget.user, candidate.id, work);
        if (_available) {
          (_sentThisSession[work.key] ??= {})[candidate.id] = DateTime.now();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Convite enviado para ${candidate.name}.'),
              ),
            );
          }
        }
      });
    }
  }

  Future<void> _editProgress(FriendsWorkGroup group) async {
    final mine = group.members
        .where((member) => member.id == widget.user)
        .firstOrNull;
    final local = widget.library
        .where(
          (entry) =>
              FriendsWorkReference.fromEntry(entry)?.key == group.work.key,
        )
        .toList(growable: false);
    final result = await showDialog<({FriendsWorkProgress? progress})>(
      context: context,
      builder: (_) => _EditProgressDialog(
        kind: group.work.kind,
        current: mine?.progress,
        suggestion: local.length == 1
            ? FriendsWorkProgress.fromLocal(local.single)
            : null,
      ),
    );
    if (result == null || !_available) return;

    await _mutate(() async {
      final sync = widget.autoSync;
      if (result.progress == null &&
          sync != null &&
          !await sync.setEnabled(
            widget.user,
            group.id,
            group.work.key,
            group.generation ?? '',
            false,
          )) {
        throw StateError(
          'Não foi possível desativar a atualização automática.',
        );
      }
      if (!_available) return;
      sync?.invalidate(widget.user, group.id);
      await widget.service.progress(widget.user, group.id, result.progress);
    });
  }

  Future<void> _setAuto(FriendsWorkGroup group, bool value) async {
    final sync = widget.autoSync;
    if (sync == null || !_available || _saving) return;
    setState(() => _saving = true);
    try {
      if (!await sync.setEnabled(
        widget.user,
        group.id,
        group.work.key,
        group.generation ?? '',
        value,
      )) {
        throw StateError('Não foi possível salvar a preferência.');
      }
    } catch (_) {
      if (mounted && !_invalidAccount) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível alterar a atualização automática.'),
          ),
        );
      }
    } finally {
      if (_available) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_invalidAccount) {
      return const Center(
        child: Text('A Conta Miau mudou. Abra Juntos novamente.'),
      );
    }
    final focus = widget.focus;
    final works = <String, (FriendsWorkReference, bool)>{};
    if (focus == null) {
      for (final group in _groups) {
        final pending = !group.accepted || (works[group.work.key]?.$2 ?? false);
        works[group.work.key] = (group.work, pending);
      }
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          if (focus != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => widget.onFocus(null),
                icon: const Icon(Icons.arrow_back_rounded),
                label: const Text('Todas as obras'),
              ),
            ),
            Text(focus.title, style: Theme.of(context).textTheme.titleLarge),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _saving || _busy ? null : () => _invite(focus),
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('Convidar amigo'),
              ),
            ),
          ],
          if (focus != null)
            _FriendsWorkTile(
              key: ValueKey('details:${focus.key}'),
              work: focus,
              library: widget.library,
              onOpen: widget.onOpenWork,
            ),
          if (_busy || _saving) const LinearProgressIndicator(),
          if (_error case final message?)
            ListTile(
              title: Text(message),
              trailing: IconButton(
                tooltip: 'Tentar novamente',
                onPressed: _load,
                icon: const Icon(Icons.refresh),
              ),
            ),
          if (!_busy && _error == null && _groups.isEmpty)
            Text(
              focus == null
                  ? 'Participe de um convite ou abra uma obra para convidar um amigo.'
                  : 'Ainda não há convites nem progresso compartilhado nesta obra.',
            ),
          if (focus == null)
            for (final (work, pending) in works.values)
              _FriendsWorkTile(
                key: ValueKey(work.key),
                work: work,
                library: widget.library,
                onOpen: widget.onOpenWork,
                onProgress: () => widget.onFocus(work),
                pending: pending,
              ),
          if (focus != null)
            for (final group in _groups)
              Card(
                key: ValueKey(group.id),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (group.accepted) ...[
                        Text(
                          group.ownerId == widget.user
                              ? 'Seu grupo'
                              : 'Grupo de ${group.ownerName}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        for (final member in group.members)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              member.id == widget.user ? 'Você' : member.name,
                            ),
                            subtitle: Text(
                              member.progress?.label(group.work.kind) ??
                                  'Progresso não compartilhado',
                            ),
                            trailing: _contributionArrow(group.work, member.id),
                          ),
                        TextButton.icon(
                          onPressed: _saving || _busy
                              ? null
                              : () => _editProgress(group),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Compartilhar meu progresso'),
                        ),
                        if (widget.autoSync case final sync?
                            when group.generation != null)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Atualizar meu progresso automaticamente nesta obra',
                            ),
                            subtitle: Text(
                              sync.canEnable(widget.user)
                                  ? 'Neste aparelho, o próximo progresso que você salvar será compartilhado com este grupo. Desligar não apaga a última posição enviada.'
                                  : 'Vincule a biblioteca deste aparelho à sua Conta Miau para usar esta opção.',
                            ),
                            value: sync.enabled(
                              widget.user,
                              group.id,
                              group.work.key,
                              group.generation!,
                            ),
                            onChanged:
                                _saving ||
                                    _busy ||
                                    (!sync.canEnable(widget.user) &&
                                        !sync.enabled(
                                          widget.user,
                                          group.id,
                                          group.work.key,
                                          group.generation!,
                                        ))
                                ? null
                                : (value) => _setAuto(group, value),
                          ),
                      ] else ...[
                        Text(
                          '${group.ownerName} quer acompanhar esta obra com você.',
                        ),
                        const Text(
                          'Aceitar não envia seu progresso automaticamente.',
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton(
                              onPressed: _saving || _busy
                                  ? null
                                  : () => _mutate(
                                      () => widget.service.respond(
                                        widget.user,
                                        group.id,
                                        true,
                                      ),
                                    ),
                              child: const Text('Aceitar'),
                            ),
                            TextButton(
                              onPressed: _saving || _busy
                                  ? null
                                  : () => _mutate(
                                      () => widget.service.respond(
                                        widget.user,
                                        group.id,
                                        false,
                                      ),
                                    ),
                              child: const Text('Recusar'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _FriendsWorkTile extends StatefulWidget {
  const _FriendsWorkTile({
    super.key,
    required this.work,
    required this.library,
    this.onOpen,
    this.onProgress,
    this.pending = false,
  });

  final FriendsWorkReference work;
  final List<MediaEntry> library;
  final SocialOpenWork? onOpen;
  final VoidCallback? onProgress;
  final bool pending;

  @override
  State<_FriendsWorkTile> createState() => _FriendsWorkTileState();
}

class _FriendsWorkTileState extends State<_FriendsWorkTile> {
  MediaEntry? _local;
  SharedWork? _shared;
  Future<MediaEntry?>? _remote;

  @override
  void initState() {
    super.initState();
    _loadPoster();
  }

  @override
  void didUpdateWidget(covariant _FriendsWorkTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.key != widget.work.key ||
        oldWidget.library != widget.library) {
      _loadPoster();
    }
  }

  void _loadPoster() {
    final work = widget.work;
    final catalog = friendsWorkCatalogId(work);
    _local = widget.library
        .where(
          (entry) => FriendsWorkReference.fromEntry(entry)?.key == work.key,
        )
        .firstOrNull;
    _shared = catalog == null
        ? null
        : SharedWork(
            key: work.key,
            kind: work.kind,
            status: MediaStatus.planned,
            favorite: false,
            title: work.title,
            catalogId: catalog,
            platform: 0,
          );
    final shared = _shared;
    _remote =
        widget.onOpen == null ||
            shared == null ||
            (_local?.poster.isNotEmpty ?? false)
        ? null
        : resolveSharedCatalog(shared);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<MediaEntry?>(
    future: _remote,
    builder: (context, state) {
      final entry = _local ?? _shared?.newEntry(catalog: state.data);
      final open = widget.onOpen;
      if (open == null && widget.onProgress == null) {
        return const SizedBox.shrink();
      }
      return ListTile(
        leading: MediaPoster(
          url: (_local?.poster.isNotEmpty ?? false)
              ? _local!.poster
              : state.data?.poster ?? '',
          kind: widget.work.kind,
          height: 48,
        ),
        title: Text(widget.work.title),
        onTap: entry != null && open != null
            ? () => open(entry)
            : widget.onProgress,
        trailing: widget.onProgress == null
            ? null
            : IconButton(
                icon: const Icon(Icons.chevron_right_rounded),
                tooltip: widget.pending ? 'Ver convite' : 'Ver progresso',
                onPressed: widget.onProgress,
              ),
      );
    },
  );
}

class _InviteFriendDialog extends StatefulWidget {
  const _InviteFriendDialog({
    required this.load,
    required this.invited,
    required this.recent,
  });
  final Future<List<SocialPerson>> Function(int) load;
  final Map<String, bool> invited;
  final Set<String> recent;

  @override
  State<_InviteFriendDialog> createState() => _InviteFriendDialogState();
}

class _InviteFriendDialogState extends State<_InviteFriendDialog> {
  final _friends = <SocialPerson>[];
  var _busy = false;
  var _more = true;
  var _failed = false;
  var _offset = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy || !_more) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final people = await widget.load(_offset);
      if (!mounted) return;
      setState(() {
        _friends.addAll(people.where((item) => item.username.isNotEmpty));
        _more = people.length == SocialNotifications.friendPageSize;
        _offset += people.length;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Escolher amigo'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final friend in _friends)
              ListTile(
                title: Text(friend.name),
                subtitle: Text('@${friend.username}'),
                trailing: widget.invited.containsKey(friend.id)
                    ? Text(
                        widget.invited[friend.id] == true
                            ? 'No grupo'
                            : widget.recent.contains(friend.id)
                            ? 'Convidado'
                            : 'Convidar de novo',
                      )
                    : null,
                onTap:
                    widget.invited[friend.id] == true ||
                        widget.recent.contains(friend.id)
                    ? null
                    : () => Navigator.pop(context, friend),
              ),
            if (_busy) const LinearProgressIndicator(),
            if (!_busy && _more)
              TextButton(
                onPressed: _load,
                child: Text(_failed ? 'Tentar novamente' : 'Ver mais amigos'),
              ),
            if (!_more && _friends.isEmpty)
              const Text(
                'Você ainda não tem amigos disponíveis para convidar.',
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
    ],
  );
}

class _EditProgressDialog extends StatefulWidget {
  const _EditProgressDialog({
    required this.kind,
    required this.current,
    required this.suggestion,
  });
  final MediaKind kind;
  final FriendsWorkProgress? current, suggestion;

  @override
  State<_EditProgressDialog> createState() => _EditProgressDialogState();
}

class _EditProgressDialogState extends State<_EditProgressDialog> {
  final _form = GlobalKey<FormState>();
  FriendsWorkProgress? get _initial => widget.suggestion ?? widget.current;
  late final _season = TextEditingController(
    text: _initial?.season?.toString(),
  );
  late final _episode = TextEditingController(
    text: _initial?.episode?.toString(),
  );
  late final _percent = TextEditingController(
    text: _initial?.percent?.toString(),
  );
  late var _done = _initial?.done ?? false;

  @override
  void dispose() {
    _season.dispose();
    _episode.dispose();
    _percent.dispose();
    super.dispose();
  }

  Widget _number(
    TextEditingController controller,
    String label,
    int min,
    int max,
  ) => TextFormField(
    controller: controller,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(labelText: label),
    validator: (text) {
      final n = int.tryParse(text?.trim() ?? '');
      return n == null || n < min || n > max
          ? 'Use um número de $min a $max.'
          : null;
    },
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Compartilhar meu progresso'),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Só as pessoas deste grupo verão a posição que você enviar.',
            ),
            if (widget.kind == MediaKind.series ||
                widget.kind == MediaKind.anime) ...[
              if (widget.current?.absoluteEpisode case final episode?)
                Text('Progresso compartilhado: episódio $episode.'),
              _number(_season, 'Temporada', 0, 999),
              _number(_episode, 'Episódio', 1, 99999),
            ] else if (widget.kind == MediaKind.book)
              _number(_percent, 'Porcentagem do livro', 0, 100)
            else
              SwitchListTile(
                title: Text(
                  widget.kind == MediaKind.film ? 'Assistido' : 'Jogado',
                ),
                value: _done,
                onChanged: (value) => setState(() => _done = value),
              ),
          ],
        ),
      ),
    ),
    actions: [
      if (widget.current != null)
        TextButton(
          onPressed: () => Navigator.pop(context, (progress: null)),
          child: const Text('Remover meu progresso'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          final progress = switch (widget.kind) {
            MediaKind.series || MediaKind.anime => FriendsWorkProgress.episode(
              int.parse(_season.text.trim()),
              int.parse(_episode.text.trim()),
            ),
            MediaKind.book => FriendsWorkProgress.percent(
              int.parse(_percent.text.trim()),
            ),
            MediaKind.film || MediaKind.game => FriendsWorkProgress.done(_done),
          };
          Navigator.pop(context, (progress: progress));
        },
        child: const Text('Compartilhar'),
      ),
    ],
  );
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'friends_work.dart';
import 'friends_work_auto_sync.dart';
import 'library.dart';
import 'social_connections.dart';
import 'social_notifications.dart';
import 'social_remote_library.dart';

/// One Community route serves the home shortcut and a work's detail shortcut.
class FriendsCommunityPage extends StatefulWidget {
  const FriendsCommunityPage({
    super.key,
    required this.user,
    required this.library,
    required this.onOpen,
    this.focus,
    this.showWithFriends = false,
    this.cache,
    this.clientFactory,
    this.friendsService,
    this.autoSync,
  });

  final String user;
  final List<MediaEntry> library;
  final SocialOpenWork onOpen;
  final FriendsWorkReference? focus;
  final bool showWithFriends;
  final SocialFeedCache? cache;
  final http.Client Function()? clientFactory;
  final FriendsWorkAccess? friendsService;
  final FriendsWorkAutoSync? autoSync;

  @override
  State<FriendsCommunityPage> createState() => _FriendsCommunityPageState();
}

class _FriendsCommunityPageState extends State<FriendsCommunityPage> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _service =
      widget.friendsService ?? FriendsWorkService(MiauCloud(_client));
  late bool _withFriends = widget.showWithFriends || widget.focus != null;
  FriendsWorkReference? _focus;
  final _accountRevision = MiauCloud.localAccountRevision.value;

  @override
  void initState() {
    super.initState();
    _focus = widget.focus;
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Comunidade')),
    body: ValueListenableBuilder<int>(
      valueListenable: MiauCloud.localAccountRevision,
      builder: (context, revision, _) => revision != _accountRevision
          ? const Center(
              child: Text('A Conta Miau mudou. Abra a Comunidade novamente.'),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Atividades')),
                      ButtonSegment(value: true, label: Text('Com amigos')),
                    ],
                    selected: {_withFriends},
                    onSelectionChanged: (value) =>
                        setState(() => _withFriends = value.single),
                  ),
                ),
                Expanded(
                  child: _withFriends
                      ? FriendsWorkPanel(
                          key: ValueKey(_focus?.key),
                          service: _service,
                          user: widget.user,
                          library: widget.library,
                          focus: _focus,
                          autoSync: widget.autoSync,
                          onFocus: (next) => setState(() => _focus = next),
                        )
                      : SocialFeedPage(
                          user: widget.user,
                          onOpen: widget.onOpen,
                          library: widget.library,
                          popup: true,
                          cache: widget.cache,
                          clientFactory: widget.clientFactory,
                        ),
                ),
              ],
            ),
    ),
  );
}

class FriendsWorkPanel extends StatefulWidget {
  const FriendsWorkPanel({
    super.key,
    required this.service,
    required this.user,
    required this.library,
    required this.onFocus,
    this.focus,
    this.autoSync,
  });

  final FriendsWorkAccess service;
  final String user;
  final List<MediaEntry> library;
  final FriendsWorkReference? focus;
  final ValueChanged<FriendsWorkReference?> onFocus;
  final FriendsWorkAutoSync? autoSync;

  @override
  State<FriendsWorkPanel> createState() => _FriendsWorkPanelState();
}

class _FriendsWorkPanelState extends State<FriendsWorkPanel> {
  List<FriendsWorkGroup> _groups = const [];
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
      if (_available) setState(() => _groups = groups);
    } catch (_) {
      if (_available) {
        setState(() => _error = 'Não foi possível carregar. Tente de novo.');
      }
    } finally {
      if (_available) setState(() => _busy = false);
    }
  }

  Future<void> _mutate(Future<void> Function() action) async {
    if (!_available || _saving || _busy) return;
    setState(() => _saving = true);
    try {
      await action();
      await _load();
    } catch (_) {
      if (mounted && !_invalidAccount) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível concluir. Tente de novo.'),
          ),
        );
      }
    } finally {
      if (_available) setState(() => _saving = false);
    }
  }

  Future<void> _invite(FriendsWorkReference work) async {
    final candidate = await showDialog<SocialPerson>(
      context: context,
      builder: (_) => _InviteFriendDialog(
        load: (offset) => widget.service.friends(widget.user, offset: offset),
      ),
    );
    if (candidate == null || !mounted || _invalidAccount) return;
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enviar convite?'),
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
            child: const Text('Convidar'),
          ),
        ],
      ),
    );
    if (send == true && _available) {
      await _mutate(
        () => widget.service.invite(widget.user, candidate.id, work),
      );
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
        child: Text('A Conta Miau mudou. Abra a Comunidade novamente.'),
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
              ListTile(
                key: ValueKey(work.key),
                leading: Icon(
                  pending ? Icons.mail_outline : Icons.group_outlined,
                ),
                title: Text(work.title),
                subtitle: Text(pending ? 'Ver convite' : 'Ver progresso'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => widget.onFocus(work),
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

class _InviteFriendDialog extends StatefulWidget {
  const _InviteFriendDialog({required this.load});
  final Future<List<SocialPerson>> Function(int) load;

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
                onTap: () => Navigator.pop(context, friend),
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

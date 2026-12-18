// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'library.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_profile_view.dart';
import 'social_remote_library.dart';

enum _Mode { search, following, followers, requests, sentRequests, blocked }

class SocialConnectionsPage extends StatefulWidget {
  const SocialConnectionsPage({
    super.key,
    required this.expectedUser,
    this.onOpen,
    this.openRequests = false,
    this.initialList,
    this.initialQuery = '',
    this.library = const [],
  });
  final bool openRequests;
  final List<MediaEntry> library;
  final SocialConnectionList? initialList;
  final String initialQuery;

  final SocialOpenWork? onOpen;

  final String expectedUser;

  @override
  State<SocialConnectionsPage> createState() => _SocialConnectionsPageState();
}

class _SocialConnectionsPageState extends State<SocialConnectionsPage> {
  final _client = http.Client();
  final _query = TextEditingController();
  final _feedCache = SocialFeedCache();
  late final _cloud = MiauCloud(_client);
  late final _connections = SocialConnections(_cloud);
  final _people = <SocialPerson>[];
  final _following = <String, bool>{};
  late _Mode _mode = widget.openRequests
      ? _Mode.requests
      : widget.initialList == null
      ? _Mode.search
      : _Mode.values.byName(widget.initialList!.name);
  bool _busy = false;
  bool _more = false;
  bool _searched = false;
  String? _error;

  String get _user => widget.expectedUser;

  @override
  void initState() {
    super.initState();
    _query.text = widget.initialQuery;
    if (_mode != _Mode.search || _query.text.isNotEmpty) _load();
  }

  @override
  void dispose() {
    _query.dispose();
    _client.close();
    super.dispose();
  }

  DateTime? _lastRefresh;
  String? _refreshScope;

  Future<void> _refresh() async {
    if (_busy || (_mode == _Mode.search && _query.text.trim().length < 3)) {
      return;
    }
    final scope = '$_mode:${_query.text.trim()}';
    final now = DateTime.now();
    final last = _lastRefresh;
    if (_refreshScope == scope &&
        last != null &&
        now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _refreshScope = scope;
    _lastRefresh = now;
    await _load();
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final List<SocialPerson> result;
      var statuses = <String, bool>{};
      if (_mode == _Mode.search) {
        result = await _connections.search(
          _query.text,
          expectedUser: _user,
          after: append && _people.isNotEmpty ? _people.last.username : null,
        );
        statuses = await _connections.followingStatus(
          result,
          expectedUser: _user,
        );
      } else {
        final kind = SocialConnectionList.values.byName(_mode.name);
        result = await _connections.list(
          kind,
          expectedUser: _user,
          after: append && _people.isNotEmpty ? _people.last.id : null,
        );
      }
      if (!mounted) return;
      setState(() {
        if (!append) {
          _people.clear();
          _following.clear();
        }
        _following.addAll(statuses);
        _people.addAll(result);
        _searched = true;
        _more = result.length == SocialConnections.pageSize;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _people.clear();
        _more = false;
        _error = _message(error);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(Object error) =>
      error is CloudFailure ? error.message : AppFailure.describe(error);

  Future<void> _act(String action, SocialPerson person) async {
    if (_busy) return;
    if (action == 'block') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Bloquear perfil?'),
          content: const Text('As relações nos dois sentidos serão removidas.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Bloquear'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      switch (action) {
        case 'follow':
          await _connections.follow(person.id, expectedUser: _user);
        case 'accept':
          await _connections.accept(person.id, expectedUser: _user);
        case 'remove':
          await _connections.remove(
            person.id,
            expectedUser: _user,
            incoming: _mode == _Mode.followers || _mode == _Mode.requests,
          );
        case 'block':
          await _connections.block(person.id, expectedUser: _user);
        case 'unblock':
          await _connections.unblock(person.id, expectedUser: _user);
      }
      if (!mounted) return;
      if (_mode == _Mode.search) {
        final statuses = await _connections.followingStatusForIds([
          person.id,
        ], expectedUser: _user);
        if (!mounted) return;
        setState(() {
          _following.remove(person.id);
          _following.addAll(statuses);
        });
      } else {
        setState(() => _people.removeWhere((row) => row.id == person.id));
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Relação atualizada.')));
    } catch (error) {
      if (mounted) {
        setState(() {
          _people.clear();
          _more = false;
          _error = _message(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _label(_Mode mode) => switch (mode) {
    _Mode.search => 'Buscar',
    _Mode.following => 'Seguindo',
    _Mode.followers => 'Seguidores',
    _Mode.requests => 'Recebidas',
    _Mode.sentRequests => 'Enviadas',
    _Mode.blocked => 'Bloqueados',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Amigos'),
      actions: [
        if (MediaQuery.sizeOf(context).width >= 720 && _mode != _Mode.search)
          IconButton(
            tooltip: 'Atualizar',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () async {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => SocialFeedPage(
                            user: _user,
                            onOpen: widget.onOpen,
                            cache: _feedCache,
                            library: widget.library,
                          ),
                        ),
                      );
                      if (mounted && _mode != _Mode.search) await _load();
                    },
              icon: const Icon(Icons.dynamic_feed_rounded),
              label: const Text('Atividades'),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final mode in _Mode.values)
                ChoiceChip(
                  label: Text(_label(mode)),
                  selected: _mode == mode,
                  onSelected: _busy
                      ? null
                      : (_) {
                          if (_mode == mode) return;
                          setState(() {
                            _mode = mode;
                            _people.clear();
                            _following.clear();
                            _searched = false;
                            _more = false;
                            _error = null;
                          });
                          if (mode != _Mode.search) _load();
                        },
                ),
            ],
          ),
          if (_mode == _Mode.search)
            TextField(
              controller: _query,
              enabled: !_busy,
              autocorrect: false,
              maxLength: 50,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {
                _people.clear();
                _following.clear();
                _searched = false;
                _more = false;
              }),
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                labelText: 'Nome ou @username',
                helperText: 'Digite pelo menos 3 caracteres',
                suffixIcon: IconButton(
                  tooltip: 'Buscar',
                  onPressed: _busy ? null : () => _load(),
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (!_busy && _error != null)
            OutlinedButton(
              onPressed: () => _load(),
              child: const Text('Tentar novamente'),
            ),
          if (!_busy && _searched && _people.isEmpty && _error == null)
            const Text('Nenhum perfil encontrado.'),
          for (final person in _people)
            Card(
              key: ValueKey(person.id),
              child: ListTile(
                leading: SocialAvatar(
                  index: person.avatar,
                  photoPng: person.photoPng,
                ),
                title: Text(person.name),
                onTap:
                    _busy || _mode == _Mode.blocked || person.username.isEmpty
                    ? null
                    : () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => VisitorSocialProfilePage(
                              profileId: person.id,
                              expectedUser: _user,
                              onOpen: widget.onOpen,
                            ),
                          ),
                        );
                        if (mounted) await _load();
                      },
                subtitle: Text(
                  [
                    if (person.username.isNotEmpty) '@${person.username}',
                    if (_mode == _Mode.sentRequests) 'Aguardando aprovação',
                    if (person.biography.isNotEmpty) person.biography,
                  ].join('\n'),
                ),
                trailing: _mode == _Mode.search
                    ? TextButton(
                        onPressed: _busy
                            ? null
                            : () => _act(
                                _following.containsKey(person.id)
                                    ? 'remove'
                                    : 'follow',
                                person,
                              ),
                        child: Text(
                          _following[person.id] == true
                              ? 'Seguindo'
                              : _following[person.id] == false
                              ? 'Solicitado'
                              : person.isPrivate
                              ? 'Solicitar'
                              : 'Seguir',
                        ),
                      )
                    : PopupMenuButton<String>(
                        enabled: !_busy,
                        onSelected: (action) => _act(action, person),
                        itemBuilder: (_) => [
                          if (_mode == _Mode.search)
                            const PopupMenuItem(
                              value: 'follow',
                              child: Text('Seguir'),
                            ),
                          if (_mode == _Mode.requests)
                            const PopupMenuItem(
                              value: 'accept',
                              child: Text('Aceitar'),
                            ),
                          if (_mode != _Mode.search && _mode != _Mode.blocked)
                            PopupMenuItem(
                              value: 'remove',
                              child: Text(
                                _mode == _Mode.requests
                                    ? 'Recusar'
                                    : _mode == _Mode.sentRequests
                                    ? 'Cancelar solicitação'
                                    : _mode == _Mode.following
                                    ? 'Deixar de seguir'
                                    : 'Remover seguidor',
                              ),
                            ),
                          if (_mode == _Mode.blocked)
                            const PopupMenuItem(
                              value: 'unblock',
                              child: Text('Desbloquear'),
                            )
                          else
                            const PopupMenuItem(
                              value: 'block',
                              child: Text('Bloquear'),
                            ),
                        ],
                      ),
              ),
            ),
          if (_more)
            OutlinedButton(
              onPressed: _busy ? null : () => _load(append: true),
              child: const Text('Carregar mais'),
            ),
        ],
      ),
    ),
  );
}

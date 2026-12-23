// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'library.dart';
import 'miau_accept_decline.dart';
import 'miau_spacing.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_profile_view.dart';
import 'social_notifications.dart';
import 'social_remote_library.dart';

enum _Mode { friends, search, requests, blocked }

class SocialConnectionsPage extends StatefulWidget {
  const SocialConnectionsPage({
    super.key,
    required this.expectedUser,
    this.onOpen,
    this.openRequests = false,
    this.initialList,
    this.initialQuery = '',
    this.library = const [],
    this.clientFactory,
  });
  final bool openRequests;
  final http.Client Function()? clientFactory;
  final List<MediaEntry> library;
  final SocialConnectionList? initialList;
  final String initialQuery;

  final SocialOpenWork? onOpen;

  final String expectedUser;

  @override
  State<SocialConnectionsPage> createState() => _SocialConnectionsPageState();
}

class _SocialConnectionsPageState extends State<SocialConnectionsPage> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  final _query = TextEditingController();
  late final _cloud = MiauCloud(_client);
  late final _connections = SocialConnections(_cloud);
  final _people = <SocialPerson>[];
  late final _friendships = SocialNotifications(_cloud);
  final _requests = <String, FriendRequestNotice>{};
  int _offset = 0;
  late _Mode _mode = switch ((widget.openRequests, widget.initialList)) {
    (true, _) || (_, SocialConnectionList.requests) => _Mode.requests,
    (_, SocialConnectionList.blocked) => _Mode.blocked,
    _ => widget.initialQuery.isNotEmpty ? _Mode.search : _Mode.friends,
  };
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
      final offset = append ? _offset : 0;
      final requests = _mode == _Mode.requests
          ? await _friendships.friendRequests(_user, offset: offset)
          : const <FriendRequestNotice>[];
      final result = switch (_mode) {
        _Mode.friends => await _friendships.friends(_user, offset: offset),
        _Mode.search => await _connections.search(
          _query.text,
          expectedUser: _user,
          after: append && _people.isNotEmpty ? _people.last.username : null,
        ),
        _Mode.requests => [
          for (final request in requests)
            SocialPerson(id: request.sender, username: '', name: request.name),
        ],
        _Mode.blocked => await _connections.list(
          SocialConnectionList.blocked,
          expectedUser: _user,
          after: append && _people.isNotEmpty ? _people.last.id : null,
        ),
      };
      if (!mounted) return;
      final pageSize = switch (_mode) {
        _Mode.friends => SocialNotifications.friendPageSize,
        _Mode.requests => SocialNotifications.friendRequestPageSize,
        _ => SocialConnections.pageSize,
      };
      setState(() {
        if (!append) {
          _people.clear();
          _requests.clear();
        }
        for (final request in requests) {
          _requests[request.sender] = request;
        }
        final known = _people.map((person) => person.id).toSet();
        _people.addAll(result.where((person) => known.add(person.id)));
        _offset = offset + result.length;
        _searched = true;
        _more = result.length == pageSize && _offset <= 5000;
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
    final remove = action == 'remove';
    if (remove && person.friendshipRequestId == null) return;
    if (action == 'block' || remove) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(remove ? 'Remover amizade?' : 'Bloquear perfil?'),
          content: Text(
            remove
                ? 'Vocês deixarão de ser amigos no Miauboxd.'
                : 'As relações nos dois sentidos serão removidas.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(remove ? 'Remover' : 'Bloquear'),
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
        case 'accept':
        case 'decline':
          final request = _requests[person.id];
          if (request != null) {
            await _friendships.resolveFriendRequest(
              _user,
              request,
              accept: action == 'accept',
            );
          }
        case 'remove':
          await _friendships.changeFriendship(
            _user,
            person.id,
            FriendshipAction.remove,
            person.friendshipRequestId,
          );
        case 'block':
          await _connections.block(person.id, expectedUser: _user);
        case 'unblock':
          await _connections.unblock(person.id, expectedUser: _user);
      }
      if (!mounted) return;
      setState(() => _busy = false);
      await _load();
      if (!mounted || action == 'accept' || action == 'decline') return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            remove && _people.any((p) => p.id == person.id)
                ? 'A lista mudou. Confira a amizade atual antes de remover.'
                : 'Relação atualizada.',
          ),
        ),
      );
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
    _Mode.friends => 'Amigos',
    _Mode.requests => 'Pedidos',
    _Mode.blocked => 'Bloqueados',
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Amigos')),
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
                            _requests.clear();
                            _offset = 0;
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
                _requests.clear();
                _offset = 0;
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
            Text(switch (_mode) {
              _Mode.friends => 'Você ainda não tem amigos por aqui.',
              _Mode.requests => 'Nenhum pedido de amizade pendente.',
              _Mode.blocked => 'Nenhum perfil bloqueado.',
              _Mode.search => 'Nenhum perfil encontrado.',
            }),
          for (final person in _people)
            Card(
              key: ValueKey(person.id),
              child: ListTile(
                leading: SocialAvatar(
                  index: person.avatar,
                  photoPng: person.photoPng,
                ),
                title: Text(
                  _mode == _Mode.requests
                      ? '${person.name} quer ser seu amigo(a)'
                      : person.name,
                ),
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
                subtitle:
                    person.username.isEmpty &&
                        person.biography.isEmpty &&
                        _mode != _Mode.requests
                    ? null
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (person.username.isNotEmpty ||
                              person.biography.isNotEmpty)
                            Text(
                              [
                                if (person.username.isNotEmpty)
                                  '@${person.username}',
                                if (person.biography.isNotEmpty)
                                  person.biography,
                              ].join('\n'),
                            ),
                          if (_mode == _Mode.requests) ...[
                            if (person.username.isNotEmpty ||
                                person.biography.isNotEmpty)
                              const SizedBox(height: MiauSpacing.buttonGap),
                            MiauAcceptDecline(
                              onAccept: _busy
                                  ? null
                                  : () => _act('accept', person),
                              onDecline: _busy
                                  ? null
                                  : () => _act('decline', person),
                            ),
                          ],
                        ],
                      ),
                trailing: _mode == _Mode.requests
                    ? null
                    : PopupMenuButton<String>(
                        enabled: !_busy,
                        tooltip: 'Opções de amizade',
                        onSelected: (action) => _act(action, person),
                        itemBuilder: (_) => [
                          if (_mode == _Mode.friends &&
                              person.friendshipRequestId != null)
                            const PopupMenuItem(
                              value: 'remove',
                              child: Text('Remover amizade'),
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

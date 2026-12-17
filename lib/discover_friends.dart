// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'cloud_backup.dart';
import 'library.dart';
import 'social_connections.dart';
import 'social_connections_page.dart';
import 'social_library.dart';
import 'social_remote_library.dart';

/// Compact, bounded preview. Session-only cache; no polling or cover requests.
class DiscoverFriends extends StatefulWidget {
  const DiscoverFriends({
    super.key,
    required this.active,
    required this.onOpen,
    this.onAccount,
    this.clientFactory,
    this.library = const [],
  });
  final bool active;
  final List<MediaEntry> library;
  final Future<void> Function(MediaEntry) onOpen;
  final VoidCallback? onAccount;
  final http.Client Function()? clientFactory;
  @override
  State<DiscoverFriends> createState() => _DiscoverFriendsState();
}

class _DiscoverFriendsState extends State<DiscoverFriends> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  String? _user;
  List<SocialActivity> _events = [];
  final _revealed = <String>{};
  final _feedCache = SocialFeedCache();
  bool _busy = false, _error = false;
  int _generation = 0;
  bool _verified = false;
  DateTime? _loadedAt;
  int _loadedRevision = -1;
  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant DiscoverFriends oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load();
    if (!widget.active && oldWidget.active) {
      _generation++;
      _busy = false;
      _verified = false;
      _revealed.clear();
    }
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    if (!widget.active) return;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = false;
    });
    try {
      await _cloud.readSession();
      final user = _cloud.userId;
      if (!mounted || generation != _generation) return;
      setState(() {
        if (user != _user) {
          _feedCache.clear();
          _events = [];
          _loadedAt = null;
          _revealed.clear();
        }
        _user = user;
        _verified = true;
      });
      if (user == null) {
        setState(() => _events = []);
        return;
      }
      if (!force &&
          _loadedAt != null &&
          _loadedRevision == SocialConnections.revision &&
          DateTime.now().difference(_loadedAt!) < const Duration(minutes: 2)) {
        return;
      }
      final revision = SocialConnections.revision;
      final events = await SocialLibrary(
        _cloud,
      ).feed(expectedUser: user, limit: 3);
      if (!mounted || generation != _generation) return;
      setState(() {
        _events = events;
        _revealed.clear();
        _loadedAt = DateTime.now();
        _loadedRevision = revision;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _error = true;
          _verified = false;
          _events = [];
          _loadedAt = null;
        });
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _reveal(SocialActivity event) async {
    final user = _user;
    final generation = _generation;
    if (user == null || _busy || !_verified) return;
    if (_revealed.contains(event.id)) {
      setState(() => _revealed.remove(event.id));
      return;
    }
    try {
      final allowed = await SocialLibrary(_cloud).activityVisible(
        event.owner,
        event.work.key,
        expectedUser: user,
        at: event.at,
      );
      if (!mounted ||
          generation != _generation ||
          user != _user ||
          !widget.active) {
        return;
      }
      setState(() {
        if (allowed) {
          _revealed.add(event.id);
        } else {
          _events.remove(event);
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _events.remove(event));
      }
    }
  }

  Future<void> _open(bool people) async {
    if (_busy) return;
    await _cloud.readSession();
    if (!mounted) return;
    final user = _cloud.userId;
    if (user == null) {
      widget.onAccount?.call();
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => people
            ? SocialConnectionsPage(
                expectedUser: user,
                onOpen: widget.onOpen,
                library: widget.library,
              )
            : SocialFeedPage(
                user: user,
                onOpen: widget.onOpen,
                cache: _feedCache,
                library: widget.library,
              ),
      ),
    );
    if (mounted) await _load(force: true);
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'O que meus amigos estão fazendo?',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: _busy ? null : () => _open(true),
                  icon: const Icon(Icons.person_search_outlined),
                  label: const Text('Buscar pessoas'),
                ),
              ),
              if (_user != null)
                IconButton(
                  tooltip: 'Atualizar atividades',
                  onPressed: _busy ? null : () => _load(force: true),
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
          if (_busy && _events.isEmpty) const LinearProgressIndicator(),
          if (!_busy && _user == null && !_error)
            const Text(
              'Entre na Conta Miau para encontrar pessoas e acompanhar suas atividades.',
            ),
          if (_error) const Text('Atividades indisponíveis. Tente atualizar.'),
          if (!_busy && _user != null && !_error && _events.isEmpty)
            const Text('Siga pessoas para ver suas atividades aqui.'),
          for (final event in _verified ? _events : <SocialActivity>[])
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person_outline_rounded),
              title: Text('@${event.username}'),
              subtitle: Text(
                _revealed.contains(event.id)
                    ? '${event.work.title} · ${event.episode == null ? sharedStatus(event.work.status) : 'Episódio ${event.episode}'}'
                    : 'Registrou uma atividade · possível spoiler',
              ),
              trailing: TextButton(
                onPressed: _busy ? null : () => _reveal(event),
                child: Text(
                  _revealed.contains(event.id) ? 'Ocultar' : 'Revelar',
                ),
              ),
              onTap: _busy ? null : () => _open(false),
            ),
          if (_user != null)
            TextButton(
              onPressed: _busy ? null : () => _open(false),
              child: const Text('Ver todas as atividades'),
            ),
        ],
      ),
    ),
  );
}

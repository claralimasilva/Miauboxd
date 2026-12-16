// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'app_failure.dart';
import 'cloud_backup.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_connections_page.dart';
import 'social_notifications.dart';
import 'social_profile_view.dart';
import 'social_remote_library.dart';
import 'social_review_thread.dart';

class SocialInboxButton extends StatefulWidget {
  const SocialInboxButton({
    super.key,
    required this.user,
    this.onOpen,
    this.color,
  });
  final Color? color;
  final String user;
  final SocialOpenWork? onOpen;
  @override
  State<SocialInboxButton> createState() => _SocialInboxButtonState();
}

class _SocialInboxButtonState extends State<SocialInboxButton> {
  bool _unread = false;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(covariant SocialInboxButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user != widget.user) {
      _unread = false;
      _check();
    }
  }

  Future<void> _check() async {
    final generation = ++_generation;
    final client = http.Client();
    try {
      final unread = await SocialNotifications(
        MiauCloud(client),
      ).unread(widget.user);
      if (mounted && generation == _generation) {
        setState(() => _unread = unread);
      }
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _unread = false);
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Notificações sociais',
    color: widget.color,
    icon: Badge(
      isLabelVisible: _unread,
      child: const Icon(Icons.notifications_none_rounded),
    ),
    onPressed: () async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              SocialNotificationsPage(user: widget.user, onOpen: widget.onOpen),
        ),
      );
      if (mounted) await _check();
    },
  );
}

/// Home entry point: resolves the current session without retaining credentials.
class HomeSocialInboxButton extends StatefulWidget {
  const HomeSocialInboxButton({
    super.key,
    this.onOpen,
    required this.onAccount,
  });
  final SocialOpenWork? onOpen;
  final VoidCallback onAccount;

  @override
  State<HomeSocialInboxButton> createState() => _HomeSocialInboxButtonState();
}

class _HomeSocialInboxButtonState extends State<HomeSocialInboxButton> {
  late final Future<String?> _user = _readUser();

  Future<String?> _readUser() async {
    final client = http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      return cloud.userId;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _user,
    builder: (context, snapshot) {
      final user = snapshot.data;
      if (user != null) {
        return SocialInboxButton(
          user: user,
          onOpen: widget.onOpen,
          color: Colors.white,
        );
      }
      return IconButton(
        tooltip: 'Notificações sociais',
        color: Colors.white,
        onPressed: snapshot.connectionState == ConnectionState.done
            ? widget.onAccount
            : null,
        icon: const Icon(Icons.notifications_none_rounded),
      );
    },
  );
}

class SocialNotificationsPage extends StatefulWidget {
  const SocialNotificationsPage({super.key, required this.user, this.onOpen});
  final String user;
  final SocialOpenWork? onOpen;
  @override
  State<SocialNotificationsPage> createState() =>
      _SocialNotificationsPageState();
}

class _SocialNotificationsPageState extends State<SocialNotificationsPage> {
  final _client = http.Client();
  late final _service = SocialNotifications(MiauCloud(_client));
  late final _connections = SocialConnections(MiauCloud(_client));
  final _rows = <SocialNotice>[];
  final _following = <String, bool>{};
  bool? _enabled;
  bool _busy = false, _more = false;
  int _offset = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  String _message(Object error) =>
      error is CloudFailure ? error.message : AppFailure.describe(error);

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final enabled = await _service.enabled(widget.user);
      final data = enabled
          ? await _service.list(widget.user, offset: append ? _offset : 0)
          : <SocialNotice>[];
      final following = await _connections.followingStatusForIds(
        data.where((row) => row.kind <= 1).map((row) => row.actor),
        expectedUser: widget.user,
      );
      if (!mounted) return;
      setState(() {
        if (!append) {
          _rows.clear();
          _following.clear();
          _offset = 0;
        }
        _following.addAll(following);
        _enabled = enabled;
        _offset += data.length;
        _more = data.length == SocialNotifications.pageSize;
        for (final row in data) {
          if (!_rows.any((r) => r.id == row.id)) _rows.add(row);
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _rows.clear();
          _enabled = null;
          _more = false;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _message(error);
        });
      }
    }
  }

  Future<void> _followBack(SocialNotice row) async {
    final status = await _connections.followingStatusForIds([
      row.actor,
    ], expectedUser: widget.user);
    if (!status.containsKey(row.actor)) {
      await _connections.follow(row.actor, expectedUser: widget.user);
    }
  }

  Future<void> _accept(SocialNotice row) => _change(() async {
    await _connections.accept(row.actor, expectedUser: widget.user);
    if (!mounted || _following.containsKey(row.actor)) return;
    final followBack = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Solicitação aceita'),
        content: Text('Deseja seguir @${row.username} de volta?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Agora não'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Seguir de volta'),
          ),
        ],
      ),
    );
    if (mounted && followBack == true) await _followBack(row);
  });

  Widget _followActions(SocialNotice row) {
    final status = _following[row.actor];
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        if (row.kind == 0) ...[
          FilledButton(
            onPressed: _busy ? null : () => _accept(row),
            child: const Text('Aceitar'),
          ),
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _change(
                    () => _connections.remove(
                      row.actor,
                      expectedUser: widget.user,
                      incoming: true,
                    ),
                  ),
            child: const Text('Recusar'),
          ),
        ] else
          FilledButton.tonal(
            onPressed: _busy || status != null
                ? null
                : () => _change(() async {
                    await _followBack(row);
                    await _service.mark(widget.user, row.id);
                  }),
            child: Text(
              status == true
                  ? 'Seguindo'
                  : status == false
                  ? 'Solicitado'
                  : 'Seguir de volta',
            ),
          ),
      ],
    );
  }

  Future<void> _open(SocialNotice row) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (row.kind <= 2) {
        await _service.mark(widget.user, row.id);
        if (!mounted) return;
        if (row.kind == 0) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => SocialConnectionsPage(
                expectedUser: widget.user,
                onOpen: widget.onOpen,
                openRequests: true,
              ),
            ),
          );
        } else {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => VisitorSocialProfilePage(
                profileId: row.actor,
                expectedUser: widget.user,
                onOpen: widget.onOpen,
              ),
            ),
          );
        }
      } else {
        final allowed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Revelar conversa?'),
            content: const Text('A conversa pode conter spoilers.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Revelar'),
              ),
            ],
          ),
        );
        if (!mounted || allowed != true) return;
        final target = await _service.target(widget.user, row);
        if (target == null) {
          throw const CloudFailure('A publicação não está mais disponível.');
        }
        await _service.mark(widget.user, row.id);
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          builder: (_) => SocialReviewThreadDialog.fromNotice(
            root: target.root,
            author: target.author,
            handle: target.handle,
            user: widget.user,
            activity: target.activity,
            focus: target.focus,
            contextLabel: target.contextLabel,
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_message(error))));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }

  String _date(DateTime date) {
    final d = date.toLocal();
    return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Notificações'),
      actions: [
        IconButton(
          tooltip: 'Marcar todas como lidas',
          onPressed: _busy || _enabled != true
              ? null
              : () => _change(() => _service.markAll(widget.user)),
          icon: const Icon(Icons.done_all_rounded),
        ),
        IconButton(
          tooltip: 'Atualizar',
          onPressed: _busy ? null : () => _load(),
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (_enabled != null)
          SwitchListTile(
            dense: true,
            title: const Text('Notificações sociais'),
            subtitle: const Text(
              'Curtidas, respostas, menções e seguidores. Apenas no aplicativo.',
            ),
            value: _enabled!,
            onChanged: _busy
                ? null
                : (value) =>
                      _change(() => _service.setEnabled(widget.user, value)),
          ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ...[
          Text(_error!),
          TextButton(
            onPressed: _busy ? null : () => _load(),
            child: const Text('Tentar novamente'),
          ),
        ],
        if (_enabled == false)
          const ListTile(
            title: Text('Notificações desativadas.'),
            subtitle: Text('Ative para receber novas interações.'),
          ),
        if (_enabled == true && _rows.isEmpty && !_busy)
          const ListTile(title: Text('Nenhuma notificação recente.')),
        for (final row in _rows)
          ListTile(
            key: ValueKey(row.id),
            leading: SocialAvatar(index: row.avatar),
            title: Text(
              '@${row.username} ${row.label}',
              style: TextStyle(
                fontWeight: row.seen ? FontWeight.normal : FontWeight.bold,
              ),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_date(row.at)),
                if (row.kind <= 1) _followActions(row),
              ],
            ),
            trailing: row.seen
                ? null
                : Icon(
                    Icons.circle,
                    size: 9,
                    color: Theme.of(context).colorScheme.primary,
                  ),
            onTap: _busy ? null : () => _open(row),
          ),
        if (_more)
          TextButton(
            onPressed: _busy ? null : () => _load(append: true),
            child: const Text('Carregar mais'),
          ),
      ],
    ),
  );
}

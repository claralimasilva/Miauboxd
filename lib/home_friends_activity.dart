// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'library.dart';
import 'friends_work_page.dart';
import 'friends_work_auto_sync.dart';
import 'social_remote_library.dart';

/// The friends feed is loaded only after an explicit tap. No hidden Discover
/// preview, no timer, no work catalog hydration just to show the popup.
class HomeFriendsActivityButton extends StatefulWidget {
  const HomeFriendsActivityButton({
    super.key,
    required this.onOpen,
    this.onAccount,
    this.library = const [],
    this.clientFactory,
    this.cache,
    this.autoSync,
  });
  final SocialOpenWork onOpen;
  final VoidCallback? onAccount;
  final List<MediaEntry> library;
  final http.Client Function()? clientFactory;
  final SocialFeedCache? cache;
  final FriendsWorkAutoSync? autoSync;

  @override
  State<HomeFriendsActivityButton> createState() =>
      _HomeFriendsActivityButtonState();
}

class _HomeFriendsActivityButtonState extends State<HomeFriendsActivityButton> {
  bool _opening = false;
  late final _cache = widget.cache ?? SocialFeedCache();

  Future<void> _open() async {
    if (_opening) return;
    setState(() => _opening = true);
    final client = widget.clientFactory?.call() ?? http.Client();
    try {
      final cloud = MiauCloud(client);
      await cloud.readSession();
      if (!mounted) return;
      final user = cloud.userId;
      if (user == null) {
        _cache.clear();
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Atividades dos amigos'),
            content: const Text(
              'Entre na Conta Miau para acompanhar as atividades dos seus amigos.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Fechar'),
              ),
              if (widget.onAccount != null)
                FilledButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                    widget.onAccount?.call();
                  },
                  child: const Text('Entrar na conta'),
                ),
            ],
          ),
        );
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) {
          final size = MediaQuery.sizeOf(context);
          return Dialog(
            clipBehavior: Clip.antiAlias,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 24,
            ),
            child: SizedBox(
              width: 600,
              height: size.height * .78,
              child: FriendsCommunityPage(
                user: user,
                onOpen: widget.onOpen,
                library: widget.library,
                cache: _cache,
                autoSync: widget.autoSync,
                clientFactory: widget.clientFactory,
              ),
            ),
          );
        },
      );
    } finally {
      client.close();
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Atividades dos amigos',
    color: Colors.white,
    onPressed: _opening ? null : _open,
    icon: const Icon(Icons.dynamic_feed_rounded),
  );
}

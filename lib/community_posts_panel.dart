// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'community_posts.dart';
import 'library.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_profile_view.dart';
import 'social_review_interactions.dart';

/// New posts are independent of existing evaluations and are not cached
/// across account changes or route reopenings.
class CommunityPostsPanel extends StatefulWidget {
  const CommunityPostsPanel({
    super.key,
    required this.service,
    required this.user,
    required this.kind,
    required this.catalog,
    required this.episode,
    required this.workKey,
  });

  final CommunityPosts service;
  final String user, catalog, workKey;
  final MediaKind kind;
  final int episode;

  @override
  State<CommunityPostsPanel> createState() => _CommunityPostsPanelState();
}

class _CommunityPostsPanelState extends State<CommunityPostsPanel> {
  final _draft = TextEditingController();
  final _posts = <CommunityPost>[];
  bool _loading = false, _sending = false, _more = false, _loaded = false;
  String? _loadError, _sendError, _pendingId, _pendingBody;

  String _describe(Object error) =>
      error is CloudFailure ? error.message : AppFailure.describe(error);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    if (_loading || _sending) return;
    final revision = SocialConnections.revision;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final page = await widget.service.read(
        widget.kind,
        widget.catalog,
        widget.episode,
        user: widget.user,
        after: append && _posts.isNotEmpty ? _posts.last : null,
      );
      if (!mounted) return;
      if (revision != SocialConnections.revision) {
        throw const CloudFailure('As permissões mudaram. Atualize novamente.');
      }
      setState(() {
        if (!append) _posts.clear();
        final existing = _posts.map((post) => post.id).toSet();
        _posts.addAll(page.posts.where((post) => existing.add(post.id)));
        _more = page.more;
        _loaded = true;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _posts.clear();
          _more = false;
          _loaded = false;
          _loadError = _describe(error);
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _publish() async {
    final text = _draft.text.trim();
    if (_sending || _loading || text.isEmpty) return;
    if (_pendingBody != text || _pendingId == null) {
      _pendingBody = text;
      _pendingId = newSocialReplyId();
    }
    final revision = SocialConnections.revision;
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      final post = await widget.service.publish(
        widget.kind,
        widget.catalog,
        widget.episode,
        _pendingId!,
        text,
        user: widget.user,
        preferredWorkKey: widget.workKey,
      );
      if (!mounted) return;
      if (revision != SocialConnections.revision) {
        throw const CloudFailure('As permissões mudaram. Atualize novamente.');
      }
      setState(() {
        _posts.removeWhere((row) => row.id == post.id);
        _posts.insert(0, post);
        _draft.clear();
        _pendingBody = null;
        _pendingId = null;
      });
    } catch (error) {
      if (mounted) setState(() => _sendError = _describe(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final own = _posts.where((post) => post.author == widget.user).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text('Publicações', style: theme.textTheme.titleMedium),
            ),
            IconButton(
              tooltip: 'Atualizar publicações',
              onPressed: _loading || _sending ? null : () => _load(),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        if (_loaded)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (own == null)
                        const CircleAvatar(child: Icon(Icons.person_outline))
                      else
                        SocialAvatar(index: own.avatar),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _draft,
                          enabled: !_sending,
                          minLines: 2,
                          maxLines: 5,
                          maxLength: 2000,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            hintText: 'O que você achou?',
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_sendError != null)
                    Text(
                      _sendError!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed:
                          _sending || _loading || _draft.text.trim().isEmpty
                          ? null
                          : _publish,
                      child: Text(_sending ? 'Postando…' : 'Postar'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (_loading) const LinearProgressIndicator(),
        if (_loadError != null) ...[
          Text(_loadError!),
          TextButton(
            onPressed: _loading ? null : () => _load(),
            child: const Text('Tentar carregar publicações'),
          ),
        ],
        if (_loaded && !_loading && _posts.isEmpty)
          const Text('Ainda não há publicações.'),
        for (final post in _posts)
          _CommunityPostTile(
            key: ValueKey(post.id),
            post: post,
            user: widget.user,
            verified: !_loading,
          ),
        if (_more)
          TextButton(
            onPressed: _loading || _sending ? null : () => _load(append: true),
            child: const Text('Carregar mais publicações'),
          ),
      ],
    );
  }
}

class _CommunityPostTile extends StatelessWidget {
  const _CommunityPostTile({
    super.key,
    required this.post,
    required this.user,
    required this.verified,
  });

  final CommunityPost post;
  final String user;
  final bool verified;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final local = post.createdAt.toLocal();
    final labels = MaterialLocalizations.of(context);
    final date = labels.formatCompactDate(local);
    final time = labels.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: true,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SocialAvatar(index: post.avatar),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(post.name, style: theme.textTheme.titleSmall),
                      InkWell(
                        onTap: verified
                            ? () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => VisitorSocialProfilePage(
                                    profileId: post.author,
                                    expectedUser: user,
                                  ),
                                ),
                              )
                            : null,
                        child: Text(
                          '@${post.username}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        '$date · $time${post.editedAt == null ? '' : ' · Editado'}',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (verified) Text(post.body),
          ],
        ),
      ),
    );
  }
}

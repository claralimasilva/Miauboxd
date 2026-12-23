// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'community_posts.dart';
import 'miau_spacing.dart';
import 'social_avatar.dart';
import 'social_review_interactions.dart';

String communityError(Object error) =>
    error is CloudFailure ? error.message : AppFailure.describe(error);

Future<bool> confirmCommunityDelete(BuildContext context, String title) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    ) ==
    true;

class CommunityEditDialog extends StatefulWidget {
  const CommunityEditDialog({
    super.key,
    required this.initial,
    required this.save,
    this.limit = 2000,
    this.title = 'Editar comentário',
  });
  final String initial;
  final Future<void> Function(String) save;
  final int limit;
  final String title;

  @override
  State<CommunityEditDialog> createState() => _CommunityEditDialogState();
}

class _CommunityEditDialogState extends State<CommunityEditDialog> {
  late final _text = TextEditingController(text: widget.initial);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _text.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save(_text.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = communityError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _text,
            enabled: !_busy,
            minLines: 1,
            maxLines: null,
            maxLength: widget.limit,
            onChanged: (_) => setState(() {}),
          ),
          if (_error != null) Text(_error!),
        ],
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _busy || _text.text.trim().isEmpty ? null : _save,
          child: Text(_busy ? 'Salvando…' : 'Salvar'),
        ),
      ],
    ),
  );
}

class CommunityRepliesPage extends StatefulWidget {
  const CommunityRepliesPage({
    super.key,
    required this.post,
    required this.service,
    required this.user,
    this.onChanged,
    this.showPost = false,
  });
  final bool showPost;
  final CommunityPost post;
  final CommunityPosts service;
  final String user;
  final VoidCallback? onChanged;

  @override
  State<CommunityRepliesPage> createState() => _CommunityRepliesPageState();
}

class _CommunityRepliesPageState extends State<CommunityRepliesPage> {
  final _text = TextEditingController();
  final _rows = <CommunityPost>[];
  final _reactions = <String, CommunityReplyReaction>{};
  bool _busy = false, _more = false, _visible = false;
  String? _error, _pendingId, _pendingBody;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final summary = await widget.service.interactions([
        widget.post.id,
      ], user: widget.user);
      if (!summary.containsKey(widget.post.id)) {
        throw const CloudFailure('Publicação indisponível.');
      }
      final rows = await widget.service.replies(
        widget.post.id,
        user: widget.user,
        after: append && _rows.isNotEmpty ? _rows.last : null,
      );
      final reactions = await widget.service.replyReactions(
        widget.post.id,
        rows.map((row) => row.id).toList(),
        user: widget.user,
      );
      if (!mounted) return;
      setState(() {
        if (!append) {
          _rows.clear();
          _reactions.clear();
        }
        _reactions.addAll(reactions);
        final ids = _rows.map((row) => row.id).toSet();
        _rows.addAll(rows.where((row) => ids.add(row.id)));
        _more = rows.length == CommunityPosts.pageSize;
        _visible = true;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = communityError(error);
          _visible = false;
          _rows.clear();
          _reactions.clear();
          _more = false;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _like(CommunityPost row) async {
    final previous = _reactions[row.id];
    if (_busy || !_visible || previous == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final confirmed = await widget.service.setReplyLike(
        widget.post.id,
        row.id,
        user: widget.user,
        wanted: !previous.liked,
      );
      if (mounted) setState(() => _reactions[row.id] = confirmed);
    } catch (error) {
      if (mounted) {
        setState(() {
          _reactions.remove(row.id);
          _error = communityError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (_busy || !_visible || body.isEmpty) return;
    if (_pendingBody != body || _pendingId == null) {
      _pendingId = newSocialReplyId();
      _pendingBody = body;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.saveReply(
        widget.post.id,
        _pendingId!,
        body,
        user: widget.user,
      );
      widget.onChanged?.call();
      if (!mounted) return;
      _text.clear();
      _pendingId = null;
      _pendingBody = null;
      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = communityError(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _edit(CommunityPost row) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CommunityEditDialog(
        initial: row.body,
        limit: 1000,
        save: (text) => widget.service.saveReply(
          widget.post.id,
          row.id,
          text,
          user: widget.user,
          editing: true,
        ),
      ),
    );
    if (mounted && saved == true) await _load();
  }

  Future<void> _delete(CommunityPost row) async {
    if (!await confirmCommunityDelete(context, 'Excluir resposta?') ||
        !mounted ||
        _busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.service.removeReply(
        widget.post.id,
        row.id,
        user: widget.user,
      );
      widget.onChanged?.call();
      if (mounted) setState(() => _rows.removeWhere((r) => r.id == row.id));
    } catch (error) {
      if (mounted) setState(() => _error = communityError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Respostas')),
    body: SafeArea(
      child: RefreshIndicator(
        onRefresh: () => _load(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[Text(_error!)],
            if (_visible) ...[
              Text('@${widget.post.username}'),
              if (widget.showPost) Text(widget.post.body),
              const Divider(),
              if (_rows.isEmpty) const Text('Nenhuma resposta ainda.'),
              for (final row in _rows)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            SocialAvatar(
                              index: row.avatar,
                              photoPng: row.photoPng,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(row.name),
                                  Text(
                                    '@${row.username}${row.editedAt == null ? '' : ' · Editado'}',
                                  ),
                                ],
                              ),
                            ),
                            if (row.author == widget.user) ...[
                              IconButton(
                                tooltip: 'Editar comentário',
                                onPressed: _busy ? null : () => _edit(row),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              const SizedBox(width: MiauSpacing.buttonGap),
                              IconButton(
                                tooltip: 'Excluir resposta',
                                onPressed: _busy ? null : () => _delete(row),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ],
                        ),
                        Text(row.body),
                        TextButton.icon(
                          key: ValueKey('community-reply-like:${row.id}'),
                          onPressed: _busy || !_reactions.containsKey(row.id)
                              ? null
                              : () => _like(row),
                          icon: Icon(
                            _reactions[row.id]?.liked == true
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _reactions[row.id]?.total.toString() ?? '—',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_more)
                TextButton(
                  onPressed: _busy ? null : () => _load(append: true),
                  child: const Text('Carregar mais'),
                ),
              TextField(
                controller: _text,
                enabled: !_busy,
                onChanged: (_) => setState(() {}),
                maxLength: 1000,
                minLines: 1,
                maxLines: null,
                decoration: const InputDecoration(labelText: 'Resposta'),
              ),
              FilledButton(
                onPressed: _busy || _text.text.trim().isEmpty ? null : _send,
                child: const Text('Responder'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'miau_spacing.dart';
import 'social_avatar.dart';
import 'social_profile_view.dart';
import 'social_review_interactions.dart';
import 'social_reviews.dart';
import 'social_library.dart';
import 'social_mention_text.dart';
import 'social_report_button.dart';

class SocialReviewThreadDialog extends StatefulWidget {
  SocialReviewThreadDialog({
    super.key,
    required SocialReview review,
    required this.user,
    this.onChanged,
  }) : root = review.id,
       author = review.author,
       handle = review.username,
       activity = false,
       focus = null,
       contextLabel = null;
  SocialReviewThreadDialog.activity({
    super.key,
    required SocialActivity event,
    required this.user,
  }) : root = event.id,
       author = event.owner,
       handle = event.username,
       activity = true,
       onChanged = null,
       focus = null,
       contextLabel = null;
  const SocialReviewThreadDialog.fromNotice({
    super.key,
    required this.root,
    required this.author,
    required this.handle,
    required this.user,
    required this.activity,
    this.focus,
    this.contextLabel,
    this.onChanged,
  });
  final String root, author, handle, user;
  final bool activity;
  final VoidCallback? onChanged;
  final String? focus, contextLabel;
  @override
  State<SocialReviewThreadDialog> createState() =>
      _SocialReviewThreadDialogState();
}

class _SocialReviewThreadDialogState extends State<SocialReviewThreadDialog> {
  final _client = http.Client();
  late final _service = SocialReviewInteractions(
    MiauCloud(_client),
    activity: widget.activity,
  );
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _rows = <ReviewReply>[];
  final _likes = <String, ReviewReaction>{};
  late String _recipient = widget.author;
  late String _handle = widget.handle;
  String? _editing, _cursor, _error;
  (String, String, String)? _pending;
  bool _busy = false, _more = false, _visible = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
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
      final focused = !append && widget.focus != null
          ? await _service.read(
              widget.root,
              user: widget.user,
              only: widget.focus,
            )
          : null;
      final data = await _service.read(
        widget.root,
        user: widget.user,
        after: append ? _cursor : null,
      );
      if (!mounted) return;
      setState(() {
        _visible = true;
        if (!append) {
          _rows.clear();
          _likes.clear();
        }
        if (focused != null) {
          _rows.addAll(focused.replies);
          _likes.addAll(focused.reactions);
        }
        for (final row in data.replies) {
          if (!_rows.any((existing) => existing.id == row.id)) _rows.add(row);
        }
        _likes.addAll(data.reactions);
        _cursor = data.nextCursor;
        _more = data.more;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _rows.clear();
          _likes.clear();
          _visible = false;
          _more = false;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _mutate(
    Future<void> Function() action, {
    bool clear = false,
  }) async {
    if (_busy || !_visible) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      widget.onChanged?.call();
      if (!mounted) return;
      if (clear) {
        _text.clear();
        _pending = null;
        _editing = null;
        _recipient = widget.author;
        _handle = widget.handle;
      }
      setState(() => _busy = false);
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty) return;
    final editing = _editing;
    if (editing != null) {
      await _mutate(
        () => _service.edit(widget.root, editing, body, user: widget.user),
        clear: true,
      );
      return;
    }
    final pending = _pending;
    final id = pending != null && pending.$2 == _recipient && pending.$3 == body
        ? pending.$1
        : newSocialReplyId();
    _pending = (id, _recipient, body);
    await _mutate(
      () => _service.send(widget.root, id, _recipient, body, user: widget.user),
      clear: true,
    );
  }

  Future<void> _profile(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            VisitorSocialProfilePage(profileId: id, expectedUser: widget.user),
      ),
    );
    if (mounted) await _load();
  }

  Widget _like(String id) {
    final reaction = _likes[id] ?? const ReviewReaction(0, false);
    return TextButton.icon(
      onPressed: _busy
          ? null
          : () => _mutate(
              () => _service.like(
                widget.root,
                id,
                user: widget.user,
                wanted: !reaction.liked,
              ),
            ),
      icon: Icon(
        reaction.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        size: 18,
      ),
      label: Text('${reaction.total}'),
      style: TextButton.styleFrom(
        foregroundColor: reaction.liked
            ? Theme.of(context).colorScheme.primary
            : null,
      ),
    );
  }

  void _reply(ReviewReply row) {
    setState(() {
      _editing = null;
      _recipient = row.author;
      _handle = row.username;
    });
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Comentários'),
    content: SizedBox(
      width: 420,
      child: RefreshIndicator(
        onRefresh: () => _load(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) ...[Text(_error!)],
              if (_visible) ...[
                if (widget.contextLabel != null)
                  Text(
                    widget.contextLabel!,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => _profile(widget.author),
                        child: Text('@${widget.handle}'),
                      ),
                    ),
                    _like(widget.root),
                    if (widget.author != widget.user)
                      SocialReportButton(
                        user: widget.user,
                        target: widget.root,
                        scope: widget.activity ? 3 : 0,
                      ),
                  ],
                ),
                const Divider(),
                if (_rows.isEmpty) const Text('Nenhuma resposta ainda.'),
                for (final row in _rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Card(
                      color: row.id == widget.focus
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                SocialAvatar(index: row.avatar),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: InkWell(
                                    onTap: () => _profile(row.author),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(row.name),
                                        Text(
                                          '@${row.username}',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (row.author == widget.user)
                                  IconButton(
                                    tooltip: 'Editar comentário',
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: _busy
                                        ? null
                                        : () {
                                            setState(() {
                                              _editing = row.id;
                                              _text.text = row.body;
                                            });
                                            _focus.requestFocus();
                                          },
                                  ),
                                if (row.author == widget.user)
                                  const SizedBox(width: MiauSpacing.buttonGap),
                                if (row.author == widget.user)
                                  PopupMenuButton<String>(
                                    enabled: !_busy,
                                    onSelected: (action) async {
                                      final yes = await showDialog<bool>(
                                        context: context,
                                        builder: (context) => AlertDialog(
                                          title: const Text(
                                            'Excluir resposta?',
                                          ),
                                          actionsOverflowButtonSpacing:
                                              MiauSpacing.buttonGap,
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context, false),
                                              child: const Text('Cancelar'),
                                            ),
                                            FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(context, true),
                                              child: const Text('Excluir'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (mounted && yes == true) {
                                        await _mutate(
                                          () => _service.remove(
                                            widget.root,
                                            row.id,
                                            user: widget.user,
                                          ),
                                        );
                                      }
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text('Excluir'),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                            if (row.recipientHandle != null &&
                                row.recipient != null)
                              InkWell(
                                onTap: () => _profile(row.recipient!),
                                child: Text(
                                  '@${row.recipientHandle}',
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                                ),
                              ),
                            if (row.id == widget.focus)
                              const Text('Resposta da notificação'),
                            SocialMentionText(
                              source: row.id,
                              scope: widget.activity ? 2 : 1,
                              body: row.body,
                              user: widget.user,
                              cloud: MiauCloud(_client),
                            ),
                            Wrap(
                              spacing: MiauSpacing.buttonGap,
                              runSpacing: MiauSpacing.buttonGap,
                              children: [
                                _like(row.id),
                                if (row.author != widget.user)
                                  SocialReportButton(
                                    user: widget.user,
                                    target: row.id,
                                    scope: widget.activity ? 2 : 1,
                                  ),
                                TextButton(
                                  onPressed: _busy ? null : () => _reply(row),
                                  child: const Text('Responder'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_more)
                  TextButton(
                    onPressed: _busy ? null : () => _load(append: true),
                    child: const Text('Carregar mais'),
                  ),
                const Divider(),
                Text(
                  _editing == null
                      ? 'Respondendo a @$_handle'
                      : 'Editando resposta',
                ),
                TextField(
                  controller: _text,
                  focusNode: _focus,
                  enabled: !_busy,
                  maxLength: 1000,
                  minLines: 1,
                  maxLines: null,
                  decoration: const InputDecoration(labelText: 'Resposta'),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: MiauSpacing.buttonGap,
                  children: [
                    if (_editing != null || _recipient != widget.author)
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _editing = null;
                                _recipient = widget.author;
                                _handle = widget.handle;
                                _text.clear();
                              }),
                        child: const Text('Cancelar'),
                      ),
                    FilledButton(
                      onPressed: _busy ? null : _send,
                      child: Text(_editing == null ? 'Enviar' : 'Salvar'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Fechar'),
      ),
    ],
  );
}

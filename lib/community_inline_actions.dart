// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'community_posts.dart';
import 'emotions.dart';
import 'rating_stars.dart';
import 'social_review_projection.dart';
import 'community_reply_page.dart';
import 'miau_spacing.dart';
import 'cloud_backup.dart';
import 'social_connections.dart';
import 'social_review_interactions.dart';
import 'social_avatar.dart';

/// Single-card state: no requests in build. Retain the pending ID on failures,
/// and never retry a confirmed write merely because its counters failed.
class CommunityInlineActions extends StatefulWidget {
  const CommunityInlineActions({
    super.key,
    required this.interaction,
    required this.enabled,
    required this.refresh,
    required this.setLike,
    required this.sendReply,
    required this.openReplies,
    this.loadInlineReplies,
    this.sendMentionReply,
    this.deleteInlineReply,
    this.editInlineReply,
    this.setReplyLike,
    this.currentUser,
    this.hintText = 'Escreva um comentário…',
  });
  final String hintText;
  final CommunityInteraction? interaction;
  final bool enabled;
  final Future<CommunityInteraction> Function() refresh;
  final Future<void> Function(bool wanted) setLike;
  final Future<void> Function(String id, String body) sendReply;
  final Future<bool> Function() openReplies;
  final Future<List<CommunityReplyPreview>> Function(int offset)?
  loadInlineReplies;
  final Future<void> Function(String id, String recipient, String body)?
  sendMentionReply;
  final Future<void> Function(String id)? deleteInlineReply;
  final Future<void> Function(String id, String body)? editInlineReply;
  final Future<ReviewReaction> Function(String id, bool wanted)? setReplyLike;
  final String? currentUser;

  @override
  State<CommunityInlineActions> createState() => _CommunityInlineActionsState();
}

class _CommunityInlineActionsState extends State<CommunityInlineActions> {
  final _text = TextEditingController();
  CommunityInteraction? _confirmed;
  String? _error, _pendingId, _pendingBody;
  bool _busy = false, _invalid = false;
  bool _expanded = false, _more = false;
  int _offset = 0;
  int _revision = SocialConnections.revision;
  final _replies = <CommunityReplyPreview>[];
  final _replyReactions = <String, ReviewReaction>{};
  final _unknownReactions = <String>{};
  CommunityReplyPreview? _recipient, _editing;
  TextEditingValue? _draftBeforeEdit;
  final _focus = FocusNode();
  CommunityInteraction? get _value =>
      _invalid ? null : (_confirmed ?? widget.interaction);
  @override
  void didUpdateWidget(covariant CommunityInlineActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_revision != SocialConnections.revision) {
      _replies.clear();
      _replyReactions.clear();
      _unknownReactions.clear();
      _expanded = false;
      _more = false;
      _offset = 0;
      _recipient = null;
      _restoreDraftAfterEdit();
      _revision = SocialConnections.revision;
    }
    if (oldWidget.interaction != widget.interaction) {
      // An explicit revalidation may change visibility of replies remotely.
      // Preserve the draft but discard previously expanded third-party rows.
      if (oldWidget.interaction != null) {
        _replies.clear();
        _replyReactions.clear();
        _unknownReactions.clear();
        _expanded = false;
        _more = false;
        _offset = 0;
        _recipient = null;
        _restoreDraftAfterEdit();
        _pendingId = null;
        _pendingBody = null;
      }
      _confirmed = null;
      _invalid = false;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !widget.enabled) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final revision = SocialConnections.revision;
    try {
      await action();
      if (!mounted) return;
      if (revision != SocialConnections.revision) {
        setState(() {
          _invalid = true;
          _expanded = false;
          _replies.clear();
          _recipient = null;
          _restoreDraftAfterEdit();
        });
        throw const CloudFailure('As permissões mudaram. Atualize novamente.');
      }
    } catch (error) {
      if (mounted) setState(() => _error = communityError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final value = await widget.refresh();
    if (mounted) {
      setState(() {
        _confirmed = value;
        _invalid = false;
      });
    }
  }

  Future<void> _like() => _run(() async {
    if (_value == null) await _refresh();
    if (!mounted || !widget.enabled) return;
    final wanted = !_value!.liked;
    setState(() => _invalid = true);
    await widget.setLike(wanted);
    if (!mounted) return;
    // Don't display an old count if the confirmation request fails.
    setState(() {
      _confirmed = null;
      _invalid = true;
    });
    await _refresh();
  });

  Future<void> _send() => _run(() async {
    final body = _text.text.trim();
    if (body.isEmpty || body.runes.length > 1000) return;
    if (_pendingBody != body || _pendingId == null) {
      _pendingBody = body;
      _pendingId = newSocialReplyId();
    }
    final editing = _editing;
    final recipient = _recipient;
    if (editing != null && widget.editInlineReply != null) {
      await widget.editInlineReply!(editing.id, body);
    } else if (recipient != null && widget.sendMentionReply != null) {
      await widget.sendMentionReply!(_pendingId!, recipient.author, body);
    } else {
      await widget.sendReply(_pendingId!, body);
    }
    if (!mounted) return;
    if (_editing == null) _text.clear();
    _pendingId = null;
    _pendingBody = null;
    _recipient = null;
    _restoreDraftAfterEdit();
    setState(() {
      _confirmed = null;
      _invalid = true;
    });
    await _refresh();
    if (_expanded) await _loadPage(reset: true);
  });

  Future<void> _loadPage({bool reset = false}) async {
    final load = widget.loadInlineReplies;
    if (load == null) return;
    final revision = SocialConnections.revision;
    final rows = await load(reset ? 0 : _offset);
    if (!mounted || revision != SocialConnections.revision || !widget.enabled) {
      throw const CloudFailure('As permissões mudaram. Atualize novamente.');
    }
    setState(() {
      if (reset) {
        _replies.clear();
        _replyReactions.clear();
        _unknownReactions.clear();
        _offset = 0;
      }
      final seen = _replies.map((row) => row.id).toSet();
      _replies.addAll(rows.where((row) => seen.add(row.id)));
      _offset += rows.length;
      _more = rows.length == SocialReviewInteractions.pageSize;
      _expanded = true;
    });
  }

  void _restoreDraftAfterEdit() {
    final draft = _draftBeforeEdit;
    _draftBeforeEdit = null;
    _editing = null;
    if (draft != null) _text.value = draft;
  }

  void _target(CommunityReplyPreview row, {bool edit = false}) {
    setState(() {
      if (edit) {
        _draftBeforeEdit ??= _text.value;
      } else {
        _restoreDraftAfterEdit();
      }
      _recipient = edit ? null : row;
      _editing = edit ? row : null;
      _pendingId = null;
      _pendingBody = null;
      if (edit) _text.text = row.body;
    });
    _focus.requestFocus();
  }

  Future<void> _toggleReplyLike(CommunityReplyPreview row) => _run(() async {
    final change = widget.setReplyLike;
    if (change == null) return;
    final wanted = !(_replyReactions[row.id]?.liked ?? row.liked);
    try {
      final confirmed = await change(row.id, wanted);
      if (!mounted) return;
      setState(() {
        _replyReactions[row.id] = confirmed;
        _unknownReactions.remove(row.id);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _replyReactions.remove(row.id);
          _unknownReactions.add(row.id);
        });
      }
      rethrow;
    }
  });

  Widget _replyTile(CommunityReplyPreview row) => Padding(
    padding: const EdgeInsets.only(left: 12, bottom: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SocialAvatar(index: row.avatar, radius: 15, photoPng: row.photoPng),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.name, style: Theme.of(context).textTheme.labelMedium),
              Text(
                '@${row.username}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                '${row.recipientHandle == null ? '' : '@${row.recipientHandle} '}${row.body}',
              ),
              Wrap(
                spacing: MiauSpacing.buttonGap,
                runSpacing: MiauSpacing.buttonGap,
                children: [
                  if (widget.setReplyLike != null)
                    TextButton.icon(
                      key: ValueKey('reply-like:${row.id}'),
                      onPressed: _busy || _unknownReactions.contains(row.id)
                          ? null
                          : () => _toggleReplyLike(row),
                      icon: Icon(
                        (_replyReactions[row.id]?.liked ?? row.liked)
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 16,
                      ),
                      label: Text(
                        _unknownReactions.contains(row.id)
                            ? '—'
                            : '${_replyReactions[row.id]?.total ?? row.likes}',
                      ),
                    ),
                  if (widget.sendMentionReply != null)
                    TextButton(
                      onPressed: _busy ? null : () => _target(row),
                      child: const Text('Responder'),
                    ),
                  if (row.author == widget.currentUser &&
                      widget.editInlineReply != null)
                    TextButton(
                      onPressed: _busy ? null : () => _target(row, edit: true),
                      child: const Text('Editar'),
                    ),
                  if (row.author == widget.currentUser &&
                      widget.deleteInlineReply != null)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              if (!await confirmCommunityDelete(
                                    context,
                                    'Excluir resposta?',
                                  ) ||
                                  !mounted) {
                                return;
                              }
                              await _run(() async {
                                await widget.deleteInlineReply!(row.id);
                                if (!mounted) return;
                                setState(() {
                                  _replies.removeWhere(
                                    (reply) => reply.id == row.id,
                                  );
                                  _invalid = true;
                                });
                                await _refresh();
                                if (_expanded) await _loadPage(reset: true);
                              });
                            },
                      child: const Text('Excluir'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Future<void> _open() => _run(() async {
    if (widget.loadInlineReplies != null) {
      if (_expanded) {
        setState(() {
          _expanded = false;
          _replies.clear();
          _offset = 0;
          _more = false;
        });
      } else {
        await _loadPage(reset: true);
      }
      return;
    }
    final changed = await widget.openReplies();
    if (mounted && changed) {
      setState(() => _invalid = true);
      await _refresh();
    }
  });

  @override
  Widget build(BuildContext context) {
    final value = _value;
    final colors = Theme.of(context).colorScheme;
    final enabled = widget.enabled && !_busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: MiauSpacing.buttonGap,
          children: [
            TextButton.icon(
              onPressed: enabled ? _like : null,
              icon: Icon(
                value?.liked == true
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 20,
                color: value?.liked == true ? colors.primary : colors.onSurface,
              ),
              label: Text(value?.likes.toString() ?? '—'),
              style: TextButton.styleFrom(foregroundColor: colors.onSurface),
            ),
            TextButton.icon(
              onPressed: enabled ? _open : null,
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20),
              label: Text(value?.replies.toString() ?? '—'),
              style: TextButton.styleFrom(foregroundColor: colors.onSurface),
            ),
            if (_busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        if (widget.enabled &&
            _revision == SocialConnections.revision &&
            widget.loadInlineReplies != null) ...[
          if (_expanded) ...[
            if (_replies.isEmpty) const Text('Nenhuma resposta ainda.'),
            for (final reply in _replies) _replyTile(reply),
            if (_more)
              TextButton(
                onPressed: enabled ? () => _run(_loadPage) : null,
                child: const Text('Carregar mais respostas'),
              ),
            TextButton(
              onPressed: enabled ? _open : null,
              child: const Text('Ver menos'),
            ),
          ] else ...[
            if (value?.preview != null) _replyTile(value!.preview!),
            if ((value?.replies ?? 0) > (value?.preview == null ? 0 : 1))
              TextButton(
                onPressed: enabled ? _open : null,
                child: const Text('Ver mais'),
              ),
          ],
          if (_recipient != null || _editing != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _editing != null
                        ? 'Editando resposta'
                        : 'Respondendo a @${_recipient!.username}',
                  ),
                ),
                IconButton(
                  tooltip: 'Cancelar resposta direcionada',
                  onPressed: enabled
                      ? () => setState(() {
                          _recipient = null;
                          _restoreDraftAfterEdit();
                          _pendingId = null;
                          _pendingBody = null;
                        })
                      : null,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
        ],
        TextField(
          controller: _text,
          focusNode: _focus,
          enabled: enabled,
          minLines: 1,
          maxLines: null,
          maxLength: 1000,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: widget.hintText,
            counterText: '',
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
            suffixIcon: IconButton(
              tooltip: 'Enviar comentário',
              onPressed: enabled && _text.text.trim().isNotEmpty ? _send : null,
              icon: const Icon(Icons.send_rounded, size: 20),
            ),
          ),
        ),
        if (_error != null) ...[
          Text(_error!, style: TextStyle(color: colors.error)),
          TextButton(
            onPressed: enabled
                ? () => _run(() async {
                    await _refresh();
                    if (_expanded) await _loadPage(reset: true);
                    if (mounted) {
                      setState(() {
                        _replyReactions.clear();
                        _unknownReactions.clear();
                      });
                    }
                  })
                : null,
            child: const Text('Atualizar contadores'),
          ),
        ],
      ],
    );
  }
}

/// Identical evaluation layout in both community tabs.
class CommunityEvaluation extends StatelessWidget {
  const CommunityEvaluation({
    super.key,
    this.rating,
    this.emotion,
    this.available = true,
  });
  final double? rating;
  final int? emotion;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final hasRating = rating != null && rating!.isFinite && rating! > 0;
    final hasEmotion =
        emotion != null && emotion! >= 0 && emotion! < socialEmotionKeys.length;
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (hasRating) RatingStars(rating: rating!, size: 18),
        if (hasEmotion)
          EmotionCat(emotion: socialEmotionKeys[emotion!], size: 32),
        if (!hasRating && !hasEmotion)
          Text(
            available ? 'Não avaliou' : 'Avaliação indisponível',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }
}

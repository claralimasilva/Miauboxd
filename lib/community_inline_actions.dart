// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'community_posts.dart';
import 'emotions.dart';
import 'rating_stars.dart';
import 'social_review_projection.dart';
import 'community_reply_page.dart';
import 'cloud_backup.dart';
import 'social_connections.dart';
import 'social_review_interactions.dart';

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
  });
  final CommunityInteraction? interaction;
  final bool enabled;
  final Future<CommunityInteraction> Function() refresh;
  final Future<void> Function(bool wanted) setLike;
  final Future<void> Function(String id, String body) sendReply;
  final Future<bool> Function() openReplies;

  @override
  State<CommunityInlineActions> createState() => _CommunityInlineActionsState();
}

class _CommunityInlineActionsState extends State<CommunityInlineActions> {
  final _text = TextEditingController();
  CommunityInteraction? _confirmed;
  String? _error, _pendingId, _pendingBody;
  bool _busy = false, _invalid = false;
  CommunityInteraction? get _value =>
      _invalid ? null : (_confirmed ?? widget.interaction);
  @override
  void didUpdateWidget(covariant CommunityInlineActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.interaction != widget.interaction) {
      _confirmed = null;
      _invalid = false;
    }
  }

  @override
  void dispose() {
    _text.dispose();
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
        setState(() => _invalid = true);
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
    await widget.sendReply(_pendingId!, body);
    if (!mounted) return;
    _text.clear();
    _pendingId = null;
    _pendingBody = null;
    setState(() {
      _confirmed = null;
      _invalid = true;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Resposta enviada.')));
    await _refresh();
  });

  Future<void> _open() => _run(() async {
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
        TextField(
          controller: _text,
          enabled: enabled,
          minLines: 1,
          maxLines: 3,
          maxLength: 1000,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Escreva um comentário…',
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
            onPressed: enabled ? () => _run(_refresh) : null,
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

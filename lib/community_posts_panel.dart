// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_action_feedback.dart';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'community_posts.dart';
import 'community_inline_actions.dart';
import 'community_reply_page.dart';
import 'library.dart';
import 'miau_spacing.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_profile_view.dart';
import 'social_review_interactions.dart';
import 'social_review_widgets.dart' show ReviewVisibilityButton;
import 'social_report_button.dart';
import 'social_attachment_picker.dart';
import 'social_media_client.dart';
import 'social_media_widgets.dart';
import 'social_giphy.dart';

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
    this.quietLoading = false,
    this.showHeading = true,
    this.externalRefresh = false,
    this.beforePublish,
    this.onMissingWork,
    this.episodeComments = false,
    this.initialDraft = '',
    this.initialId,
    this.onConfirmed,
    this.socialMedia,
    this.pickOnlineGif,
  });
  final bool episodeComments;
  final String initialDraft;
  final String? initialId;
  final VoidCallback? onConfirmed;
  final SocialMediaAccess? socialMedia;
  final PickOnlineGif? pickOnlineGif;

  final CommunityPosts service;
  final String user, catalog, workKey;
  final MediaKind kind;
  final int episode;
  final bool quietLoading, showHeading, externalRefresh;
  final Future<bool> Function(BuildContext)? beforePublish;
  final Future<bool> Function(String user)? onMissingWork;

  @override
  State<CommunityPostsPanel> createState() => CommunityPostsPanelState();
}

class CommunityPostsPanelState extends State<CommunityPostsPanel> {
  late final _draft = TextEditingController(text: widget.initialDraft);
  final _posts = <CommunityPost>[];
  final _interactions = <String, CommunityInteraction>{};
  final _attachments = <String, SocialMediaRef>{};
  late final SocialMediaAccess? _media =
      widget.socialMedia ??
      (socialMediaEnabled ? SocialMediaClient(widget.service.cloud) : null);
  SocialAttachmentDraft? _draftMedia;
  CommunityPost? _savedPendingMedia;
  int? _draftAccountRevision;
  int? _draftPermissionRevision;

  bool get _canAttach => _media != null && !widget.episodeComments;

  bool _loading = false, _sending = false, _more = false, _loaded = false;
  bool _private = false;
  bool? _pendingPrivate;
  String? _loadError, _sendError, _pendingId, _pendingBody;

  String _describe(Object error) =>
      error is CloudFailure ? error.message : AppFailure.describe(error);

  @override
  void initState() {
    super.initState();
    if (widget.initialDraft.trim().isNotEmpty &&
        widget.episodeComments &&
        widget.initialId != null) {
      _pendingId = widget.initialId;
      _pendingBody = widget.initialDraft.trim();
      _pendingPrivate = false;
      _submitInitial();
    } else {
      _load();
    }
  }

  Future<void> _submitInitial() async {
    await _publish();
    if (mounted) await _load();
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  DateTime? _lastManualRefresh;

  Future<void> refresh() async {
    if (_loading || _sending) return;
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    await _load();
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
        episodeComments: widget.episodeComments,
        after: append && _posts.isNotEmpty ? _posts.last : null,
      );
      Map<String, CommunityInteraction> interactions = {};
      try {
        interactions = await widget.service.interactions(
          page.posts.map((post) => post.id).toList(),
          user: widget.user,
        );
      } catch (_) {
        // Optional counters can be retried without losing the feed.
      }
      if (!mounted) return;
      if (revision != SocialConnections.revision) {
        throw const CloudFailure('As permissões mudaram. Atualize novamente.');
      }
      final mediaRefs = <String, SocialMediaRef>{};
      final media = _media;
      if (_canAttach && media != null && page.posts.isNotEmpty) {
        try {
          final refs = await media.presence(widget.user, [
            for (final post in page.posts) publicationAttachmentTarget(post.id),
          ]);
          for (var i = 0; i < page.posts.length; i++) {
            if (refs[i] case final value?) mediaRefs[page.posts[i].id] = value;
          }
        } catch (_) {
          // The post is visible independently of a media service outage.
        }
      }
      if (!mounted || revision != SocialConnections.revision) return;
      setState(() {
        if (!append) _attachments.clear();
        _attachments.addAll(mediaRefs);
        if (!append) {
          _posts.clear();
          _interactions.clear();
        }
        _interactions.addAll(interactions);
        final existing = _posts.map((post) => post.id).toSet();
        _posts.addAll(page.posts.where((post) => existing.add(post.id)));
        _more = page.more;
        _loaded = true;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _posts.clear();
          _interactions.clear();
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
    if (_pendingBody != text ||
        _pendingId == null ||
        _pendingPrivate != _private) {
      _pendingBody = text;
      _pendingPrivate = _private;
      _pendingId = newSocialReplyId();
    }
    final revision = SocialConnections.revision;
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      final beforePublish = widget.beforePublish;
      if (_savedPendingMedia == null &&
          beforePublish != null &&
          !await beforePublish(context)) {
        return;
      }
      if (!mounted) return;
      final post =
          _savedPendingMedia ??
          await widget.service.publish(
            widget.kind,
            widget.catalog,
            widget.episode,
            _pendingId!,
            text,
            user: widget.user,
            preferredWorkKey: widget.workKey,
            isPrivate: _private,
            episodeComment: widget.episodeComments,
            onMissingWork: widget.onMissingWork,
          );
      if (!mounted) return;
      if (revision != SocialConnections.revision) {
        throw const CloudFailure('As permissões mudaram. Atualize novamente.');
      }
      final draft = _draftMedia;
      final media = _media;
      if (_canAttach && media != null && draft != null) {
        _savedPendingMedia = post;
        if (_draftAccountRevision != MiauCloud.localAccountRevision.value ||
            _draftPermissionRevision != SocialConnections.revision) {
          throw const CloudFailure(
            'A conta ou a permissão mudou. Retire o anexo.',
          );
        }
        try {
          final ref = await media.upload(
            widget.user,
            publicationAttachmentTarget(post.id),
            draft,
          );
          if (!mounted || revision != SocialConnections.revision) return;
          _attachments[post.id] = ref;
        } catch (_) {
          throw const CloudFailure(
            'O texto foi publicado, mas o anexo não foi confirmado. Tente novamente ou remova o anexo.',
          );
        }
      }
      setState(() {
        _savedPendingMedia = null;
        _draftMedia = null;
        _draftAccountRevision = null;
        _draftPermissionRevision = null;
        _posts.removeWhere((row) => row.id == post.id);
        _posts.insert(0, post);
        _interactions[post.id] = const CommunityInteraction(0, false, 0);
        _draft.clear();
        _pendingBody = null;
        _pendingId = null;
        _pendingPrivate = null;
        _private = false;
      });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        miauActionSnackBar(
          context,
          message: widget.episodeComments
              ? 'Comentário publicado!'
              : 'Publicação feita!',
        ),
      );
      widget.onConfirmed?.call();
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
        if (widget.showHeading || !widget.externalRefresh)
          Row(
            children: [
              Expanded(
                child: widget.showHeading
                    ? Text('Publicações', style: theme.textTheme.titleMedium)
                    : const SizedBox.shrink(),
              ),
              if (!widget.externalRefresh)
                IconButton(
                  tooltip: 'Atualizar publicações',
                  color: theme.colorScheme.onSurface,
                  onPressed: _loading || _sending ? null : refresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
            ],
          ),
        if (_loaded || widget.episodeComments)
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (own == null)
                        const CircleAvatar(
                          radius: 18,
                          child: Icon(Icons.person_outline),
                        )
                      else
                        SocialAvatar(
                          index: own.avatar,
                          radius: 18,
                          photoPng: own.photoPng,
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _draft,
                          enabled: !_sending && _savedPendingMedia == null,
                          minLines: 1,
                          maxLines: null,
                          maxLength: widget.episodeComments ? 500 : 2000,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: widget.episodeComments
                                ? 'Comente sobre este episódio…'
                                : 'O que você achou?',
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 8,
                            ),
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (widget.episode > 0)
                    Text(
                      'Comente apenas sobre este episódio e os anteriores.',
                      style: theme.textTheme.bodySmall,
                    ),
                  if (_draftMedia case final draft?)
                    SocialMediaImage(draft: draft, preview: true),
                  if (_sendError != null)
                    Text(
                      _sendError!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      ReviewVisibilityButton(
                        isPrivate: _private,
                        onChanged: _sending || _savedPendingMedia != null
                            ? null
                            : (value) => setState(() => _private = value),
                      ),
                      const SizedBox(width: 6),
                      if (_canAttach)
                        SocialMediaClip(
                          value: _draftMedia,
                          enabled: !_sending,
                          pickOnlineGif:
                              widget.pickOnlineGif ??
                              (SocialGiphy.platformKey.isEmpty
                                  ? null
                                  : pickSocialGiphy),
                          onChanged: (value) {
                            if (_sending || !mounted) return;
                            setState(() {
                              _draftMedia = value;
                              _draftAccountRevision =
                                  MiauCloud.localAccountRevision.value;
                              _draftPermissionRevision =
                                  SocialConnections.revision;
                              _sendError = null;
                            });
                          },
                        ),
                      FilledButton(
                        onPressed:
                            _sending || _loading || _draft.text.trim().isEmpty
                            ? null
                            : _publish,
                        child: Text(
                          _sending
                              ? 'Enviando…'
                              : widget.episodeComments
                              ? 'Comentar'
                              : _savedPendingMedia != null
                              ? 'Concluir'
                              : 'Postar',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        if (_loading && !widget.quietLoading) const LinearProgressIndicator(),
        if (_loading && widget.quietLoading)
          Text(
            widget.episodeComments
                ? 'Atualizando comentários…'
                : 'Atualizando publicações…',
          ),
        if (_loadError != null) ...[
          Text(_loadError!),
          TextButton(
            onPressed: _loading ? null : () => _load(),
            child: Text(
              widget.episodeComments
                  ? 'Tentar carregar comentários'
                  : 'Tentar carregar publicações',
            ),
          ),
        ],
        if (_loaded && !_loading && _posts.isEmpty)
          Text(
            widget.episodeComments
                ? 'Ainda não há comentários.'
                : 'Ainda não há publicações.',
          ),
        for (final post in _posts)
          _CommunityPostTile(
            key: ValueKey(post.id),
            post: post,
            user: widget.user,
            verified: !_loading,
            service: widget.service,
            interaction: _interactions[post.id],
            media: _media,
            attachment: _attachments[post.id],
            onAttachmentRemoved: () {
              if (mounted) setState(() => _attachments.remove(post.id));
            },
            onInteraction: (value) {
              if (mounted) setState(() => _interactions[post.id] = value);
            },
            onEdited: (value) {
              if (!mounted) return;
              final index = _posts.indexWhere((row) => row.id == value.id);
              if (index >= 0) setState(() => _posts[index] = value);
            },
            onDeleted: () {
              if (!mounted) return;
              setState(() {
                _posts.removeWhere((row) => row.id == post.id);
                _interactions.remove(post.id);
                _attachments.remove(post.id);
              });
            },
          ),
        if (_more)
          TextButton(
            onPressed: _loading || _sending ? null : () => _load(append: true),
            child: Text(
              widget.episodeComments
                  ? 'Carregar mais comentários'
                  : 'Carregar mais publicações',
            ),
          ),
      ],
    );
  }
}

class _CommunityPostTile extends StatefulWidget {
  const _CommunityPostTile({
    super.key,
    required this.post,
    required this.user,
    required this.verified,
    required this.service,
    required this.interaction,
    required this.onInteraction,
    required this.onEdited,
    required this.onDeleted,
    this.media,
    this.attachment,
    this.onAttachmentRemoved,
  });

  final CommunityPost post;
  final SocialMediaAccess? media;
  final SocialMediaRef? attachment;
  final VoidCallback? onAttachmentRemoved;
  final String user;
  final bool verified;
  final CommunityPosts service;
  final CommunityInteraction? interaction;
  final ValueChanged<CommunityInteraction> onInteraction;
  final ValueChanged<CommunityPost> onEdited;
  final VoidCallback onDeleted;

  @override
  State<_CommunityPostTile> createState() => _CommunityPostTileState();
}

class _CommunityPostTileState extends State<_CommunityPostTile> {
  bool _busy = false;
  String? _error;

  Future<CommunityInteraction> _refreshInteractions() async {
    final values = await widget.service.interactions([
      widget.post.id,
    ], user: widget.user);
    final value = values[widget.post.id];
    if (value == null) throw const CloudFailure('Publicação indisponível.');
    if (mounted) widget.onInteraction(value);
    return value;
  }

  Future<void> _mutate(Future<void> Function() action) async {
    if (_busy || !widget.verified) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = communityError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CommunityEditDialog(
        initial: widget.post.body,
        save: (text) async {
          final updated = await widget.service.editPost(
            widget.post,
            text,
            user: widget.user,
          );
          if (mounted) widget.onEdited(updated);
        },
      ),
    );
  }

  Future<void> _delete() async {
    if (!await confirmCommunityDelete(context, 'Excluir publicação?') ||
        !mounted) {
      return;
    }
    await _mutate(() async {
      await widget.service.removePost(widget.post.id, user: widget.user);
      if (mounted) widget.onDeleted();
    });
  }

  Future<bool> _reply() async {
    var changed = false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CommunityRepliesPage(
          post: widget.post,
          service: widget.service,
          user: widget.user,
          onChanged: () => changed = true,
        ),
      ),
    );
    return changed;
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final verified = widget.verified;
    final user = widget.user;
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
                SocialAvatar(index: post.avatar, photoPng: post.photoPng),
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
                if (verified && post.author == user) ...[
                  ReviewVisibilityButton(
                    isPrivate: post.isPrivate,
                    onChanged: _busy
                        ? null
                        : (value) {
                            if (value == post.isPrivate) return;
                            _mutate(() async {
                              final updated = await widget.service.editPost(
                                post,
                                post.body,
                                user: user,
                                isPrivate: value,
                              );
                              if (mounted) widget.onEdited(updated);
                            });
                          },
                  ),
                  IconButton(
                    tooltip: 'Editar publicação',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      visualDensity: VisualDensity.standard,
                    ),
                    onPressed: _busy ? null : _edit,
                    icon: const Icon(Icons.edit_outlined, size: 20),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Excluir publicação',
                    style: IconButton.styleFrom(
                      foregroundColor: theme.brightness == Brightness.dark
                          ? const Color(0xFFFF6B6B)
                          : const Color(0xFFC62828),
                      minimumSize: const Size(48, 48),
                      visualDensity: VisualDensity.standard,
                    ),
                    onPressed: _busy ? null : _delete,
                    icon: const Icon(Icons.delete_outline, size: 20),
                  ),
                ],
              ],
            ),
            if (verified) ...[
              const SizedBox(height: 6),
              CommunityEvaluation(
                rating: post.rating,
                emotion: post.emotion,
                available: post.evaluationAvailable,
              ),
            ],
            const SizedBox(height: 8),
            if (verified)
              CommunitySpoilerContent(
                key: ValueKey('spoiler:${post.id}'),
                reported: post.spoilerReported,
                onReport: post.author == user
                    ? null
                    : () => widget.service.reportSpoiler(post.id, user: user),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(post.body),
                    if (widget.media case final media?)
                      if (widget.attachment case final ref?)
                        SocialMediaInline(
                          key: ValueKey(ref.id),
                          service: media,
                          user: user,
                          target: publicationAttachmentTarget(post.id),
                          reference: ref,
                          onRemoved: post.author == user
                              ? widget.onAttachmentRemoved
                              : null,
                        ),
                    CommunityInlineActions(
                      key: ValueKey('actions:${post.id}'),
                      interaction: widget.interaction,
                      enabled: !_busy,
                      refresh: _refreshInteractions,
                      setLike: (wanted) => widget.service.setLike(
                        post.id,
                        user: user,
                        wanted: wanted,
                      ),
                      sendReply: (id, body) => widget.service.saveReply(
                        post.id,
                        id,
                        body,
                        user: user,
                      ),
                      openReplies: _reply,
                    ),
                  ],
                ),
              ),
            if (_error != null)
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
        ),
      ),
    );
  }
}

/// Hide only the text of a flagged comment; users explicitly choose to reveal it.
class CommunitySpoilerContent extends StatefulWidget {
  const CommunitySpoilerContent({
    super.key,
    required this.reported,
    required this.child,
    this.onReport,
    this.reportUser,
    this.reportTarget,
  });

  final bool reported;
  final Widget child;
  final Future<void> Function()? onReport;
  final String? reportUser, reportTarget;

  @override
  State<CommunitySpoilerContent> createState() =>
      _CommunitySpoilerContentState();
}

class _CommunitySpoilerContentState extends State<CommunitySpoilerContent> {
  bool _revealed = false, _reportedHere = false, _busy = false;
  String? _error;
  bool get _flagged => widget.reported || _reportedHere;

  @override
  void didUpdateWidget(covariant CommunitySpoilerContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reported && !oldWidget.reported && !_reportedHere) {
      _revealed = false;
    }
  }

  Future<void> _report() async {
    final report = widget.onReport;
    if (report == null || _busy || _flagged) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Marcar como spoiler?'),
        content: const Text(
          'Marque apenas se o comentário revelar acontecimentos além desta obra ou episódio.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Marcar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await report();
      if (mounted) {
        setState(() {
          _reportedHere = true;
          _revealed = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is CloudFailure
              ? error.message
              : AppFailure.describe(error),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onReport != null)
          Align(
            alignment: Alignment.centerRight,
            child: SocialReportButton(
              user: widget.reportUser ?? '',
              target: widget.reportTarget ?? '',
              scope: 0,
              allowDenounce:
                  widget.reportUser != null && widget.reportTarget != null,
              onSpoiler: _report,
              spoilerMarked: _flagged,
            ),
          ),
        if (_flagged && !_revealed)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                const Icon(Icons.visibility_off_outlined, size: 30),
                const SizedBox(height: 8),
                const Text(
                  'Esse comentário foi relatado como spoiler!',
                  textAlign: TextAlign.center,
                ),
                TextButton(
                  onPressed: () => setState(() => _revealed = true),
                  child: const Text('Mostrar'),
                ),
              ],
            ),
          )
        else ...[
          widget.child,
          if (_flagged)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => setState(() => _revealed = false),
                icon: const Icon(Icons.visibility_off_outlined, size: 18),
                label: const Text('Ocultar'),
              ),
            ),
        ],
        if (_error != null)
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
      ],
    );
  }
}

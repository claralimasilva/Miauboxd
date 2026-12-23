import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'community_posts.dart';
import 'community_inline_actions.dart';
import 'miau_spacing.dart';
import 'social_review_interactions.dart';
import 'community_posts_panel.dart';
import 'library.dart';
import 'rating_stars.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_hidden_works.dart';
import 'social_reviews.dart';
import 'social_review_projection.dart';
import 'social_profile_view.dart';
import 'social_mention_text.dart';
import 'social_report_button.dart';
import 'social_attachment_picker.dart';
import 'social_media_client.dart';
import 'social_media_widgets.dart';
import 'social_giphy.dart';
import 'external_reviews.dart';
import 'external_reviews_panel.dart';

typedef SaveOwnReview = Future<bool> Function(
  BuildContext context,
  String text,
  bool isPrivate,
);

typedef SaveOwnEvaluation = Future<bool> Function(
  BuildContext context,
  String text,
  bool isPrivate,
  double rating,
);

/// The editor stays in a local modal; community lists are read-only regarding
/// the user's own rating/review text.
Future<void> openCommunityReviewComposer(
  BuildContext context,
  MediaEntry entry, {
  int episode = 0,
  required SaveOwnReview onSaveReview,
  Future<bool> Function(String user)? onSyncReview,
  double? initialRating,
  SaveOwnEvaluation? onSaveEvaluation,
  bool allowReviewAttachments = true,
  http.Client Function()? clientFactory,
  SocialMediaAccess? mediaAccess,
}) async {
  final catalog = socialCatalogId(entry);
  if (catalog.isEmpty) return;
  final publishedMessage = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _CommunityReviewsDialog(
      work: entry,
      kind: entry.kind,
      workTitle: entry.title,
      workKey: socialWorkKey(entry),
      catalog: catalog,
      episode: episode,
      cache: _CommunityReviewCache(),
      onSaveReview: onSaveReview,
      onSaveEvaluation: onSaveEvaluation,
      initialRating: initialRating,
      allowReviewAttachments: allowReviewAttachments,
      clientFactory: clientFactory,
      mediaAccess: mediaAccess,
      onMissingWork: onSyncReview,
      focusReview: true,
    ),
  );
  if (publishedMessage != null && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Resenha publicada'),
        content: Text(publishedMessage),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}

/// Opens the comments tab carrying a single explicit send intent. The caller
/// retains its draft and UUID until the server confirms the write.
Future<void> openEpisodeComments(
  BuildContext context,
  MediaEntry entry, {
  required int episode,
  required String text,
  required String id,
  required VoidCallback onConfirmed,
  Future<bool> Function(String user)? onMissingWork,
}) async {
  final catalog = socialCatalogId(entry);
  if (catalog.isEmpty || episode <= 0 || !entry.episodic) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _CommunityReviewsDialog(
        work: entry,
        kind: entry.kind,
        workTitle: entry.title,
        workKey: socialWorkKey(entry),
        catalog: catalog,
        episode: episode,
        cache: _CommunityReviewCache(),
        onMissingWork: onMissingWork,
        initialComment: text,
        initialCommentId: id,
        onCommentConfirmed: onConfirmed,
      ),
    ),
  );
}

/// Load only on explicit tap. Avoid network work in offline/local details.
class CommunityReviewButton extends StatefulWidget {
  const CommunityReviewButton({
    super.key,
    required this.entry,
    this.episode = 0,
    this.clientFactory,
    this.beforeOpen,
    this.beforePublish,
    this.onMissingWork,
    this.iconOnly = false,
    this.menuTile = false,
    this.iconStyle,
    this.alreadyWatched,
    this.readEntry,
  });
  final MediaEntry? Function()? readEntry;
  final MediaEntry entry;
  final int episode;
  final http.Client Function()? clientFactory;
  final Future<bool> Function()? beforeOpen;
  final Future<bool> Function(BuildContext)? beforePublish;
  final Future<bool> Function(String user)? onMissingWork;
  final bool iconOnly;
  final bool menuTile;
  final ButtonStyle? iconStyle;
  final bool? alreadyWatched;

  @override
  State<CommunityReviewButton> createState() => _CommunityReviewButtonState();
}

class _CommunityReviewButtonState extends State<CommunityReviewButton> {
  final _cache = _CommunityReviewCache();
  bool _opening = false;

  @override
  void didUpdateWidget(covariant CommunityReviewButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.kind != widget.entry.kind ||
        socialCatalogId(oldWidget.entry) != socialCatalogId(widget.entry) ||
        oldWidget.episode != widget.episode) {
      _cache.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = socialCatalogId(widget.entry);
    if (catalog.isEmpty) return const SizedBox.shrink();
    Future<void> open() async {
      setState(() => _opening = true);
      try {
        final beforeOpen = widget.beforeOpen;
        if (beforeOpen != null && !await beforeOpen()) return;
        if (!context.mounted) return;
        final entry = widget.readEntry?.call() ?? widget.entry;
        final currentCatalog = socialCatalogId(entry);
        if (currentCatalog.isEmpty) return;
        final watched =
            widget.alreadyWatched ??
            (widget.episode > 0
                ? entry.watchedEpisodes.contains(widget.episode)
                : entry.status == MediaStatus.completed);
        if (!watched) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Atenção: spoilers'),
              content: Text(
                widget.episode > 0
                    ? 'Você ainda não marcou este episódio como assistido. Os comentários podem conter spoilers até este episódio.'
                    : 'Você ainda não concluiu esta obra. As avaliações podem conter spoilers.',
              ),
              actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Voltar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Continuar mesmo assim'),
                ),
              ],
            ),
          );
          if (proceed != true || !context.mounted) return;
        }
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => _CommunityReviewsDialog(
              work: entry,
              kind: entry.kind,
              workTitle: entry.title,
              workKey: socialWorkKey(entry),
              catalog: currentCatalog,
              episode: widget.episode,
              cache: _cache,
              clientFactory: widget.clientFactory,
              beforePublish: widget.beforePublish,
              onMissingWork: widget.onMissingWork,
            ),
          ),
        );
      } finally {
        if (mounted) setState(() => _opening = false);
      }
    }

    if (widget.menuTile) {
      return ListTile(
        leading: const Icon(Icons.article_outlined),
        title: const Text('Avaliações da comunidade'),
        enabled: !_opening,
        onTap: _opening ? null : open,
      );
    }
    if (widget.iconOnly) {
      return IconButton.filled(
        style: widget.iconStyle,
        tooltip: 'Avaliações da comunidade',
        icon: const Icon(Icons.article_outlined),
        onPressed: _opening ? null : open,
      );
    }
    return OutlinedButton.icon(
      icon: const Icon(Icons.article_outlined),
      label: const Text('Avaliações da comunidade'),
      onPressed: _opening ? null : open,
    );
  }
}

// Cache is limited to the current work button, never persisted or shared
// between accounts. The server still revalidates visibility on reopening.
class _CommunityReviewCache {
  (String, MediaKind, String, int, int, DateTime, SocialReviewPageData)? _value;

  SocialReviewPageData? read(
    String user,
    MediaKind kind,
    String catalog,
    int episode,
  ) {
    final value = _value;
    if (value == null ||
        value.$1 != user ||
        value.$2 != kind ||
        value.$3 != catalog ||
        value.$4 != episode ||
        value.$5 != SocialConnections.revision ||
        DateTime.now().difference(value.$6) >= const Duration(minutes: 2)) {
      clear();
      return null;
    }
    return value.$7;
  }

  void store(
    String user,
    MediaKind kind,
    String catalog,
    int episode,
    SocialReviewPageData data,
  ) {
    _value = (
      user,
      kind,
      catalog,
      episode,
      SocialConnections.revision,
      DateTime.now(),
      data,
    );
  }

  void clear() => _value = null;
}

class _CommunityReviewsDialog extends StatefulWidget {
  const _CommunityReviewsDialog({
    required this.work,
    required this.kind,
    required this.workTitle,
    required this.workKey,
    required this.catalog,
    required this.episode,
    required this.cache,
    this.clientFactory,
    this.beforePublish,
    this.onMissingWork,
    this.onSaveReview,
    this.onSaveEvaluation,
    this.initialRating,
    this.allowReviewAttachments = true,
    this.mediaAccess,
    this.focusReview = false,
    this.initialComment = '',
    this.initialCommentId,
    this.onCommentConfirmed,
  });
  final String initialComment;
  final String? initialCommentId;
  final VoidCallback? onCommentConfirmed;
  final SaveOwnReview? onSaveReview;
  final SaveOwnEvaluation? onSaveEvaluation;
  final double? initialRating;
  final bool allowReviewAttachments;
  final SocialMediaAccess? mediaAccess;
  final bool focusReview;
  final MediaEntry work;
  final _CommunityReviewCache cache;
  final Future<bool> Function(BuildContext)? beforePublish;
  final Future<bool> Function(String user)? onMissingWork;
  final http.Client Function()? clientFactory;
  final MediaKind kind;
  final String workTitle;
  final String workKey;
  final String catalog;
  final int episode;
  @override
  State<_CommunityReviewsDialog> createState() =>
      _CommunityReviewsDialogState();
}

class _CommunityReviewsDialogState extends State<_CommunityReviewsDialog>
    with SingleTickerProviderStateMixin {
  late final _tabAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1,
  );
  double _slideDirection = 1;
  static const _visualTabOrder = [0, 3, 1, 2];
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  late final _service = SocialReviews(_cloud);
  late final _posts = CommunityPosts(_cloud);
  late final SocialMediaAccess? _media =
      widget.mediaAccess ??
      (socialMediaEnabled ? SocialMediaClient(_cloud) : null);
  final _attachments = <String, SocialMediaRef>{};
  SocialAttachmentDraft? _draftMedia;
  int? _draftAccountRevision;
  int? _draftPermissionRevision;

  SocialMediaTarget _reviewTarget(String owner) => reviewAttachmentTarget(
    owner,
    widget.kind,
    widget.catalog,
    widget.episode,
  );

  final _rows = <SocialReview>[];
  final _interactions = <String, CommunityInteraction>{};
  late final _reviewActions = SocialReviewInteractions(_cloud);
  bool _busy = false, _more = false;
  String? _error, _user, _nextCursor;
  double? _average;
  int _count = 0;
  bool _hasData = false;
  late int _tab = widget.initialComment.isNotEmpty ? 3 : 0;
  bool get _hasEpisodeComments => widget.episode > 0 && widget.work.episodic;
  late bool _commentsVisited = widget.initialComment.isNotEmpty;
  bool _initialCommentConsumed = false;
  final _episodeCommentScroll = ScrollController();
  var _commentsKey = GlobalKey<CommunityPostsPanelState>();
  bool _postsVisited = false, _switching = false;
  bool _criticsVisited = false;
  ExternalReviewData? _externalData;
  bool _externalChecked = false;

  Future<void> _checkExternal() async {
    if (_externalChecked || widget.episode != 0 || widget.work.isSoftware) {
      return;
    }
    _externalChecked = true;
    try {
      final data = await _externalReviews.read(
        widget.work,
        episode: widget.episode,
      );
      if (mounted) setState(() => _externalData = data);
    } catch (_) {
      // A failed probe is not evidence of an available external review.
    }
  }

  final _criticsKey = GlobalKey<ExternalReviewsPanelState>();
  late final _externalReviews = ExternalReviews(_client);
  int _permissionRevision = SocialConnections.revision;
  final _commentScroll = ScrollController();
  final _postScroll = ScrollController();
  var _postsKey = GlobalKey<CommunityPostsPanelState>();
  DateTime? _lastManualRefresh;
  late final _ownReview = TextEditingController(
    text: widget.episode == 0
        ? widget.work.review
        : widget.work.subReviews['episode:${widget.episode}'] ?? '',
  );
  late bool _privateReview = widget.episode == 0
      ? widget.work.privateReview
      : widget.work.privateEpisodeReviews.contains(widget.episode);
  bool _savingReview = false, _flushAfterLoad = false;
  String? _reviewFeedback;
  late final String _previousReview = _ownReview.text;

  /// An existing review opens for reading; only a first one opens the editor.
  late bool _editingReview = _previousReview.trim().isEmpty;
  late String? _lastSavedBody = _previousReview.trim();
  late bool? _lastSavedPrivacy = _privateReview;
  late double? _rating = widget.initialRating;
  late double? _lastSavedRating = _rating;
  bool get _reviewChanged =>
      _lastSavedBody != _ownReview.text.trim() ||
      _lastSavedPrivacy != _privateReview ||
      _lastSavedRating != _rating ||
      _draftMedia != null;
  bool get _validReviewDraft =>
      _ownReview.text.trim().isNotEmpty ||
      (widget.onSaveEvaluation != null && _draftMedia == null);

  Future<void> _saveOwnReview() async {
    final save = widget.onSaveReview;
    if (save == null ||
        _savingReview ||
        !_reviewChanged ||
        !_validReviewDraft) {
      return;
    }
    final body = _ownReview.text.trim();
    if (body.runes.length > 2000) return;
    final draft = _draftMedia;
    final originalUser = _user;
    final media = _media;
    if (draft != null &&
        (!widget.allowReviewAttachments ||
            _privateReview ||
            originalUser == null ||
            media == null ||
            _busy ||
            _draftAccountRevision != MiauCloud.localAccountRevision.value ||
            _draftPermissionRevision != SocialConnections.revision)) {
      setState(
        () => _reviewFeedback =
            'Remova o anexo ou aguarde a confirmação da conta para salvar.',
      );
      return;
    }
    setState(() {
      _savingReview = true;
      _reviewFeedback = null;
    });
    try {
      final saveEvaluation = widget.onSaveEvaluation;
      final saved = saveEvaluation != null && _rating != null
          ? await saveEvaluation(context, body, _privateReview, _rating!)
          : await save(context, body, _privateReview);
      if (!saved) {
        if (mounted) {
          setState(
            () => _reviewFeedback =
                'Não foi possível salvar. Seu texto foi preservado.',
          );
        }
        return;
      }
      if (!mounted) return;
      widget.cache.clear();
      _lastSavedBody = body;
      _lastSavedPrivacy = _privateReview;
      _lastSavedRating = _rating;
      setState(() {
        _editingReview = body.isEmpty || draft != null;
        _reviewFeedback = _privateReview
            ? 'Avaliação privada salva.'
            : 'Avaliação salva no aparelho.';
      });
      if (!_privateReview && _user != null) {
        if (_busy) {
          _flushAfterLoad = true;
        } else {
          await _load(flush: true);
        }
      }
      if (!mounted) return;
      if (draft != null && media != null && originalUser != null) {
        final publicParent = _rows
            .where((row) => row.author == originalUser && row.review == body)
            .firstOrNull;
        if (publicParent == null ||
            _user != originalUser ||
            _draftAccountRevision != MiauCloud.localAccountRevision.value ||
            _draftPermissionRevision != SocialConnections.revision) {
          setState(
            () => _reviewFeedback = 'Texto salvo. O anexo aguarda a resenha aparecer na comunidade.',
          );
          return;
        }
        try {
          final ref = await media.upload(
            originalUser,
            _reviewTarget(originalUser),
            draft,
          );
          if (!mounted ||
              _user != originalUser ||
              _draftAccountRevision != MiauCloud.localAccountRevision.value ||
              _draftPermissionRevision != SocialConnections.revision) {
            return;
          }
          setState(() {
            _attachments[publicParent.id] = ref;
            _draftMedia = null;
            _draftAccountRevision = null;
            _draftPermissionRevision = null;
            _editingReview = false;
            _reviewFeedback = 'Resenha publicada com anexo.';
          });
          if (widget.focusReview && mounted) {
            Navigator.pop(context, 'Resenha publicada com anexo.');
          }
        } catch (_) {
          if (mounted) {
            setState(
              () => _reviewFeedback = 'Texto salvo. Não foi possível confirmar o anexo. Tente novamente.',
            );
          }
        }
      } else if (widget.focusReview &&
          !_privateReview &&
          originalUser != null &&
          _error == null &&
          body.isNotEmpty &&
          _rows.any(
            (row) => row.author == originalUser && row.review == body,
          )) {
        Navigator.pop(context, 'Resenha publicada.');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _reviewFeedback = 'Não foi possível concluir a operação. Confira o texto salvo e tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _savingReview = false);
    }
  }

  /// Removes text and attachment. Stars belong to the work and stay.
  Future<void> _deleteOwnReview() async {
    final save = widget.onSaveReview;
    if (save == null || _savingReview || _reviewChanged) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir a resenha?'),
        content: const Text(
          'O texto e o anexo serão apagados, também na comunidade. As estrelas continuam.',
        ),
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
    );
    if (confirmed != true || !mounted || _savingReview) return;
    setState(() {
      _savingReview = true;
      _reviewFeedback = null;
    });
    var deleted = false, attachmentLeft = false;
    try {
      final user = _user, media = _media;
      if (!_privateReview && user != null && media != null) {
        // With stars the public row stays, and would bring the old image back
        // under a future review.
        try {
          final target = _reviewTarget(user);
          final ref = (await media.presence(user, [target])).single;
          if (ref != null) await media.remove(user, target, ref);
        } catch (_) {
          attachmentLeft = true;
        }
        if (!mounted) return;
      }
      final saveEvaluation = widget.onSaveEvaluation;
      deleted = saveEvaluation != null && _rating != null
          ? await saveEvaluation(context, '', _privateReview, _rating!)
          : await save(context, '', _privateReview);
      if (!mounted) return;
      if (deleted) {
        widget.cache.clear();
        if (!_privateReview && _user != null) await _load(flush: true);
      }
    } catch (_) {
      // Reported below; a local deletion already done is not undone.
    } finally {
      if (mounted) setState(() => _savingReview = false);
    }
    if (!mounted) return;
    if (!deleted) {
      setState(() => _reviewFeedback = 'Não foi possível excluir a resenha.');
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          attachmentLeft
              ? 'Resenha excluída. Não foi possível confirmar a remoção do anexo.'
              : 'Resenha excluída.',
        ),
      ),
    );
    Navigator.pop(context);
  }

  Widget _reviewReader() {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _privateReview ? 'Só você vê' : 'Sua resenha',
                style: theme.textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: 'Editar resenha',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: _savingReview
                  ? null
                  : () => setState(() {
                      _editingReview = true;
                      _reviewFeedback = null;
                    }),
              icon: const Icon(Icons.edit_outlined),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Excluir resenha',
              color: theme.colorScheme.error,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: _savingReview || _reviewChanged
                  ? null
                  : _deleteOwnReview,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
        SelectableText(_ownReview.text.trim()),
        if (_reviewChanged) ...[
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerRight, child: _saveReviewButton()),
        ],
        if (_reviewFeedback != null) ...[
          const SizedBox(height: 8),
          Text(_reviewFeedback!),
        ],
      ],
    );
  }

  Widget _saveReviewButton() => FilledButton(
    onPressed:
        _savingReview ||
            !_reviewChanged ||
            (_draftMedia != null && (_privateReview || _busy)) ||
            !_validReviewDraft
        ? null
        : _saveOwnReview,
    child: Text(
      _savingReview
          ? 'Salvando…'
          : _rating == null
          ? 'Salvar resenha'
          : 'Salvar avaliação',
    ),
  );

  Widget _reviewComposer() => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_rating != null) ...[
            Center(
              child: RatingStars(
                rating: _rating!,
                onChanged: (value) {
                  if (!_savingReview) setState(() => _rating = value);
                },
              ),
            ),
            TextButton(
              onPressed: _savingReview || _rating == 0
                  ? null
                  : () => setState(() => _rating = 0),
              child: const Text('Remover nota'),
            ),
            const SizedBox(height: 12),
          ],
          if (!_editingReview) _reviewReader() else ..._reviewEditor(),
        ],
      ),
    ),
  );

  List<Widget> _reviewEditor() => [
    TextField(
      controller: _ownReview,
      autofocus: widget.focusReview,
      enabled: !_savingReview,
      minLines: 1,
      maxLines: null,
      maxLength: 2000,
      decoration: InputDecoration(
        hintText: 'Escreva sua resenha…',
        suffixIcon: _previousReview.trim().isEmpty
            ? null
            : IconButton(
                tooltip: 'Ver resenha anterior',
                icon: const Icon(Icons.history_rounded),
                onPressed: _savingReview
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          scrollable: true,
                          title: const Text('Resenha anterior'),
                          content: SelectableText(_previousReview),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Fechar'),
                            ),
                          ],
                        ),
                      ),
              ),
      ),
      onChanged: (_) => setState(() {}),
    ),
    const SizedBox(height: 8),
    if (_draftMedia case final draft?)
      SocialMediaImage(draft: draft, preview: true),
    if (_privateReview && _draftMedia != null)
      const Text('Retire o anexo para salvar esta resenha só no aparelho.'),
    Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 4,
      runSpacing: 4,
      children: [
        ReviewVisibilityButton(
          isPrivate: _privateReview,
          onChanged: _savingReview
              ? null
              : (value) async {
                  if (await confirmLegacyReviewVisibility(
                        context,
                        wasPrivate: _privateReview,
                        nextPrivate: value,
                        legacyText: _previousReview,
                      ) &&
                      mounted) {
                    setState(() => _privateReview = value);
                  }
                },
        ),
        const SizedBox(width: 6),
        if (widget.allowReviewAttachments &&
            _media != null &&
            _user != null &&
            (!_privateReview || _draftMedia != null))
          SocialMediaClip(
            value: _draftMedia,
            enabled: !_savingReview,
            pickOnlineGif: SocialGiphy.platformKey.isEmpty
                ? null
                : pickSocialGiphy,
            onChanged: (value) {
              if (!mounted || _savingReview) return;
              setState(() {
                _draftMedia = value;
                _draftAccountRevision = MiauCloud.localAccountRevision.value;
                _draftPermissionRevision = SocialConnections.revision;
                _reviewFeedback = null;
              });
            },
          ),
        _saveReviewButton(),
      ],
    ),
    if (!widget.allowReviewAttachments)
      const Text('Salve a ficha do episódio antes de anexar arquivos.'),
    if (_reviewFeedback != null) Text(_reviewFeedback!),
  ];

  Future<void> _refreshReviews() async {
    if (_busy || _switching || _tab != 0) return;
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    await _load();
  }

  Future<void> _refreshPosts() async {
    if (_switching || _tab != 1) return;
    await _postsKey.currentState?.refresh();
  }

  Future<void> _refreshComments() async {
    if (_switching || _tab != 3) return;
    await _commentsKey.currentState?.refresh();
  }

  Future<void> _selectTab(int tab) async {
    if (_tab == tab || _switching || _user == null) return;
    _switching = true;
    FocusScope.of(context).unfocus();
    try {
      await _cloud.requireAccount(expectedUser: _user!);
      if (!mounted) return;
      final changed = _permissionRevision != SocialConnections.revision;
      _slideDirection =
          _visualTabOrder.indexOf(tab) > _visualTabOrder.indexOf(_tab) ? 1 : -1;
      setState(() {
        _tab = tab;
        if (changed) {
          _permissionRevision = SocialConnections.revision;
          _postsKey = GlobalKey<CommunityPostsPanelState>();
          _commentsKey = GlobalKey<CommunityPostsPanelState>();
          _commentsVisited = false;
          widget.cache.clear();
          _rows.clear();
          _interactions.clear();
          _hasData = false;
          _average = null;
          _count = 0;
          _more = false;
          _nextCursor = null;
          _postsVisited = false;
        }
        if (tab == 1) _postsVisited = true;
        if (tab == 2) _criticsVisited = true;
        if (tab == 3) _commentsVisited = true;
      });
      if (!MediaQuery.disableAnimationsOf(context)) {
        _tabAnimation.forward(from: 0);
      }
      if (!_busy && (changed || (tab == 0 && !_hasData))) {
        await _load(sessionOnly: tab != 0);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _user = null;
          _tab = 0;
          _rows.clear();
          _interactions.clear();
          _hasData = false;
          _average = null;
          _count = 0;
          _more = false;
          _postsVisited = false;
          _commentsVisited = false;
          _commentsKey = GlobalKey<CommunityPostsPanelState>();
          widget.cache.clear();
          _error = 'A conta mudou. Reabra as avaliações.';
        });
      }
    } finally {
      _switching = false;
    }
  }

  void _apply(SocialReviewPageData data, {bool append = false}) {
    if (!append) {
      _rows.clear();
      _interactions.clear();
    }
    _rows.addAll(data.reviews);
    _average = data.average;
    _count = data.count;
    _more = data.more;
    _nextCursor = data.nextCursor;
    _hasData = true;
  }

  @override
  void initState() {
    super.initState();
    _load(
      flush: widget.onMissingWork != null && !widget.focusReview,
      sessionOnly: widget.focusReview || _tab == 3,
    );
  }

  @override
  void dispose() {
    _tabAnimation.dispose();
    _ownReview.dispose();
    _commentScroll.dispose();
    _postScroll.dispose();
    _episodeCommentScroll.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _load({
    bool append = false,
    bool flush = false,
    bool sessionOnly = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _cloud.readSession();
      final user = _cloud.userId;
      if (user == null) {
        throw const CloudFailure(
          'Entre na Conta Miau para ver avaliações da comunidade.',
        );
      }
      if (_user != null && _user != user) {
        throw const CloudFailure('A conta mudou. Reabra as avaliações.');
      }
      if (!mounted) return;
      if (_user == null) {
        setState(() {
          _user = user;
          _permissionRevision = SocialConnections.revision;
        });
        if (!widget.focusReview) unawaited(_checkExternal());
      }
      if (sessionOnly) return;
      if (flush && widget.onMissingWork != null) {
        try {
          await widget.onMissingWork!(user);
        } catch (_) {
          if (mounted && _reviewFeedback != null && !_privateReview) {
            setState(
              () => _reviewFeedback = 'Resenha salva no aparelho. Publicação pendente de sincronização.',
            );
          }
        }
      }
      if (!mounted) return;
      if (!append && !_hasData) {
        final cached = widget.cache.read(
          user,
          widget.kind,
          widget.catalog,
          widget.episode,
        );
        if (cached != null) setState(() => _apply(cached));
      }
      final revision = SocialConnections.revision;
      final data = await _service.read(
        widget.kind,
        widget.catalog,
        widget.episode,
        expectedUser: user,
        after: append ? _nextCursor : null,
      );
      if (!mounted) return;
      if (revision != SocialConnections.revision) {
        throw const CloudFailure('As permissões mudaram. Atualize novamente.');
      }
      Map<String, CommunityInteraction> counts = {};
      try {
        counts = await _reviewActions.summaries(
          data.reviews.map((r) => r.id).toList(),
          user: user,
          includePreview: true,
        );
      } catch (_) {
        // A missing summary must not hide a readable review.
        await _cloud.requireAccount(expectedUser: user);
      }
      if (!mounted) return;
      if (revision != SocialConnections.revision) {
        throw const CloudFailure('As permissões mudaram. Atualize novamente.');
      }
      final mediaRefs = <String, SocialMediaRef>{};
      final media = _media;
      if (media != null && data.reviews.isNotEmpty) {
        try {
          final refs = await media.presence(user, [
            for (final review in data.reviews) _reviewTarget(review.author),
          ]);
          for (var i = 0; i < data.reviews.length; i++) {
            if (refs[i] case final value?) {
              mediaRefs[data.reviews[i].id] = value;
            }
          }
        } catch (_) {
          // A review can be read when the media service is unavailable.
        }
      }
      if (!mounted || revision != SocialConnections.revision) return;
      if (!append) {
        widget.cache.store(
          user,
          widget.kind,
          widget.catalog,
          widget.episode,
          data,
        );
      }
      setState(() {
        if (_permissionRevision != revision) {
          _postsKey = GlobalKey<CommunityPostsPanelState>();
        }
        _permissionRevision = revision;
        _apply(data, append: append);
        _interactions.addAll(counts);
        if (!append) _attachments.clear();
        _attachments.addAll(mediaRefs);
        if (_reviewFeedback != null && !_privateReview) {
          final published = _rows.any(
            (row) => row.author == user && row.review == _ownReview.text.trim(),
          );
          _reviewFeedback = published ? 'Resenha publicada.' : 'Resenha salva no aparelho. Publicação pendente de sincronização.';
        }
      });
    } catch (error) {
      widget.cache.clear();
      var verified = false;
      if (_user != null) {
        try {
          await _cloud.requireAccount(expectedUser: _user);
          verified = true;
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          if (!verified) {
            _user = null;
            _tab = 0;
            _postsVisited = false;
            _commentsVisited = false;
            _commentsKey = GlobalKey<CommunityPostsPanelState>();
          }
          _hasData = false;
          _rows.clear();
          _interactions.clear();
          _average = null;
          _count = 0;
          _more = false;
          if (_reviewFeedback != null && !_privateReview) {
            _reviewFeedback = 'Resenha salva no aparelho. Publicação pendente de sincronização.';
          }
          _error = error is CloudFailure
              ? error.message
              : AppFailure.describe(error);
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_flushAfterLoad) {
          _flushAfterLoad = false;
          unawaited(_load(flush: true));
        }
      }
    }
  }

  Future<void> _closeReviewComposer() async {
    if (_savingReview) return;
    if (_reviewChanged) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Descartar alterações não salvas?'),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Continuar editando'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Descartar'),
            ),
          ],
        ),
      );
      if (!mounted || discard != true) return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.focusReview) {
      return PopScope(
        canPop: !_savingReview && !_reviewChanged,
        child: AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          scrollable: true,
          title: Text(
            widget.episode > 0
                ? 'Resenha do episódio ${widget.episode}'
                : _rating == null
                ? 'Resenha'
                : 'Minha avaliação',
          ),
          content: SizedBox(width: 420, child: _reviewComposer()),
          actions: [
            TextButton(
              onPressed: _savingReview ? null : _closeReviewComposer,
              child: const Text('Fechar'),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.episode == 0
              ? 'Avaliações da comunidade'
              : 'Comunidade · episódio ${widget.episode}',
        ),
        actions: [
          IconButton(
            tooltip: switch (_tab) {
              0 => 'Atualizar avaliações',
              1 => 'Atualizar publicações',
              3 => 'Atualizar comentários',
              _ => 'Atualizar críticas',
            },
            onPressed: _busy || _switching
                ? null
                : _tab == 0
                ? _refreshReviews
                : _tab == 1
                ? _refreshPosts
                : _tab == 3
                ? _refreshComments
                : () async {
                    await _criticsKey.currentState?.refresh();
                  },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.workTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      if (_tab != 2 && _error == null && _hasData)
                        if (_average == null)
                          const Text('Ainda sem avaliações')
                        else ...[
                          Text(
                            '${_average!.toStringAsFixed(1).replaceAll('.', ',')} / 5 · $_count avaliações',
                          ),
                          RatingStars(
                            rating: (_average! * 2).round() / 2,
                            size: 22,
                          ),
                        ]
                      else if (_tab != 2 && _error != null && _user != null)
                        const Text('Nota geral indisponível'),
                      if (_user != null) ...[
                        const SizedBox(height: 8),
                        _CommunityTabs(
                          selected: _tab,
                          onSelect: _selectTab,
                          showCritics: _externalData?.hasContent == true,
                          showComments: _hasEpisodeComments,
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: ClipRect(
                    child: AnimatedBuilder(
                      animation: _tabAnimation,
                      builder: (context, child) => FractionalTranslation(
                        translation: Offset(
                          _slideDirection *
                              (1 -
                                  Curves.easeOutCubic.transform(
                                    _tabAnimation.value,
                                  )) *
                              .32,
                          0,
                        ),
                        child: child,
                      ),
                      child: IndexedStack(
                        index: _tab,
                        children: [
                          ExcludeFocus(
                            excluding: _tab != 0,
                            child: RefreshIndicator(
                              onRefresh: _refreshReviews,
                              child: SingleChildScrollView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                controller: _commentScroll,
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  4,
                                  16,
                                  16,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (_busy && !_hasData)
                                      const LinearProgressIndicator(),
                                    if (_error != null) ...[
                                      Text(_error!),
                                      TextButton(
                                        onPressed: _busy ? null : () => _load(),
                                        child: const Text('Tentar novamente'),
                                      ),
                                    ],
                                    if (_hasData && _rows.isEmpty && !_busy)
                                      const Text('Ainda não há resenhas.'),
                                    for (final review in _rows)
                                      if (_user != null)
                                        _ReviewTile(
                                          key: ValueKey(review.id),
                                          review: review,
                                          user: _user!,
                                          verified: !_busy,
                                          service: _posts,
                                          actions: _reviewActions,
                                          interaction: _interactions[review.id],
                                          media: _media,
                                          attachment: _attachments[review.id],
                                          target: _reviewTarget(review.author),
                                          onAttachmentRemoved: () {
                                            if (mounted) {
                                              setState(
                                                () => _attachments.remove(
                                                  review.id,
                                                ),
                                              );
                                            }
                                          },
                                        ),
                                    if (_more)
                                      TextButton(
                                        onPressed: _busy
                                            ? null
                                            : () => _load(append: true),
                                        child: const Text('Carregar mais'),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          ExcludeFocus(
                            excluding: _tab != 1,
                            child: RefreshIndicator(
                              onRefresh: _refreshPosts,
                              child: SingleChildScrollView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                controller: _postScroll,
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  4,
                                  16,
                                  16,
                                ),
                                child: _user != null && _postsVisited
                                    ? CommunityPostsPanel(
                                        key: _postsKey,
                                        externalRefresh: true,
                                        service: _posts,
                                        user: _user!,
                                        kind: widget.kind,
                                        catalog: widget.catalog,
                                        episode: widget.episode,
                                        workKey: widget.workKey,
                                        showHeading: false,
                                        beforePublish: widget.beforePublish,
                                        onMissingWork: widget.onMissingWork,
                                        socialMedia: _media,
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ),
                          ExcludeFocus(
                            excluding: _tab != 2,
                            child: _user != null && _criticsVisited
                                ? ExternalReviewsPanel(
                                    key: _criticsKey,
                                    work: widget.work,
                                    episode: widget.episode,
                                    service: _externalReviews,
                                    initialData: _externalData,
                                  )
                                : const SizedBox.shrink(),
                          ),
                          ExcludeFocus(
                            excluding: _tab != 3,
                            child: RefreshIndicator(
                              onRefresh: _refreshComments,
                              child: SingleChildScrollView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                controller: _episodeCommentScroll,
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  4,
                                  16,
                                  16,
                                ),
                                child:
                                    _user != null &&
                                        _commentsVisited &&
                                        _hasEpisodeComments
                                    ? CommunityPostsPanel(
                                        key: _commentsKey,
                                        externalRefresh: true,
                                        showHeading: false,
                                        service: _posts,
                                        user: _user!,
                                        kind: widget.kind,
                                        catalog: widget.catalog,
                                        episode: widget.episode,
                                        workKey: widget.workKey,
                                        episodeComments: true,
                                        initialDraft: _initialCommentConsumed
                                            ? ''
                                            : widget.initialComment,
                                        initialId: _initialCommentConsumed
                                            ? null
                                            : widget.initialCommentId,
                                        onMissingWork: widget.onMissingWork,
                                        onConfirmed: () {
                                          _initialCommentConsumed = true;
                                          widget.onCommentConfirmed?.call();
                                        },
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ),
      ),
    );
  }
}

class _CommunityTabs extends StatelessWidget {
  const _CommunityTabs({
    required this.selected,
    required this.onSelect,
    required this.showCritics,
    required this.showComments,
  });
  final bool showComments;
  final bool showCritics;
  final int selected;
  final Future<void> Function(int) onSelect;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHighest,
      shape: StadiumBorder(side: BorderSide(color: colors.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          children: [
            for (final (i, label) in [
              (0, 'Resenhas'),
              if (showComments) (3, 'Comentários'),
              (1, 'Publicações'),
              if (showCritics) (2, 'Críticos'),
            ]) ...[
              if (i != 0)
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: colors.outlineVariant,
                ),
              Expanded(
                child: Semantics(
                  button: true,
                  selected: selected == i,
                  child: InkWell(
                    onTap: () => onSelect(i),
                    child: Ink(
                      color: selected == i
                          ? colors.primaryContainer
                          : colors.surfaceContainerHighest,
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 6,
                      ),
                      child: Center(
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                color: selected == i
                                    ? colors.onPrimaryContainer
                                    : colors.onSurface,
                                fontWeight: selected == i
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    super.key,
    required this.review,
    required this.user,
    required this.verified,
    required this.service,
    required this.actions,
    required this.interaction,
    required this.target,
    this.media,
    this.attachment,
    this.onAttachmentRemoved,
  });
  final bool verified;
  final SocialReview review;
  final SocialMediaTarget target;
  final SocialMediaAccess? media;
  final SocialMediaRef? attachment;
  final VoidCallback? onAttachmentRemoved;
  final String user;
  final CommunityPosts service;
  final SocialReviewInteractions actions;
  final CommunityInteraction? interaction;
  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SocialAvatar(index: review.avatar, photoPng: review.photoPng),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(review.name),
                      InkWell(
                        onTap: !verified
                            ? null
                            : () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => VisitorSocialProfilePage(
                                    profileId: review.author,
                                    expectedUser: user,
                                  ),
                                ),
                              ),
                        child: Text(
                          '@${review.username}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (verified && review.author != user && review.review.isEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: SocialReportButton(
                  user: user,
                  target: review.id,
                  scope: 0,
                ),
              ),
            const SizedBox(height: 12),
            Visibility(
              visible: verified,
              maintainState: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CommunityEvaluation(
                    rating: review.rating,
                    emotion: review.emotion,
                  ),
                  if (review.review.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    CommunitySpoilerContent(
                      key: ValueKey('legacy-spoiler:${review.id}'),
                      reported: review.spoilerReported,
                      reportUser: review.author == user ? null : user,
                      reportTarget: review.author == user ? null : review.id,
                      onReport: review.author == user
                          ? null
                          : () => service.reportSpoiler(
                              review.id,
                              user: user,
                              legacyReview: true,
                            ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SocialMentionText(
                            body: review.review,
                            user: user,
                            source: review.id,
                            scope: 0,
                          ),
                          if (media case final service?)
                            if (attachment case final ref?)
                              SocialMediaInline(
                                key: ValueKey(ref.id),
                                service: service,
                                user: user,
                                target: target,
                                reference: ref,
                                onRemoved: review.author == user
                                    ? onAttachmentRemoved
                                    : null,
                              ),
                          const SizedBox(height: 12),
                          _inlineActions(context),
                        ],
                      ),
                    ),
                  ] else
                    _inlineActions(context),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _inlineActions(BuildContext context) => CommunityInlineActions(
    key: ValueKey('review-actions:${review.id}'),
    hintText: 'Responder à resenha…',
    interaction: interaction,
    enabled: verified,
    refresh: () async {
      final values = await actions.summaries(
        [review.id],
        user: user,
        includePreview: true,
      );
      return values[review.id] ??
          (throw const CloudFailure('Comentário indisponível.'));
    },
    setLike: (wanted) =>
        actions.like(review.id, review.id, user: user, wanted: wanted),
    sendReply: (id, body) =>
        actions.sendConfirmed(review.id, id, review.author, body, user: user),
    currentUser: user,
    setReplyLike: (id, wanted) =>
        actions.setReplyLike(review.id, id, user: user, wanted: wanted),
    loadInlineReplies: (offset) =>
        actions.inlineReplies(review.id, user: user, offset: offset),
    sendMentionReply: (id, recipient, body) =>
        actions.sendConfirmed(review.id, id, recipient, body, user: user),
    editInlineReply: (id, body) =>
        actions.edit(review.id, id, body, user: user),
    deleteInlineReply: (id) => actions.remove(review.id, id, user: user),
    // Other callers still use the standalone thread for notification deep links.
    openReplies: () async => false,
  );
}

/// The legacy privacy flag controls both rating and saved text. Never
/// accidentally expose an old private note while changing rating visibility.
Future<bool> confirmLegacyReviewVisibility(
  BuildContext context, {
  required bool wasPrivate,
  required bool nextPrivate,
  required String legacyText,
}) async {
  if (!wasPrivate || nextPrivate || legacyText.trim().isEmpty) return true;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Compartilhar avaliação anterior?'),
          content: const Text(
            'A resenha ou comentário anterior também ficará visível conforme as permissões do seu perfil.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Manter privada'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Compartilhar'),
            ),
          ],
        ),
      ) ==
      true;
}

/// Compact visibility selector adjacent to the save/publish action.
class ReviewVisibilityButton extends StatelessWidget {
  const ReviewVisibilityButton({
    super.key,
    required this.isPrivate,
    required this.onChanged,
  });
  final bool isPrivate;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<bool>(
    tooltip: isPrivate ? 'Visibilidade: privada' : 'Visibilidade: pública',
    enabled: onChanged != null,
    initialValue: isPrivate,
    onSelected: onChanged,
    iconSize: 22,
    style: IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.padded,
      foregroundColor: Theme.of(context).colorScheme.onSurface,
    ),
    icon: Icon(isPrivate ? Icons.lock_outline : Icons.public_rounded),
    itemBuilder: (_) => const [
      PopupMenuItem(
        value: false,
        child: ListTile(
          dense: true,
          leading: Icon(Icons.public_rounded),
          title: Text('Pública'),
        ),
      ),
      PopupMenuItem(
        value: true,
        child: ListTile(
          dense: true,
          leading: Icon(Icons.lock_outline),
          title: Text('Privada'),
        ),
      ),
    ],
  );
}

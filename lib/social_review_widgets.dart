import 'dart:async';

import 'package:flutter/foundation.dart';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'community_posts.dart';
import 'community_inline_actions.dart';
import 'miau_spacing.dart';
import 'social_review_interactions.dart';
import 'community_posts_panel.dart' show CommunitySpoilerContent;
import 'library.dart';
import 'local_review_media.dart';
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

typedef SaveOwnReview = Future<bool> Function(
  BuildContext context,
  String text,
  bool isPrivate,
);

typedef SaveLocalReviewEvaluation = Future<bool> Function(
  BuildContext context,
  String text,
  bool isPrivate,
  double? rating,
  LocalReviewMediaChange media,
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
  LocalReviewMediaScope? localMediaScope,
  SaveLocalReviewEvaluation? onSaveLocalMedia,
}) async {
  final catalog = socialCatalogId(entry);
  if (catalog.isEmpty && localMediaScope == null) return;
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
      allowReviewAttachments: allowReviewAttachments && catalog.isNotEmpty,
      localMediaScope: localMediaScope,
      onSaveLocalMedia: onSaveLocalMedia,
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
    this.onMissingWork,
    this.onSaveReview,
    this.onSaveEvaluation,
    this.initialRating,
    this.allowReviewAttachments = true,
    this.mediaAccess,
    this.focusReview = false,
    this.localMediaScope,
    this.onSaveLocalMedia,
  });
  final SaveOwnReview? onSaveReview;
  final SaveOwnEvaluation? onSaveEvaluation;
  final double? initialRating;
  final bool allowReviewAttachments;
  final SocialMediaAccess? mediaAccess;
  final bool focusReview;
  final LocalReviewMediaScope? localMediaScope;
  final SaveLocalReviewEvaluation? onSaveLocalMedia;
  final MediaEntry work;
  final _CommunityReviewCache cache;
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

class _CommunityReviewsDialogState extends State<_CommunityReviewsDialog> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  late final _service = SocialReviews(_cloud);
  late final _posts = CommunityPosts(_cloud);
  late final SocialMediaAccess? _media =
      widget.mediaAccess ??
      (socialMediaEnabled ? SocialMediaClient(_cloud) : null);
  final _attachments = <String, SocialMediaRef>{};
  SocialAttachmentDraft? _draftMedia;
  LocalReviewMediaSnapshot? _localSnapshot;
  LocalReviewMedia? _localMedia;
  SocialAttachmentDraft? _localDraft;
  bool _localDirty = false;
  late bool _localReady = !_localSupported;
  bool get _localSupported =>
      widget.localMediaScope != null && widget.onSaveLocalMedia != null;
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
  final _commentScroll = ScrollController();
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
      _draftMedia != null ||
      _localDirty;
  bool get _validReviewDraft =>
      _ownReview.text.trim().isNotEmpty ||
      (widget.onSaveEvaluation != null && _draftMedia == null);

  Future<void> _readLocalMedia([MediaEntry? snapshot]) async {
    final scope = widget.localMediaScope;
    if (!_localSupported || scope == null) return;
    try {
      final stored = await scope.read(snapshot ?? widget.work, widget.episode);
      if (!mounted || !scope.current()) return;
      setState(() {
        _localSnapshot = stored;
        _localMedia = stored.media;
        _localDraft = stored.media?.draft;
        _localDirty = false;
        _localReady = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _localReady = false;
          _reviewFeedback =
              'Não foi possível acessar o anexo local. Reabra a resenha.';
        });
      }
    }
  }

  Future<void> _recoverLocalMedia() async {
    final scope = widget.localMediaScope;
    if (scope == null ||
        !scope.current() ||
        scope.retired == null ||
        scope.recover == null) {
      return;
    }
    try {
      final rows = await scope.retired!();
      if (!mounted || !scope.current()) return;
      final selected = await showDialog<String>(
        context: context,
        builder: (context) => LocalReviewAccountGuard(
          revision: MiauCloud.localAccountRevision,
          current: scope.current,
          builder: () => AlertDialog(
            title: const Text('Anexos privados desvinculados'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (rows.isEmpty)
                  const Text('Nenhum anexo local para recuperar.'),
                for (final (index, row) in rows.indexed)
                  ListTile(
                    title: Text('Anexo ${index + 1} · ${row.mime}'),
                    subtitle: Text('${(row.bytes / 1024).ceil()} KiB'),
                    onTap: () => Navigator.pop(context, row.token),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar'),
              ),
            ],
          ),
        ),
      );
      if (selected == null || !mounted || !scope.current()) return;
      final draft = await scope.recover!(selected);
      if (draft == null || !mounted || !scope.current()) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => LocalReviewAccountGuard(
          revision: MiauCloud.localAccountRevision,
          current: scope.current,
          builder: () => AlertDialog(
            actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
            title: const Text('Usar este anexo só neste aparelho?'),
            scrollable: true,
            content: SocialMediaImage(draft: draft, preview: true),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Usar anexo local'),
              ),
            ],
          ),
        ),
      );
      if (confirmed == true && mounted && scope.current()) {
        setState(() {
          _localDraft = draft;
          _localDirty = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _reviewFeedback = 'Não foi possível recuperar o anexo local.',
        );
      }
    }
  }

  LocalReviewMediaChange? _localChange({bool remove = false}) {
    final scope = widget.localMediaScope;
    if (!_localSupported ||
        !_localReady ||
        scope == null ||
        (_localMedia == null && !_localDirty)) {
      return null;
    }
    final snapshot = _localSnapshot!;
    return LocalReviewMediaChange(
      owner: scope.owner,
      episode: widget.episode,
      expectedToken: _localMedia?.token,
      expectedIncarnation: snapshot.incarnation,
      expectedReviewHash: snapshot.reviewHash,
      action: remove || (_localDirty && _localDraft == null)
          ? LocalReviewMediaAction.remove
          : _localDirty
          ? LocalReviewMediaAction.replace
          : LocalReviewMediaAction.keep,
      current: scope.current,
      draft: _localDirty ? _localDraft : null,
    );
  }

  MediaEntry _savedReviewSnapshot(String body) {
    final next = MediaEntry.fromJson(widget.work.toJson());
    if (widget.episode == 0) {
      next.review = body;
      next.privateReview = _privateReview;
    } else {
      next.subReviews['episode:${widget.episode}'] = body;
      if (_privateReview) {
        next.privateEpisodeReviews.add(widget.episode);
      } else {
        next.privateEpisodeReviews.remove(widget.episode);
      }
    }
    return next;
  }

  Future<bool> _confirmKeepLocal(bool nextPrivate) async {
    if (nextPrivate || _localDraft == null) return true;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
            title: const Text('Manter anexo apenas neste aparelho?'),
            content: const Text(
              'Só o texto da resenha ficará público. Sua imagem ou GIF privado não será enviado.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Manter anexo local'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _saveOwnReview() async {
    final save = widget.onSaveReview;
    if (save == null ||
        !_localReady ||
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
      final localChange = _localChange();
      final saved = localChange != null
          ? await widget.onSaveLocalMedia!(
              context,
              body,
              _privateReview,
              _rating,
              localChange,
            )
          : saveEvaluation != null && _rating != null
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
      if (localChange != null) {
        await _readLocalMedia(_savedReviewSnapshot(body));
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
    if (save == null || !_localReady || _savingReview || _reviewChanged) return;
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
      final localChange = _localChange(remove: true);
      deleted = localChange != null
          ? await widget.onSaveLocalMedia!(
              context,
              '',
              _privateReview,
              _rating,
              localChange,
            )
          : saveEvaluation != null && _rating != null
          ? await saveEvaluation(context, '', _privateReview, _rating!)
          : await save(context, '', _privateReview);
      if (!mounted) return;
      if (deleted) {
        if (_localMedia != null && mounted) {
          setState(() {
            _localMedia = null;
            _localDraft = null;
            _localDirty = false;
          });
        }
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
            !_localReady ||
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
            Center(
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: _savingReview || _rating == 0
                    ? null
                    : () => setState(() => _rating = 0),
                child: const Text('Remover nota'),
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (!_editingReview) _reviewReader() else ..._reviewEditor(),
          if (!_editingReview && _localDraft != null) ...[
            if (widget.localMediaScope?.current() == true) ...[
              const Text('Anexo privado · só neste aparelho'),
              SocialMediaImage(draft: _localDraft!, preview: true),
            ],
          ],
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
    if (_localDraft != null && widget.localMediaScope?.current() == true) ...[
      const Text('Anexo privado · só neste aparelho, nunca sincronizado'),
      SocialMediaImage(draft: _localDraft!, preview: true),
    ],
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
                      mounted &&
                      await _confirmKeepLocal(value) &&
                      mounted) {
                    setState(() => _privateReview = value);
                  }
                },
        ),
        const SizedBox(width: 6),
        if (_localSupported &&
            _localReady &&
            widget.localMediaScope?.current() == true &&
            (_privateReview || _localDraft != null))
          SocialMediaClip(
            value: _localDraft,
            enabled: !_savingReview,
            onChanged: (value) {
              if (!mounted ||
                  _savingReview ||
                  widget.localMediaScope?.current() != true) {
                return;
              }
              setState(() {
                _localDraft = value;
                _localDirty = true;
                _reviewFeedback = null;
              });
            },
          ),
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
    if (!widget.allowReviewAttachments && !_localSupported)
      const Text('Salve a ficha do episódio antes de anexar arquivos.'),
    if (_privateReview && !_localSupported)
      const Text(
        'Anexo privado indisponível nesta ficha ou neste dispositivo.',
      ),
    if (_privateReview &&
        _localSupported &&
        _localReady &&
        widget.localMediaScope?.retired != null)
      TextButton(
        onPressed: _savingReview ? null : _recoverLocalMedia,
        child: const Text('Recuperar anexo local desvinculado'),
      ),
    if (_reviewFeedback != null) Text(_reviewFeedback!),
  ];

  Future<void> _refreshReviews() async {
    if (_busy) return;
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    await _load();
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
    if (_localSupported) unawaited(_readLocalMedia());
    _load(
      flush: widget.onMissingWork != null && !widget.focusReview,
      sessionOnly: widget.focusReview,
    );
  }

  @override
  void dispose() {
    _ownReview.dispose();
    _commentScroll.dispose();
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
        });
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
    final scope = widget.localMediaScope;
    if (scope != null) {
      return LocalReviewAccountGuard(
        revision: MiauCloud.localAccountRevision,
        current: scope.current,
        builder: () => _buildReview(context),
      );
    }
    return _buildReview(context);
  }

  Widget _buildReview(BuildContext context) {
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
            tooltip: 'Atualizar avaliações',
            onPressed: _busy ? null : _refreshReviews,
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
                      if (_error == null && _hasData)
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
                      else if (_error != null && _user != null)
                        const Text('Nota geral indisponível'),
                      const SizedBox(height: 8),
                      Text(
                        'Resenhas',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _refreshReviews,
                    child: SingleChildScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      controller: _commentScroll,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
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
                                      () => _attachments.remove(review.id),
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

/// Keep account-bound content off screen after the account revision changes.
class LocalReviewAccountGuard extends StatelessWidget {
  const LocalReviewAccountGuard({
    super.key,
    required this.revision,
    required this.current,
    required this.builder,
  });
  final ValueListenable<int> revision;
  final bool Function() current;
  final Widget Function() builder;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: revision,
    builder: (context, _, child) => current()
        ? builder()
        : AlertDialog(
            content: const Text('Conta alterada. Reabra a resenha.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Fechar'),
              ),
            ],
          ),
  );
}

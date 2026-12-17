// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'app_failure.dart';
import 'cloud_backup.dart';
import 'community_posts.dart';
import 'community_posts_panel.dart';
import 'emotions.dart';
import 'library.dart';
import 'rating_stars.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_hidden_works.dart';
import 'social_review_projection.dart';
import 'social_reviews.dart';
import 'social_review_thread.dart';
import 'social_profile_view.dart';
import 'social_mention_text.dart';
import 'social_report_button.dart';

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
    this.iconStyle,
    this.alreadyWatched,
  });
  final MediaEntry entry;
  final int episode;
  final http.Client Function()? clientFactory;
  final Future<bool> Function()? beforeOpen;
  final Future<bool> Function(BuildContext)? beforePublish;
  final Future<bool> Function(String user)? onMissingWork;
  final bool iconOnly;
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
        final watched =
            widget.alreadyWatched ??
            (widget.episode > 0
                ? widget.entry.watchedEpisodes.contains(widget.episode)
                : widget.entry.status == MediaStatus.completed);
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
              kind: widget.entry.kind,
              workTitle: widget.entry.title,
              workKey: socialWorkKey(widget.entry),
              catalog: catalog,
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

    if (widget.iconOnly) {
      return IconButton.filled(
        style: widget.iconStyle,
        tooltip: 'Avaliações da comunidade',
        icon: const Icon(Icons.chat_bubble_outline_rounded),
        onPressed: _opening ? null : open,
      );
    }
    return OutlinedButton.icon(
      icon: const Icon(Icons.chat_bubble_outline_rounded),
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
    required this.kind,
    required this.workTitle,
    required this.workKey,
    required this.catalog,
    required this.episode,
    required this.cache,
    this.clientFactory,
    this.beforePublish,
    this.onMissingWork,
  });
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

class _CommunityReviewsDialogState extends State<_CommunityReviewsDialog> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  late final _service = SocialReviews(_cloud);
  late final _posts = CommunityPosts(_cloud);
  final _rows = <SocialReview>[];
  bool _busy = false, _more = false;
  String? _error, _user, _nextCursor;
  double? _average;
  int _count = 0;
  bool _hasData = false;

  void _apply(SocialReviewPageData data, {bool append = false}) {
    if (!append) _rows.clear();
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
    _load();
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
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
      if (_user == null) setState(() => _user = user);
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
      if (!append) {
        widget.cache.store(
          user,
          widget.kind,
          widget.catalog,
          widget.episode,
          data,
        );
      }
      setState(() => _apply(data, append: append));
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
          if (!verified) _user = null;
          _hasData = false;
          _rows.clear();
          _average = null;
          _count = 0;
          _more = false;
          _error = error is CloudFailure
              ? error.message
              : AppFailure.describe(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.episode == 0
            ? 'Avaliações da comunidade'
            : 'Comunidade · episódio ${widget.episode}',
      ),
    ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.workTitle,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                if (_busy && !_hasData) const LinearProgressIndicator(),
                if (_error != null) ...[
                  Text(_error!),
                  TextButton(
                    onPressed: _busy ? null : () => _load(),
                    child: const Text('Tentar novamente'),
                  ),
                ],
                if (_error == null && _hasData) ...[
                  if (_average == null)
                    const Text('Ainda sem avaliações')
                  else ...[
                    Text(
                      '${_average!.toStringAsFixed(1).replaceAll('.', ',')} / 5 · $_count avaliações',
                    ),
                    RatingStars(rating: (_average! * 2).round() / 2, size: 22),
                  ],
                ],
                if (_user != null)
                  CommunityPostsPanel(
                    key: ValueKey(
                      'posts:${_user!}:${widget.catalog}:${widget.episode}',
                    ),
                    service: _posts,
                    user: _user!,
                    kind: widget.kind,
                    catalog: widget.catalog,
                    episode: widget.episode,
                    workKey: widget.workKey,
                    quietLoading: _busy && _hasData,
                    beforePublish: widget.beforePublish,
                    onMissingWork: widget.onMissingWork,
                  ),
                if (_rows.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Avaliações e resenhas anteriores',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
                for (final review in _rows)
                  _ReviewTile(
                    key: ValueKey(review.id),
                    review: review,
                    user: _user!,
                    verified: !_busy,
                    service: _posts,
                  ),
                if (_more)
                  TextButton(
                    onPressed: _busy ? null : () => _load(append: true),
                    child: const Text('Carregar mais'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ),
    ),
  );
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    super.key,
    required this.review,
    required this.user,
    required this.verified,
    required this.service,
  });
  final bool verified;
  final SocialReview review;
  final String user;
  final CommunityPosts service;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SocialAvatar(index: review.avatar),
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
            if (verified && review.author != user)
              Align(
                alignment: Alignment.centerRight,
                child: SocialReportButton(
                  user: user,
                  target: review.id,
                  scope: 0,
                ),
              ),
            if (review.rating != null)
              RatingStars(rating: review.rating!, size: 18)
            else
              const Text('Não avaliou'),
            if (verified) ...[
              if (review.emotion != null &&
                  review.emotion! >= 0 &&
                  review.emotion! < socialEmotionKeys.length)
                EmotionCat(
                  emotion: socialEmotionKeys[review.emotion!],
                  size: 36,
                ),
              if (review.review.isNotEmpty)
                CommunitySpoilerContent(
                  key: ValueKey('legacy-spoiler:${review.id}'),
                  reported: review.spoilerReported,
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
                      _threadButton(context),
                    ],
                  ),
                )
              else
                _threadButton(context),
            ],
          ],
        ),
      ),
    );
  }

  Widget _threadButton(BuildContext context) => OutlinedButton.icon(
    icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
    label: const Text('Curtidas e respostas'),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => SocialReviewThreadDialog(review: review, user: user),
    ),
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

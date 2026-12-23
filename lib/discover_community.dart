import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'catalog_screen.dart';
import 'cloud_backup.dart';
import 'community_posts.dart';
import 'community_reply_page.dart';
import 'library.dart';
import 'rating_stars.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_library.dart';
import 'social_media_client.dart';
import 'social_profile_view.dart';
import 'social_remote_library.dart';
import 'social_review_thread.dart';
import 'social_search_results.dart';

/// Title of Discover with the two views beside it, always on one line.
class DiscoverHeader extends StatelessWidget {
  const DiscoverHeader({
    super.key,
    required this.community,
    required this.onChanged,
  });
  final bool community;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'Descobrir',
              maxLines: 1,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Material(
          color: colors.surfaceContainerHighest,
          shape: StadiumBorder(side: BorderSide(color: colors.outlineVariant)),
          clipBehavior: Clip.antiAlias,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (value, label, icon) in const [
                (false, 'Pesquisa', Icons.search_rounded),
                (true, 'Comunidade', Icons.groups_outlined),
              ])
                Tooltip(
                  message: label,
                  excludeFromSemantics: true,
                  child: Semantics(
                    button: true,
                    selected: community == value,
                    label: label,
                    child: InkWell(
                      onTap: community == value ? null : () => onChanged(value),
                      child: Ink(
                        width: 52,
                        height: 48,
                        color: community == value
                            ? colors.primaryContainer
                            : colors.surfaceContainerHighest,
                        child: Icon(
                          icon,
                          size: 22,
                          color: community == value
                              ? colors.onPrimaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What public profiles published, newest first. Nothing is requested until
/// this view is opened, and nothing here is written to disk.
class DiscoverCommunity extends StatefulWidget {
  const DiscoverCommunity({
    super.key,
    required this.active,
    required this.header,
    required this.onOpen,
    this.onAccount,
    this.library = const [],
    this.clientFactory,
    this.mediaAccess,
    this.onOpenEpisode,
  });
  final SocialOpenEpisode? onOpenEpisode;
  final bool active;
  final Widget header;
  final Future<void> Function(MediaEntry) onOpen;
  final VoidCallback? onAccount;
  final List<MediaEntry> library;
  final http.Client Function()? clientFactory;
  final SocialMediaAccess? mediaAccess;

  @override
  State<DiscoverCommunity> createState() => _DiscoverCommunityState();
}

class _Page {
  final events = <SocialActivity>[];
  PublicFeedCursor? next;
  DateTime loadedAt = DateTime.now();
}

class _DiscoverCommunityState extends State<DiscoverCommunity> {
  static const _freshFor = Duration(minutes: 2);
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  late final _library = SocialLibrary(_cloud);
  late final SocialMediaAccess? _media =
      widget.mediaAccess ??
      (socialMediaEnabled ? SocialMediaClient(_cloud) : null);

  /// One list per filter, all of the same account and set of connections.
  final _pages = <MediaKind?, _Page>{};
  MediaKind? _kind;
  String? _user;
  int _connections = SocialConnections.revision;
  int _generation = 0;
  bool _busy = false, _opening = false, _checked = false;
  String? _error;
  DateTime? _lastManualRefresh;

  @override
  void initState() {
    super.initState();
    MiauCloud.localAccountRevision.addListener(_accountChanged);
    if (widget.active) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant DiscoverCommunity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) unawaited(_load());
  }

  @override
  void dispose() {
    MiauCloud.localAccountRevision.removeListener(_accountChanged);
    _client.close();
    super.dispose();
  }

  /// Another account must never see rows authorized for the previous one.
  void _accountChanged() {
    if (!mounted) return;
    setState(() {
      _generation++;
      _pages.clear();
      _user = null;
      _error = null;
      _busy = false;
      _checked = false;
    });
    if (widget.active) unawaited(_load());
  }

  Future<void> _refresh() async {
    final last = _lastManualRefresh;
    final now = DateTime.now();
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    await _load(force: true);
  }

  Future<void> _load({bool force = false, bool append = false}) async {
    if (_busy && (append || force)) return;
    final generation = ++_generation;
    final kind = _kind;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _cloud.readSession();
      if (!mounted || generation != _generation) return;
      final user = _cloud.userId;
      final connections = SocialConnections.revision;
      if (user != _user || connections != _connections) _pages.clear();
      setState(() {
        _user = user;
        _connections = connections;
        _checked = true;
      });
      final current = _pages[kind];
      if (user == null ||
          (append && current?.next == null) ||
          (!append &&
              !force &&
              current != null &&
              DateTime.now().difference(current.loadedAt) < _freshFor)) {
        return;
      }
      final page = await _library.publicFeed(
        expectedUser: user,
        kind: kind,
        after: append ? current!.next : null,
      );
      if (!mounted || generation != _generation) return;
      // A block made meanwhile invalidates what this answer was allowed to list.
      if (connections != SocialConnections.revision) {
        _pages.clear();
        throw const CloudFailure('As conexões mudaram. Atualize a comunidade.');
      }
      setState(() {
        final target = append ? current! : (_pages[kind] = _Page());
        final known = {for (final event in target.events) event.feedKey};
        target.events.addAll(
          page.events.where((event) => known.add(event.feedKey)),
        );
        target.next = page.next;
      });
    } catch (error) {
      // Rows already listed stay: they were public, and opening one asks again.
      if (mounted && generation == _generation) {
        setState(
          () => _error = error is CloudFailure
              ? error.message
              : AppFailure.describe(error),
        );
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _guard(Future<void> Function(String user) action) async {
    final user = _user;
    if (user == null || _opening) return;
    setState(() => _opening = true);
    try {
      await action(user);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(AppFailure.describe(error))));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _forget(SocialActivity event) {
    if (!mounted) return;
    setState(() {
      for (final page in _pages.values) {
        page.events.removeWhere((row) => row.feedKey == event.feedKey);
      }
    });
  }

  Future<void> _openReview(SocialActivity event) => _guard((user) async {
    final available = await showFeedReview(
      context,
      library: _library,
      media: _media,
      event: event,
      user: user,
      works: widget.library,
      community: true,
      onConversation: (review) => unawaited(_openConversation(review, user)),
    );
    if (!available) _forget(event);
  });

  Future<void> _openConversation(SocialActivity review, String user) async {
    if (review.eventType == 'review') {
      await showDialog<void>(
        context: context,
        builder: (_) => SocialReviewThreadDialog.fromNotice(
          root: review.id,
          author: review.owner,
          handle: review.username,
          user: user,
          activity: false,
          contextLabel: review.work.title,
        ),
      );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CommunityRepliesPage(
          post: CommunityPost(
            id: review.id,
            author: review.owner,
            username: review.username,
            name: review.username,
            avatar: review.avatar,
            body: review.body!,
            createdAt: review.at,
          ),
          service: CommunityPosts(_cloud),
          user: user,
          showPost: true,
        ),
      ),
    );
  }

  Future<void> _openWork(SocialActivity event) => _guard((user) async {
    final saved = _saved(event.work);
    if (saved != null) {
      final openEpisode = widget.onOpenEpisode;
      if (event.episode case final episode?
          when openEpisode != null && saved.episodic) {
        return openEpisode(saved, episode);
      }
      return widget.onOpen(saved);
    }
    final catalog = await resolveSharedCatalog(event.work);
    if (!mounted) return;
    await openSharedWork(
      context,
      _library,
      event.owner,
      user,
      event.work,
      catalog,
      widget.onOpen,
      onAccessLost: () => _forget(event),
    );
  });

  Future<void> _openProfile(SocialActivity event) => _guard(
    (user) => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VisitorSocialProfilePage(
          profileId: event.owner,
          expectedUser: user,
          onOpen: widget.onOpen,
        ),
      ),
    ),
  );

  MediaEntry? _saved(SharedWork work) => savedSharedWork(widget.library, work);

  Widget _message(IconData icon, String text, {Widget? action}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 8),
    child: Column(
      children: [
        Icon(icon, size: 36),
        const SizedBox(height: 12),
        Text(text, textAlign: TextAlign.center),
        if (action != null) ...[const SizedBox(height: 12), action],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final page = _pages[_kind];
    final events = page?.events ?? const <SocialActivity>[];
    final signedOut = _checked && _user == null && _error == null;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        key: const PageStorageKey('discover-community'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        itemCount: events.length + 2,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.header,
                const SizedBox(height: 12),
                if (!signedOut)
                  MiauCategorySelect<int>(
                    selected: _kind?.index ?? -1,
                    options: {
                      -1: 'Todos',
                      for (final kind in MediaKind.values)
                        kind.index: _kindLabel(kind),
                    },
                    icons: {
                      -1: Icons.apps_rounded,
                      for (final kind in MediaKind.values)
                        kind.index: mediaKindIconForFeed(kind),
                    },
                    onChanged: (value) {
                      final kind = value < 0 ? null : MediaKind.values[value];
                      if (kind == _kind) return;
                      setState(() => _kind = kind);
                      unawaited(_load());
                    },
                  ),
                const SizedBox(height: 8),
                if (_busy && events.isEmpty)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Carregando a comunidade',
                  ),
              ],
            );
          }
          if (index <= events.length) {
            final event = events[index - 1];
            return _CommunityCard(
              key: ValueKey(event.feedKey),
              event: event,
              saved: _saved(event.work),
              spoiler: feedReviewNeedsSpoiler(event, widget.library),
              onProfile: _opening ? null : () => _openProfile(event),
              onWork: _opening ? null : () => _openWork(event),
              onReview: _opening || !event.isReview
                  ? null
                  : () => _openReview(event),
            );
          }
          if (signedOut) {
            return _message(
              Icons.groups_outlined,
              'Entre na Conta Miau para ver o que a comunidade está publicando.',
              action: widget.onAccount == null
                  ? null
                  : FilledButton(
                      onPressed: widget.onAccount,
                      child: const Text('Entrar'),
                    ),
            );
          }
          if (_error case final error?) {
            return _message(
              Icons.cloud_off_outlined,
              events.isEmpty ? error : 'Não foi possível atualizar. Mostrando o que já estava aqui.',
              action: OutlinedButton(
                onPressed: _busy ? null : () => _load(force: true),
                child: const Text('Tentar de novo'),
              ),
            );
          }
          if (events.isEmpty) {
            return _busy || page == null
                ? const SizedBox.shrink()
                : _message(
                    Icons.forum_outlined,
                    _kind == null
                        ? 'Ainda não há publicações públicas da comunidade.'
                        : 'Ainda não há publicações públicas em ${_kindLabel(_kind!).toLowerCase()}.',
                  );
          }
          return page?.next == null
              ? const SizedBox(height: 8)
              : TextButton(
                  onPressed: _busy ? null : () => _load(append: true),
                  child: Text(_busy ? 'Carregando…' : 'Carregar mais'),
                );
        },
      ),
    );
  }
}

String _kindLabel(MediaKind kind) => switch (kind) {
  MediaKind.series => 'Séries',
  MediaKind.film => 'Filmes',
  MediaKind.anime => 'Animes',
  MediaKind.game => 'Jogos',
  MediaKind.book => 'Livros',
};

class _CommunityCard extends StatelessWidget {
  const _CommunityCard({
    super.key,
    required this.event,
    required this.saved,
    required this.spoiler,
    required this.onProfile,
    required this.onWork,
    required this.onReview,
  });
  final SocialActivity event;
  final MediaEntry? saved;
  final bool spoiler;
  final VoidCallback? onProfile, onWork, onReview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final action = switch (event.eventType) {
      'post' => event.episode == null ? 'Fez uma publicação' : 'Comentou',
      'review' => 'Escreveu uma resenha',
      'started' => 'Começou',
      'completed' => switch (event.work.kind) {
        MediaKind.film => 'Assistiu',
        MediaKind.book => 'Leu',
        _ => 'Concluiu',
      },
      _ => event.rating == null ? 'Registrou uma emoção' : 'Avaliou',
    };
    final subject = event.episode == null
        ? action
        : '$action · episódio ${event.episode}';
    final date = MaterialLocalizations.of(context)
        .formatCompactDate(event.at.toLocal());
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onProfile,
              child: Row(
                children: [
                  SocialAvatar(
                    index: event.avatar,
                    photoPng: event.photoPng,
                    radius: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '@${event.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text('$subject · $date', style: muted),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onWork,
              child: Row(
                children: [
                  // Only covers this device already knows: no lookup per card.
                  MediaPoster(
                    url: saved?.poster ?? '',
                    kind: event.work.kind,
                    height: 64,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          event.work.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        if (event.rating case final rating?)
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: RatingStars(rating: rating, size: 18),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (event.isReview)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: onReview,
                  child: Text(
                    spoiler
                        ? 'Ler · possível spoiler'
                        : event.eventType == 'post'
                        ? 'Ler publicação'
                        : 'Ler resenha',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'app_failure.dart';
import 'miau_spacing.dart';
import 'shared_catalog_resolver.dart';
import 'catalog_screen.dart';
import 'cloud_backup.dart';
import 'library.dart';
import 'profile_library_status.dart';
import 'social_library.dart';
import 'social_connections.dart';
import 'social_media_client.dart';
import 'social_media_widgets.dart';
import 'social_review_thread.dart';
import 'social_report_button.dart';
import 'social_avatar.dart';
import 'rating_stars.dart';

typedef SocialOpenWork = Future<void> Function(MediaEntry entry);

/// Opens one episode of a work that is already in this device's library.
typedef SocialOpenEpisode = Future<void> Function(
  MediaEntry entry,
  int episode,
);

MediaEntry? savedSharedWork(Iterable<MediaEntry> library, SharedWork work) =>
    work.catalogId.isEmpty
    ? null
    : library
          .where(
            (entry) =>
                entry.kind == work.kind &&
                catalogIdentifiers(entry).contains(work.catalogId),
          )
          .firstOrNull;

String sharedStatus(MediaStatus status) => switch (status) {
  MediaStatus.planned => 'Quero assistir / jogar',
  MediaStatus.active => 'Assistindo / Jogando',
  MediaStatus.completed => 'Concluído / Zerado',
  MediaStatus.paused => 'Pausado',
  MediaStatus.dropped => 'Abandonado',
  MediaStatus.notGame => 'Não é um jogo',
};
String sharedKind(MediaKind kind) => switch (kind) {
  MediaKind.series => 'Séries',
  MediaKind.film => 'Filmes',
  MediaKind.anime => 'Animes',
  MediaKind.game => 'Jogos',
  MediaKind.book => 'Livros',
};

/// Resolve only a verified catalog identity, using the existing local cache.
/// A friend's stored title is never enough to choose a different work.
// Cache only public catalog metadata, not a visitor's library or progress.
// Reuse pending requests as well as recently resolved results.
final _sharedCatalogCache =
    <(MediaKind, String), (DateTime, Future<MediaEntry?>)>{};

Future<MediaEntry?> resolveSharedCatalog(SharedWork work) {
  if (work.catalogId.isEmpty) return Future.value(null);
  final key = (work.kind, work.catalogId);
  final cached = _sharedCatalogCache.remove(key);
  if (cached != null &&
      DateTime.now().difference(cached.$1) < const Duration(minutes: 2)) {
    _sharedCatalogCache[key] = cached;
    return cached.$2;
  }
  final pending = _fetchSharedCatalog(work);
  _sharedCatalogCache[key] = (DateTime.now(), pending);
  while (_sharedCatalogCache.length > 64) {
    _sharedCatalogCache.remove(_sharedCatalogCache.keys.first);
  }
  return pending;
}

Future<MediaEntry?> _fetchSharedCatalog(SharedWork work) async {
  if (work.catalogId.isEmpty) return null;
  final prefs = await SharedPreferences.getInstance();
  final client = ApiCacheClient(http.Client(), prefs);
  try {
    return await SharedCatalogResolver(client).resolve(
      work,
      tmdb: await storage.read(key: 'tmdb') ?? '',
      omdb: await storage.read(key: 'omdb') ?? '',
      rawg: await storage.read(key: 'rawg') ?? '',
    );
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

class SharedWorkTile extends StatefulWidget {
  const SharedWorkTile({super.key, required this.work, required this.onOpen});
  final SharedWork work;
  final Future<void> Function(SharedWork work, MediaEntry? catalog) onOpen;

  @override
  State<SharedWorkTile> createState() => _SharedWorkTileState();
}

class _SharedWorkTileState extends State<SharedWorkTile> {
  late Future<MediaEntry?> _catalog = resolveSharedCatalog(widget.work);
  bool _opening = false;

  @override
  void didUpdateWidget(covariant SharedWorkTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.catalogId != widget.work.catalogId ||
        oldWidget.work.title != widget.work.title) {
      _catalog = resolveSharedCatalog(widget.work);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<MediaEntry?>(
    future: _catalog,
    builder: (context, snapshot) => ListTile(
      leading: MediaPoster(
        url: snapshot.data?.poster ?? '',
        kind: widget.work.kind,
        height: 52,
      ),
      title: Text(widget.work.title),
      subtitle: widget.work.platform != 0
          ? Text(widget.work.platform == 1 ? 'Steam' : 'PlayStation')
          : widget.work.watched == null
          ? null
          : Text(
              widget.work.totalEpisodes != null &&
                      widget.work.totalEpisodes! > 0
                  ? '${widget.work.watched}/${widget.work.totalEpisodes} episódios'
                  : '${widget.work.watched} episódios assistidos',
            ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: _opening
          ? null
          : () async {
              setState(() => _opening = true);
              try {
                await widget.onOpen(widget.work, snapshot.data);
              } finally {
                if (mounted) setState(() => _opening = false);
              }
            },
    ),
  );
}

/// Reauthorize the specific row before opening it. The main library callback
/// then opens the same EntryDialog used by Discover with catalog-only data.
Future<void> openSharedWork(
  BuildContext context,
  SocialLibrary library,
  String owner,
  String user,
  SharedWork work,
  MediaEntry? catalog,
  SocialOpenWork? onOpen, {
  VoidCallback? onAccessLost,
}) async {
  try {
    // Give immediate feedback while the server revalidates shared access.
    final pending = library.work(owner, work.key, expectedUser: user);
    var completed = false;
    Object? failure;
    final authorized = await showDialog<SharedWork>(
      context: context,
      builder: (dialogContext) => FutureBuilder<SharedWork?>(
        future: pending,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.done) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!dialogContext.mounted ||
                  ModalRoute.of(dialogContext)?.isCurrent != true) {
                return;
              }
              completed = true;
              failure = snapshot.error;
              Navigator.of(dialogContext).pop(snapshot.data);
            });
          }
          return WorkDetailsSkeleton(entry: catalog);
        },
      ),
    );
    if (!context.mounted || !completed) return;
    if (failure != null) throw failure!;
    if (authorized == null) {
      onAccessLost?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Obra indisponível ou não compartilhada.'),
        ),
      );
      return;
    }
    final entry = authorized.newEntry(
      catalog:
          catalog != null &&
              catalog.kind == authorized.kind &&
              catalogIdentifiers(catalog).contains(authorized.catalogId)
          ? catalog
          : null,
    );
    if (onOpen != null) {
      await onOpen(entry);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MediaPoster(url: entry.poster, kind: entry.kind, height: 120),
              const SizedBox(height: 12),
              Text(
                entry.synopsis.isEmpty
                    ? 'Detalhes indisponíveis no catálogo.'
                    : entry.synopsis,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  } catch (error) {
    if (context.mounted) {
      onAccessLost?.call();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(AppFailure.describe(error))));
    }
  }
}

class RemoteLibrarySections extends StatelessWidget {
  const RemoteLibrarySections({
    super.key,
    required this.owner,
    required this.user,
    required this.counts,
    this.onOpen,
    this.onReturn,
  });
  final String owner, user;
  final List<SharedWorkCount> counts;
  final SocialOpenWork? onOpen;
  final Future<void> Function()? onReturn;
  int _count(MediaStatus? status, MediaKind kind) => counts
      .where(
        (row) =>
            row.kind == kind &&
            (status == null ? row.favorite : row.status == status),
      )
      .fold(0, (n, row) => n + row.total);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final status in const <MediaStatus?>[
        MediaStatus.active,
        MediaStatus.completed,
        MediaStatus.planned,
        MediaStatus.paused,
        MediaStatus.dropped,
        null,
      ])
        _section(context, status),
    ],
  );

  Widget _section(BuildContext context, MediaStatus? status) {
    final kinds = MediaKind.values;
    return Card(
      child: ExpansionTile(
        key: PageStorageKey('remote-status-${status?.name ?? 'favorites'}'),
        leading: Icon(switch (status) {
          MediaStatus.active => Icons.play_circle_outline,
          MediaStatus.planned => Icons.bookmark_border,
          MediaStatus.completed => Icons.check_circle_outline,
          MediaStatus.paused => Icons.pause_circle_outline,
          MediaStatus.dropped => Icons.cancel_outlined,
          MediaStatus.notGame => Icons.apps_rounded,
          null => Icons.favorite_border,
        }),
        title: Text(profileStatusLabel(status)),
        trailing: Text(
          '${kinds.fold<int>(0, (total, kind) => total + _count(status, kind))}',
        ),
        children: [
          for (final kind in kinds)
            ListTile(
              title: Text(sharedKind(kind)),
              subtitle: Text(
                profileCategoryCount(status, kind, _count(status, kind)),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => SharedWorksPage(
                      owner: owner,
                      user: user,
                      status: status,
                      kind: kind,
                      knownEmpty: _count(status, kind) == 0,
                      onOpen: onOpen,
                    ),
                  ),
                );
                if (context.mounted) await onReturn?.call();
              },
            ),
        ],
      ),
    );
  }
}

class SharedWorksPage extends StatefulWidget {
  const SharedWorksPage({
    super.key,
    required this.owner,
    required this.user,
    required this.status,
    required this.kind,
    this.knownEmpty = false,
    this.onOpen,
  });
  final bool knownEmpty;
  final String owner, user;
  final MediaStatus? status;
  final MediaKind kind;
  final SocialOpenWork? onOpen;

  @override
  State<SharedWorksPage> createState() => _SharedWorksPageState();
}

class _SharedWorksPageState extends State<SharedWorksPage> {
  final _client = http.Client();
  late final _library = SocialLibrary(MiauCloud(_client));
  final _works = <SharedWork>[];
  bool _busy = false, _more = true;
  int _loadedRevision = -1;
  DateTime? _loadedAt;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.knownEmpty) {
      _more = false;
      _loadedRevision = SocialConnections.revision;
      _loadedAt = DateTime.now();
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _client.close();
    super.dispose();
  }

  DateTime? _lastManualRefresh;

  Future<void> _refresh() async {
    if (_busy) return;
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    await _load();
  }

  Future<void> _load({bool append = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final revision = SocialConnections.revision;
      final page = await _library.list(
        widget.owner,
        expectedUser: widget.user,
        kind: widget.kind,
        status: widget.status,
        after: append && _works.isNotEmpty ? _works.last.key : null,
      );
      if (!mounted) return;
      setState(() {
        if (!append) _works.clear();
        _works.addAll(page);
        _more = page.length == SocialLibrary.pageSize;
        _loadedRevision = revision;
        _loadedAt = DateTime.now();
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _works.clear();
          _more = false;
          _error = AppFailure.describe(error);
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
        '${profileCategoryStatus(widget.status, widget.kind) ?? profileStatusLabel(widget.status)} · ${sharedKind(widget.kind)}',
      ),
    ),
    body: RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: _works.length + 1,
        itemBuilder: (context, index) {
          if (index < _works.length) {
            final work = _works[index];
            return SharedWorkTile(
              key: ValueKey(work.key),
              work: work,
              onOpen: (work, catalog) async {
                var accessLost = false;
                await openSharedWork(
                  context,
                  _library,
                  widget.owner,
                  widget.user,
                  work,
                  catalog,
                  widget.onOpen,
                  onAccessLost: () => accessLost = true,
                );
                if (!mounted) return;
                final loadedAt = _loadedAt;
                if (accessLost ||
                    _loadedRevision != SocialConnections.revision ||
                    loadedAt == null ||
                    DateTime.now().difference(loadedAt) >=
                        const Duration(minutes: 2)) {
                  await _load();
                }
              },
            );
          }
          if (_busy) return const LinearProgressIndicator();
          if (_error != null) {
            return Column(
              children: [
                Text(_error!),
                TextButton(
                  onPressed: () => _load(),
                  child: const Text('Tentar novamente'),
                ),
              ],
            );
          }
          if (_works.isEmpty) {
            return const ListTile(title: Text('Nenhuma obra compartilhada.'));
          }
          if (_more) {
            return TextButton(
              onPressed: () => _load(append: true),
              child: const Text('Carregar mais'),
            );
          }
          return const SizedBox.shrink();
        },
      ),
    ),
  );
}

/// Two first pages at most (friends and own), scoped to the current account.
class SocialFeedCache {
  String? _user;
  final _pages = <bool, (DateTime, int, List<SocialActivity>, int)>{};
  final _positions = <bool, (int, double)>{};

  double position(String user, bool own) {
    if (_user != user) {
      clear();
      _user = user;
      return 0;
    }
    final value = _positions[own];
    return value != null && value.$1 == SocialConnections.revision
        ? value.$2
        : 0;
  }

  void savePosition(String user, bool own, double offset) {
    if (_user != user) clear();
    _user = user;
    _positions[own] = (SocialConnections.revision, offset);
  }

  (List<SocialActivity>, int)? read(String user, bool own) {
    if (_user != user) {
      clear();
      _user = user;
      return null;
    }
    final value = _pages[own];
    if (value == null ||
        value.$2 != SocialConnections.revision ||
        DateTime.now().difference(value.$1) >= const Duration(minutes: 2)) {
      _pages.remove(own);
      return null;
    }
    return (List.of(value.$3), value.$4);
  }

  void store(String user, bool own, List<SocialActivity> rows, int count) {
    if (_user != user) clear();
    _user = user;
    _pages[own] = (
      DateTime.now(),
      SocialConnections.revision,
      List.of(rows),
      count,
    );
  }

  /// Push navigation starts at the latest friends activity. Own activity
  /// remains cached; new friends rows still require server authorization.
  void invalidateFriends() {
    _pages.remove(false);
    _positions.remove(false);
  }

  void clear() {
    _user = null;
    _pages.clear();
    _positions.clear();
  }
}

IconData mediaKindIconForFeed(MediaKind kind) => switch (kind) {
  MediaKind.series => Icons.tv_rounded,
  MediaKind.film => Icons.movie_outlined,
  MediaKind.anime => Icons.animation_rounded,
  MediaKind.game => Icons.sports_esports_outlined,
  MediaKind.book => Icons.menu_book_outlined,
};

/// Warns about spoilers, revalidates the text on the server and shows it.
/// Returns false only when the server no longer makes it available.
Future<bool> showFeedReview(
  BuildContext context, {
  required SocialLibrary library,
  required SocialMediaAccess? media,
  required SocialActivity event,
  required String user,
  required Iterable<MediaEntry> works,
  bool own = false,
  bool community = false,
  void Function(SocialActivity review)? onConversation,
}) async {
  if (event.eventType == 'post') return false;
  Future<bool> reveal(String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Atenção: spoilers'),
          content: Text(message),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Revelar'),
            ),
          ],
        ),
      ) ??
      false;
  final warned = !own && feedReviewNeedsSpoiler(event, works);
  if (warned &&
      !await reveal(
        event.spoilerReported ? 'Esta resenha foi relatada como spoiler.' : 'Você ainda não marcou esta obra ou episódio como assistido ou concluído. A resenha pode conter spoilers.',
      )) {
    return true;
  }
  try {
    final review = await library.openFeedReview(
      event,
      expectedUser: user,
      own: own,
      friendsOnly: true,
      community: community,
    );
    if (!context.mounted) return true;
    if (review == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Resenha não está mais disponível.')),
      );
      return false;
    }
    if (!own &&
        !warned &&
        review.spoilerReported &&
        !await reveal('Esta resenha foi relatada como spoiler.')) {
      return true;
    }
    final isPost = review.eventType == 'post';
    final target = isPost
        ? publicationAttachmentTarget(review.id)
        : reviewAttachmentTarget(
            review.owner,
            review.work.kind,
            review.work.catalogId,
            review.episode ?? 0,
          );
    SocialMediaRef? attachment;
    if (media != null && (isPost || review.work.catalogId.isNotEmpty)) {
      try {
        attachment = (await media.presence(user, [target])).single;
      } catch (_) {
        // The text stays available when the media service is not.
      }
    }
    if (!context.mounted) return true;
    final conversation = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(review.work.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '@${review.username}${review.episode == null ? '' : ' · Episódio ${review.episode}'}',
              ),
              const SizedBox(height: 12),
              SelectableText(review.body!),
              if (attachment case final reference?)
                SocialMediaInline(
                  service: media!,
                  user: user,
                  target: target,
                  reference: reference,
                ),
            ],
          ),
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          if (onConversation != null)
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Curtidas e respostas'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
    if (conversation == true && context.mounted) onConversation?.call(review);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(AppFailure.describe(error))));
    }
  }
  return true;
}

class SocialFeedPage extends StatefulWidget {
  const SocialFeedPage({
    super.key,
    required this.user,
    this.onOpen,
    this.cache,
    this.clientFactory,
    this.library = const [],
    this.popup = false,
    this.embedded = false,
    this.hideActivityConversation = false,
    this.mediaAccess,
    this.onOpenEpisode,
  });
  final SocialMediaAccess? mediaAccess;
  final SocialOpenEpisode? onOpenEpisode;
  final SocialFeedCache? cache;
  final http.Client Function()? clientFactory;
  final String user;
  final List<MediaEntry> library;
  final bool popup;
  final bool embedded;
  final bool hideActivityConversation;
  final SocialOpenWork? onOpen;

  @override
  State<SocialFeedPage> createState() => _SocialFeedPageState();
}

class _SocialFeedPageState extends State<SocialFeedPage> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cloud = MiauCloud(_client);
  late final _library = SocialLibrary(_cloud);
  late final SocialMediaAccess? _media =
      widget.mediaAccess ??
      (socialMediaEnabled ? SocialMediaClient(_cloud) : null);
  late final _cache = widget.cache ?? SocialFeedCache();
  final _scroll = ScrollController();
  bool _hasData = false;
  final _events = <SocialActivity>[];
  bool _own = false;
  int _offset = 0;
  bool _busy = false, _more = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(allowCache: true);
  }

  void _rememberPosition() {
    if (_hasData && _scroll.hasClients) {
      _cache.savePosition(widget.user, _own, _scroll.offset);
    }
  }

  @override
  void dispose() {
    _rememberPosition();
    _scroll.dispose();
    _client.close();
    super.dispose();
  }

  DateTime? _lastManualRefresh;

  Future<void> _refresh() async {
    if (_busy) return;
    final now = DateTime.now();
    final last = _lastManualRefresh;
    if (last != null && now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastManualRefresh = now;
    await _load();
  }

  Future<void> _load({bool append = false, bool allowCache = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _cloud.requireAccount(expectedUser: widget.user);
      if (!mounted) return;
      final revision = SocialConnections.revision;
      final own = _own;
      final position = allowCache ? _cache.position(widget.user, own) : 0.0;
      // A new open must recheck server membership; only personal rows are cached.
      final cacheAllowed = own;
      final cached = allowCache && cacheAllowed && !append
          ? _cache.read(widget.user, own)
          : null;
      final rows =
          cached?.$1 ??
          await _library.combinedFeed(
            expectedUser: widget.user,
            offset: append ? _offset : 0,
            own: own,
            friendsOnly: true,
          );
      await _cloud.requireAccount(expectedUser: widget.user);
      if (revision != SocialConnections.revision) {
        throw const CloudFailure(
          'As conexões mudaram. Atualize as atividades.',
        );
      }
      if (!mounted) return;
      if (cacheAllowed && !append && cached == null) {
        if (own || rows.every((row) => row.body == null)) {
          _cache.store(widget.user, own, rows, rows.length);
        } else {
          // Never retain another person's full review in the popup cache.
          _cache.clear();
        }
      }
      setState(() {
        _hasData = true;
        if (!append) {
          _events.clear();
          _offset = 0;
        }
        _offset += rows.length;
        _more = rows.length == SocialLibrary.pageSize;
        for (final row in rows) {
          if (row.eventType != 'post' &&
              !_events.any((e) => e.feedKey == row.feedKey)) {
            _events.add(row);
          }
        }
      });
      if (allowCache && position > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _own != own || !_scroll.hasClients) return;
          _scroll.jumpTo(
            position.clamp(0.0, _scroll.position.maxScrollExtent).toDouble(),
          );
        });
      }
    } catch (error) {
      _cache.clear();
      if (mounted) {
        setState(() {
          _events.clear();
          _hasData = false;
          _more = false;
          _error = AppFailure.describe(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openReview(SocialActivity event) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final available = await showFeedReview(
        context,
        library: _library,
        media: _media,
        event: event,
        user: widget.user,
        works: widget.library,
        own: _own,
      );
      if (!available && mounted) {
        _cache.clear();
        setState(() => _events.remove(event));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: !widget.popup && !widget.embedded,
      leading: widget.popup
          ? IconButton(
              tooltip: 'Fechar atividades',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.of(context).pop(),
            )
          : null,
      titleSpacing: widget.popup ? 4 : null,
      toolbarHeight: widget.popup
          ? (MediaQuery.textScalerOf(context).scale(18) * 2.6)
                .clamp(56.0, 180.0)
                .toDouble()
          : null,
      title:
          (widget.popup || widget.embedded) &&
              MediaQuery.textScalerOf(context).scale(18) <= 24
          ? FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                _own ? 'Minhas atividades' : 'Atividade dos amigos',
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 1,
              ),
            )
          : Text(
              _own ? 'Minhas atividades' : 'Atividade dos amigos',
              maxLines: 2,
            ),
      actions: [
        IconButton(
          tooltip: _own ? 'Atividades dos amigos' : 'Minhas atividades',
          onPressed: _busy
              ? null
              : () {
                  _rememberPosition();
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                  setState(() {
                    _own = !_own;
                    _hasData = false;
                    _events.clear();
                    _offset = 0;
                  });
                  _load(allowCache: true);
                },
          icon: Icon(_own ? Icons.people_outline : Icons.person_outline),
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        controller: _scroll,
        padding: const EdgeInsets.all(12),
        itemCount: _events.length + 1,
        itemBuilder: (context, index) {
          if (index == _events.length) {
            if (_busy && !_hasData) return const LinearProgressIndicator();
            if (_error != null) {
              return Column(
                children: [
                  Text(_error!),
                  TextButton(
                    onPressed: () => _load(),
                    child: const Text('Tentar novamente'),
                  ),
                ],
              );
            }
            if (_events.isEmpty && !_more) {
              return const ListTile(title: Text('Nenhuma atividade recente.'));
            }
            if (_more) {
              return TextButton(
                onPressed: _busy ? null : () => _load(append: true),
                child: const Text('Carregar mais'),
              );
            }
            return const SizedBox.shrink();
          }
          final event = _events[index];
          if (event.isReview) {
            final note = [
              if (!_own && feedReviewNeedsSpoiler(event, widget.library))
                'Resenha · possível spoiler',
              if (!event.dateKnown) 'Data não registrada',
            ].join(' · ');
            return Card(
              key: ValueKey(event.feedKey),
              child: ListTile(
                leading: SocialAvatar(
                  index: event.avatar,
                  photoPng: event.photoPng,
                ),
                title: Text('@${event.username} ${event.publishedLabel}'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (note.isNotEmpty) Text(note),
                    if (event.rating != null)
                      RatingStars(rating: event.rating!, size: 18),
                  ],
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _busy ? null : () => _openReview(event),
              ),
            );
          }
          final key = event.feedKey;
          return Card(
            key: ValueKey(key),
            child: Column(
              children: [
                ListTile(
                  leading: SocialAvatar(
                    index: event.avatar,
                    photoPng: event.photoPng,
                  ),
                  title: Text('@${event.username}'),
                  subtitle: Text(event.activityLabel),
                  trailing: _own && !event.isRating
                      ? IconButton(
                          tooltip: 'Remover atividade',
                          icon: const Icon(Icons.visibility_off_outlined),
                          onPressed: _busy
                              ? null
                              : () async {
                                  setState(() => _busy = true);
                                  try {
                                    await _library.hideActivity(
                                      event,
                                      expectedUser: widget.user,
                                    );
                                    if (mounted) {
                                      _cache.clear();
                                      setState(() {
                                        _events.remove(event);
                                        if (_offset > 0) _offset--;
                                      });
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                AppFailure.describe(error),
                                              ),
                                            ),
                                          );
                                    }
                                  } finally {
                                    if (mounted) setState(() => _busy = false);
                                  }
                                },
                        )
                      // In the header it costs no height of its own.
                      : !_own && event.id.isNotEmpty
                      ? SocialReportButton(
                          key: ValueKey('report-$key'),
                          user: widget.user,
                          target: event.id,
                          scope: event.isRating ? 0 : 3,
                        )
                      : null,
                ),
                if (event.rating != null)
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 16,
                      right: 16,
                      bottom: 4,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: RatingStars(rating: event.rating!, size: 20),
                    ),
                  ),
                ListTile(
                  dense: true,
                  leading: Icon(mediaKindIconForFeed(event.work.kind)),
                  title: Text(event.work.title),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _busy
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          try {
                            if (!_own &&
                                !await _library.friendEventVisible(
                                  event,
                                  expectedUser: widget.user,
                                )) {
                              if (mounted) {
                                setState(() => _events.remove(event));
                              }
                              return;
                            }
                            final openEpisode = widget.onOpenEpisode;
                            final saved = savedSharedWork(
                              widget.library,
                              event.work,
                            );
                            if (event.episode case final episode?
                                when openEpisode != null &&
                                    saved != null &&
                                    saved.episodic) {
                              if (mounted) await openEpisode(saved, episode);
                              return;
                            }
                            final catalog = await resolveSharedCatalog(
                              event.work,
                            );
                            if (!context.mounted) return;
                            await openSharedWork(
                              context,
                              _library,
                              event.owner,
                              widget.user,
                              event.work,
                              catalog,
                              widget.onOpen,
                              onAccessLost: () {
                                _cache.clear();
                                if (mounted) {
                                  setState(() => _events.remove(event));
                                }
                              },
                            );
                          } catch (error) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(AppFailure.describe(error)),
                                ),
                              );
                            }
                          } finally {
                            if (mounted) setState(() => _busy = false);
                          }
                        },
                ),
                if (!widget.hideActivityConversation &&
                    !event.isRating &&
                    event.id.isNotEmpty)
                  TextButton.icon(
                    icon: const Icon(Icons.favorite_border_rounded, size: 18),
                    label: const Text('Curtidas e respostas'),
                    onPressed: _busy
                        ? null
                        : () async {
                            await showDialog<void>(
                              context: context,
                              builder: (_) => SocialReviewThreadDialog.activity(
                                event: event,
                                user: widget.user,
                              ),
                            );
                            // Revalidate visibility on return, without clearing the feed.
                            _cache.clear();
                            if (mounted) await _load();
                          },
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

extension on SocialActivity {
  String get publishedLabel => switch ((eventType == 'post', episode)) {
    (true, null) => 'fez uma publicação em ${work.title}',
    (true, final number?) => 'comentou o episódio $number de ${work.title}',
    (false, null) => 'publicou uma resenha em ${work.title}',
    (false, final number?) =>
      'publicou uma resenha do episódio $number de ${work.title}',
  };

  /// The work is named right below, so only the action is said here.
  String get activityLabel {
    if (isRating) {
      return switch ((rating == null, episode)) {
        (true, null) => 'Registrou uma emoção',
        (true, final number?) => 'Registrou uma emoção no episódio $number',
        (false, null) => 'Avaliou',
        (false, final number?) => 'Avaliou o episódio $number',
      };
    }
    if (bookProgressUpdate) return 'Atualizou a leitura';
    if (episode != null) return 'Assistiu ao episódio $episode';
    return switch ((work.status, work.kind)) {
      (MediaStatus.planned, MediaKind.game) => 'Quer jogar',
      (MediaStatus.planned, MediaKind.book) => 'Quer ler',
      (MediaStatus.planned, _) => 'Quer assistir',
      (MediaStatus.active, MediaKind.game) => 'Está jogando',
      (MediaStatus.active, MediaKind.book) => 'Está lendo',
      (MediaStatus.active, _) => 'Está assistindo',
      (MediaStatus.completed, MediaKind.film) => 'Assistiu',
      (MediaStatus.completed, MediaKind.book) => 'Leu',
      (MediaStatus.completed, _) => 'Concluiu',
      (MediaStatus.paused, _) => 'Pausou',
      (MediaStatus.dropped, _) => 'Abandonou',
      (MediaStatus.notGame, _) => sharedStatus(work.status),
    };
  }
}

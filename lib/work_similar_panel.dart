// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'catalog_screen.dart'
    show DiscoverPosterCard, discoverCardSpacing, storage;
import 'library.dart';

/// Exact overlap of existing genre metadata, not a claim about TMDB's own
/// recommendation algorithm. No additional lookup or inferred genre.
List<String> sharedSimilarGenres(MediaEntry source, MediaEntry candidate) {
  final known = {
    for (final genre in source.genres)
      if (genre.trim().isNotEmpty) genre.trim().toLowerCase(),
  };
  final seen = <String>{};
  return [
    for (final genre in candidate.genres)
      if (known.contains(genre.trim().toLowerCase()) &&
          seen.add(genre.trim().toLowerCase()))
        genre.trim(),
  ];
}

/// A collapsed, lazy drawer. The existing catalog cache and quota rules apply.
class WorkSimilarPanel extends StatefulWidget {
  const WorkSimilarPanel({
    super.key,
    required this.entry,
    this.onOpenWork,
    this.loadSimilar,
  });

  final MediaEntry entry;
  final Future<void> Function(MediaEntry)? onOpenWork;
  final Future<List<MediaEntry>> Function(MediaEntry)? loadSimilar;

  @override
  State<WorkSimilarPanel> createState() => _WorkSimilarPanelState();
}

class _WorkSimilarPanelState extends State<WorkSimilarPanel> {
  bool _expanded = false;
  final _headerKey = GlobalKey();
  int _scrollTicket = 0;
  Future<List<MediaEntry>>? _pending;
  ApiCacheClient? _client;
  int _generation = 0;
  bool _opening = false;

  @override
  void didUpdateWidget(covariant WorkSimilarPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        similarTmdbIdentity(oldWidget.entry) !=
            similarTmdbIdentity(widget.entry)) {
      _generation++;
      _scrollTicket++;
      _client?.close();
      _client = null;
      _pending = null;
      _expanded = false;
      _opening = false;
    }
  }

  Future<List<MediaEntry>> _startLoad() {
    final entry = widget.entry;
    final future = _load(entry, ++_generation);
    // A failure may arrive before FutureBuilder subscribes.
    unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    return future;
  }

  Future<List<MediaEntry>> _load(MediaEntry entry, int ticket) async {
    final override = widget.loadSimilar;
    if (override != null) {
      return similarWorkCandidates(entry, await override(entry));
    }
    final prefs = await SharedPreferences.getInstance();
    final key = await storage.read(key: 'tmdb') ?? '';
    if (!mounted || ticket != _generation) return const [];
    _client?.close();
    final transport = ApiCacheClient(
      http.Client(),
      prefs,
      isCancelled: () => !mounted || ticket != _generation,
      allowSharedFallback: false,
    );
    _client = transport;
    try {
      return await Catalog(transport).similarWorks(entry, tmdb: key);
    } finally {
      if (identical(_client, transport)) {
        _client = null;
        transport.close();
      }
    }
  }

  void _toggle() {
    final ticket = ++_scrollTicket;
    setState(() {
      _expanded = !_expanded;
      if (_expanded) _pending ??= _startLoad();
    });
    // Like the cast drawer, reveal the section in the enclosing work page.
    // Keep its list inline: no second, competing vertical scroll view and
    // no horizontal movement in an ancestor.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ticket != _scrollTicket) return;
      final target = _headerKey.currentContext;
      if (target == null) return;
      final scrollable = Scrollable.maybeOf(target);
      final render = target.findRenderObject();
      if (scrollable == null ||
          scrollable.position.axis != Axis.vertical ||
          render == null ||
          !render.attached) {
        return;
      }
      unawaited(
        scrollable.position.ensureVisible(
          render,
          alignment: _expanded ? 0.0 : 0.85,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  Future<void> _open(MediaEntry result) async {
    final onOpen = widget.onOpenWork;
    if (!_expanded || _opening || onOpen == null) return;
    final ticket = _generation;
    setState(() => _opening = true);
    try {
      await onOpen(result);
    } finally {
      if (mounted && ticket == _generation) {
        setState(() => _opening = false);
      }
    }
  }

  Future<void> _showSimilarityReason(MediaEntry candidate) async {
    if (!_expanded || _opening) return;
    final common = sharedSimilarGenres(widget.entry, candidate);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Por que é similar?'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              candidate.title,
              style: Theme.of(dialogContext).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'O TMDB sugere esta obra como similar, mas não informa '
              'o motivo específico.',
            ),
            if (common.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Gêneros em comum: ${common.join(', ')}.'),
              const Text(
                'São gêneros informados nas duas obras; não confirmam '
                'o motivo da sugestão.',
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Widget _reason(MediaEntry candidate, double width, ThemeData theme) {
    final common = sharedSimilarGenres(widget.entry, candidate);
    final summary = 'Em comum: ${common.join(', ')}';
    final style =
        theme.textTheme.bodySmall ?? DefaultTextStyle.of(context).style;
    final painter = TextPainter(
      text: TextSpan(text: summary, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: width);
    final lineHeight = painter.preferredLineHeight.ceilToDouble() + 1;
    final overflow = painter.didExceedMaxLines;
    painter.dispose();
    final showMore = common.isEmpty || overflow;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: SizedBox(
        height: lineHeight * 2,
        child: showMore
            ? InkWell(
                key: ValueKey('similar-reason:${candidate.id}'),
                onTap: _opening ? null : () => _showSimilarityReason(candidate),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: lineHeight,
                      child: common.isEmpty
                          ? null
                          : Text(
                              summary,
                              style: style,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                    ),
                    SizedBox(
                      height: lineHeight,
                      child: Text(
                        'Ver mais',
                        style: style.copyWith(
                          color: theme.colorScheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              )
            : Text(
                summary,
                style: style,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
      ),
    );
  }

  Widget _cover(MediaEntry candidate, double width, ThemeData theme) {
    return SizedBox(
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: IgnorePointer(
              ignoring: _opening || widget.onOpenWork == null,
              child: Tooltip(
                message: candidate.releaseYear.isEmpty
                    ? candidate.title
                    : '${candidate.title} · ${candidate.releaseYear}',
                child: DiscoverPosterCard(
                  key: ValueKey('similar-work:${candidate.id}'),
                  entry: candidate,
                  onTap: () => _open(candidate),
                ),
              ),
            ),
          ),
          // Two lines of the same height, including a possible "Ver mais".
          _reason(candidate, width, theme),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _scrollTicket++;
    _generation++;
    _client?.close();
    _client = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (similarTmdbIdentity(widget.entry) == null) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        // The header's action must receive a finite width. With a Row the
        // non-flex TextButton.icon could grow beyond a narrow, scaled dialog.
        Wrap(
          key: _headerKey,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              'Obras similares',
              style: theme.textTheme.titleMedium,
            ),
            TextButton(
              onPressed: _toggle,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _expanded ? 'Ocultar similares' : 'Ver similares',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_expanded)
          FutureBuilder<List<MediaEntry>>(
            future: _pending,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(
                      semanticsLabel: 'Carregando obras similares',
                    ),
                  ),
                );
              }
              if (snapshot.hasError) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Não foi possível carregar obras similares.'),
                    if (snapshot.error case final CatalogException error)
                      Text(error.message, style: theme.textTheme.bodySmall),
                    TextButton.icon(
                      onPressed: () {
                        setState(() {
                          _pending = _startLoad();
                        });
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Tentar novamente'),
                    ),
                  ],
                );
              }
              final candidates = snapshot.data ?? const <MediaEntry>[];
              if (candidates.isEmpty) {
                return const Text('Nenhuma obra similar disponível no TMDB.');
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Sugestões do TMDB; podem não ser equivalentes à obra. '
                    'Gêneros em comum quando informados nas duas obras.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: discoverCardSpacing),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final available = constraints.maxWidth;
                      final largeText =
                          MediaQuery.textScalerOf(context).scale(14) > 21;
                      // The same portrait covers and spacing as Discover.
                      // Narrow dialogs and large text need fewer columns.
                      final columns = available < 180
                          ? 1
                          : available < 270 || (largeText && available < 400)
                          ? 2
                          : available >= 600
                          ? (available / 176).ceil()
                          : 3;
                      final width =
                          ((available - (columns - 1) * discoverCardSpacing) /
                                  columns)
                              .floorToDouble();
                      return Wrap(
                        spacing: discoverCardSpacing,
                        runSpacing: discoverCardSpacing,
                        children: [
                          for (final candidate in candidates)
                            _cover(candidate, width, theme),
                        ],
                      );
                    },
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}

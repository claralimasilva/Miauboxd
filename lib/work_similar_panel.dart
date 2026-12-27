// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'catalog.dart';
import 'catalog_screen.dart' show MediaPoster, storage;
import 'library.dart';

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
    setState(() {
      _expanded = !_expanded;
      if (_expanded) _pending ??= _startLoad();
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

  @override
  void dispose() {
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
        Row(
          children: [
            Expanded(
              child: Text(
                'Obras similares',
                style: theme.textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: _toggle,
              icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
              label: Text(_expanded ? 'Ocultar similares' : 'Ver similares'),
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
                    'Sugestões do TMDB; podem não ser equivalentes à obra.',
                    style: theme.textTheme.bodySmall,
                  ),
                  for (final candidate in candidates)
                    ListTile(
                      key: ValueKey('similar-work:${candidate.id}'),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: MediaPoster(
                        url: candidate.poster,
                        kind: candidate.kind,
                        height: 56,
                      ),
                      title: Text(candidate.title),
                      subtitle: candidate.releaseYear.isEmpty
                          ? null
                          : Text(candidate.releaseYear),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      enabled: !_opening && widget.onOpenWork != null,
                      onTap: () => _open(candidate),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

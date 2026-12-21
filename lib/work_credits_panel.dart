// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'api_cache.dart';
import 'artist_catalog.dart';
import 'artist_collection_plan.dart';
import 'artist_feature_cache.dart';
import 'artist_statistics.dart';
import 'artist_page.dart';
import 'artist_favorite_widgets.dart';
import 'catalog_screen.dart' show storage;
import 'library.dart';
import 'loading_skeleton.dart';

/// The credits section never consumes catalog quota just by opening a work.
/// Its data is retained while the dialog is mounted, and the HTTP cache is
/// shared with the rest of the public catalog.
class WorkCreditsPanel extends StatefulWidget {
  const WorkCreditsPanel({
    super.key,
    required this.entry,
    this.loadCredits,
    this.onFavoriteChanged,
    this.onOpenWork,
    this.onAddToCollection,
  });
  final MediaEntry entry;
  final VoidCallback? onFavoriteChanged;
  final Future<void> Function(MediaEntry)? onOpenWork;
  final ArtistCollectionSave? onAddToCollection;
  final Future<List<ArtistCredit>> Function(MediaEntry)? loadCredits;

  @override
  State<WorkCreditsPanel> createState() => _WorkCreditsPanelState();
}

class _WorkCreditsPanelState extends State<WorkCreditsPanel> {
  bool expanded = false;
  final _headerKey = GlobalKey();
  int _scrollTicket = 0;
  Future<List<ArtistCredit>>? pending;
  ApiCacheClient? client;
  int generation = 0;

  @override
  void didUpdateWidget(covariant WorkCreditsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        oldWidget.entry.kind != widget.entry.kind ||
        oldWidget.entry.externalIds.join('|') !=
            widget.entry.externalIds.join('|')) {
      generation++;
      client?.close();
      client = null;
      pending = null;
      if (expanded) pending = startLoad();
    }
  }

  Future<List<ArtistCredit>> startLoad() {
    final future = load();
    // A fast failure can arrive before FutureBuilder subscribes on the next frame.
    unawaited(future.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    return future;
  }

  Future<List<ArtistCredit>> load() async {
    final entry = widget.entry;
    final ticket = ++generation;
    final override = widget.loadCredits;
    if (override != null) return override(entry);
    final prefs = await SharedPreferences.getInstance();
    final key = await storage.read(key: 'tmdb') ?? '';
    if (!mounted || ticket != generation) return const [];
    client?.close();
    final transport = ApiCacheClient(
      http.Client(),
      prefs,
      isCancelled: () => !mounted || ticket != generation,
    );
    client = transport;
    final credits = await ArtistCatalog(transport).credits(entry, tmdb: key);
    if (mounted && ticket == generation) {
      ArtistFeatureCache.remember(entry, credits.map((credit) => credit.id));
      unawaited(ArtistCreditIndex.remember(prefs, [(entry, credits)]));
    }
    return credits;
  }

  void _toggleExpanded() {
    final ticket = ++_scrollTicket;
    setState(() {
      expanded = !expanded;
      if (expanded) pending ??= startLoad();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ticket != _scrollTicket) return;
      final target = _headerKey.currentContext;
      if (target == null || Scrollable.maybeOf(target) == null) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: expanded ? 0.0 : 0.85,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  @override
  void dispose() {
    _scrollTicket++;
    generation++;
    client?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final height = 112 + 66 * scale.clamp(1.0, 3.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Row(
          key: _headerKey,
          children: [
            Expanded(child: Text('Elenco', style: theme.textTheme.titleMedium)),
            TextButton.icon(
              onPressed: _toggleExpanded,
              icon: Icon(expanded ? Icons.expand_less : Icons.expand_more),
              label: Text(expanded ? 'Ocultar' : 'Ver elenco'),
            ),
          ],
        ),
        if (expanded)
          FutureBuilder<List<ArtistCredit>>(
            future: pending,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Semantics(
                  label: 'Carregando elenco',
                  child: const Row(
                    children: [
                      SkeletonBlock(width: 82, height: 136, radius: 14),
                      SizedBox(width: 8),
                      SkeletonBlock(width: 82, height: 136, radius: 14),
                      SizedBox(width: 8),
                      Expanded(child: SkeletonBlock(height: 136, radius: 14)),
                    ],
                  ),
                );
              }
              if (snapshot.hasError) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Não foi possível carregar o elenco.'),
                    TextButton.icon(
                      onPressed: () {
                        final next = startLoad();
                        setState(() {
                          pending = next;
                        });
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Tentar novamente'),
                    ),
                  ],
                );
              }
              final credits = snapshot.data ?? const <ArtistCredit>[];
              if (credits.isEmpty) {
                return const Text('Nenhum crédito disponível para esta obra.');
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final role in ArtistRole.values)
                    if (credits.any((credit) => credit.role == role)) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 6),
                        child: Text(switch (role) {
                          ArtistRole.actor => 'Atores',
                          ArtistRole.voiceActor => 'Dubladores',
                          ArtistRole.director => 'Direção',
                        }, style: theme.textTheme.labelLarge),
                      ),
                      _ArtistCreditRow(
                        credits: credits
                            .where((credit) => credit.role == role)
                            .toList(),
                        height: height.toDouble(),
                        onFavoriteChanged: widget.onFavoriteChanged,
                        onOpenWork: widget.onOpenWork,
                        onAddToCollection: widget.onAddToCollection,
                      ),
                    ],
                  if (widget.entry.kind == MediaKind.anime)
                    Text(
                      'Idiomas e elenco conforme a disponibilidade da fonte.',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ArtistCreditRow extends StatelessWidget {
  const _ArtistCreditRow({
    required this.credits,
    required this.height,
    this.onFavoriteChanged,
    this.onOpenWork,
    this.onAddToCollection,
  });
  final List<ArtistCredit> credits;
  final double height;
  final VoidCallback? onFavoriteChanged;
  final Future<void> Function(MediaEntry)? onOpenWork;
  final ArtistCollectionSave? onAddToCollection;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = 100.0 * scale.clamp(1.0, 2.0);
    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: credits.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) => SizedBox(
          width: width.toDouble(),
          child: ArtistCreditCard(
            credit: credits[index],
            favoriteControl: ArtistFavoriteButton(
              credit: credits[index],
              onChanged: onFavoriteChanged,
            ),
            onOpen: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ArtistPage(
                  artist: credits[index],
                  onFavoriteChanged: onFavoriteChanged,
                  onOpenWork: onOpenWork,
                  onAddToCollection: onAddToCollection,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ArtistCreditCard extends StatelessWidget {
  const ArtistCreditCard({
    super.key,
    required this.credit,
    this.onOpen,
    this.onFavorite,
    this.favorite = false,
    this.favoriteControl,
  });
  final ArtistCredit credit;
  final VoidCallback? onOpen, onFavorite;
  final bool favorite;
  final Widget? favoriteControl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final placeholder = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.person_outline_rounded, size: 32)),
    );
    final detail = credit.character.isEmpty
        ? artistRoleLabel(credit.role)
        : credit.language.isEmpty
        ? credit.character
        : '${credit.character} · ${credit.language}';
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                children: [
                  SizedBox(
                    height: 90,
                    width: double.infinity,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: credit.photo.isEmpty
                          ? placeholder
                          : CachedNetworkImage(
                              imageUrl: credit.photo,
                              fit: BoxFit.cover,
                              memCacheWidth: 185,
                              placeholder: (_, _) => placeholder,
                              errorWidget: (_, _, _) => placeholder,
                            ),
                    ),
                  ),
                  if (favoriteControl != null)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Material(
                        color: colors.surface,
                        shape: const CircleBorder(),
                        child: favoriteControl!,
                      ),
                    )
                  else if (onFavorite != null)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IconButton.filledTonal(
                        tooltip: favorite
                            ? 'Remover artista dos favoritos'
                            : 'Favoritar artista',
                        onPressed: onFavorite,
                        icon: Icon(
                          favorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                credit.name,
                style: theme.textTheme.labelLarge,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              Expanded(
                child: Text(
                  detail,
                  style: theme.textTheme.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

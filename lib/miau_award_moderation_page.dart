import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'library.dart';
import 'miau_award_service.dart';
import 'miau_awards.dart';
import 'miau_spacing.dart';

String _normalizeWorkTitle(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

IconData _awardKindIcon(MediaKind kind) => switch (kind) {
  MediaKind.film => Icons.movie_outlined,
  MediaKind.series => Icons.tv_outlined,
  MediaKind.anime => Icons.auto_awesome_outlined,
  MediaKind.game => Icons.sports_esports_outlined,
  MediaKind.book => Icons.menu_book_outlined,
};

/// Admin-only drawer rendered only after server-side confirmation (`isAdmin`).
class AwardModerationDrawer extends StatefulWidget {
  const AwardModerationDrawer({
    super.key,
    required this.service,
    this.year,
    this.onChanged,
  });

  final MiauAwardService service;
  final int? year;
  final VoidCallback? onChanged;

  @override
  State<AwardModerationDrawer> createState() => _AwardModerationDrawerState();
}

class _AwardModerationDrawerState extends State<AwardModerationDrawer> {
  final ScrollController _scrollController = ScrollController();
  AwardModerationQueue? queue;
  bool loading = false;
  bool acting = false;
  String? error;
  String? feedback;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _showFeedback(String message) {
    setState(() => feedback = message);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> load() async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.service.pendingSuggestions(year: widget.year);
      if (mounted) setState(() => queue = result);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível carregar as indicações pendentes. Tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  List<AwardExistingWork> _sameKindWorks(AwardPendingSuggestion item) {
    final works = queue?.existingWorks ?? const <AwardExistingWork>[];
    return works.where((w) => w.kind == item.category.kind).toList();
  }

  AwardExistingWork? _suggestedDuplicate(AwardPendingSuggestion item) {
    if (item.matchedWorkId != null) {
      for (final work in _sameKindWorks(item)) {
        if (work.workId == item.matchedWorkId) return work;
      }
    }
    final normalized = _normalizeWorkTitle(item.title);
    if (normalized.isEmpty) return null;
    for (final work in _sameKindWorks(item)) {
      if (_normalizeWorkTitle(work.title) == normalized) return work;
    }
    return null;
  }

  Future<void> _approve(AwardPendingSuggestion item) async {
    final currentQueue = queue;
    if (acting || currentQueue == null || !currentQueue.canApproveItem(item)) {
      return;
    }
    final candidates = _sameKindWorks(item);
    final suggested = _suggestedDuplicate(item);
    final request = await showDialog<_ApprovalDraft>(
      context: context,
      builder: (_) => _ApproveSuggestionDialog(
        item: item,
        editionYear: currentQueue.year,
        candidates: candidates,
        initialWorkId: item.matchedWorkId ?? suggested?.workId,
      ),
    );
    if (!mounted || request == null || acting) return;
    setState(() {
      acting = true;
      feedback = null;
      error = null;
    });
    try {
      final outcome = await widget.service.moderateSuggestion(
        year: item.year,
        category: item.category,
        catalogId: item.catalogId,
        decision: 'approved',
        title: request.workId == null ? request.title : null,
        releaseYear: request.workId == null ? request.releaseYear : null,
        posterUrl: request.posterUrl,
        workId: request.workId,
      );
      if (!mounted) return;
      _showFeedback(
        outcome.deduplicated
            ? 'Indicação aprovada e vinculada à obra existente.'
            : (currentQueue.published
                  ? 'Livro aprovado na fila do suplemento.'
                  : 'Indicação aprovada e adicionada à cédula.'),
      );
      widget.onChanged?.call();
      await load();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível aprovar a indicação. Confira os dados e o estado da edição.',
        );
      }
    } finally {
      if (mounted) setState(() => acting = false);
    }
  }

  Future<void> _linkAlias(AwardPendingSuggestion item) async {
    final currentQueue = queue;
    if (acting || currentQueue == null) return;
    final approvedInCategory = currentQueue.approvedWorksForCategory(
      item.category,
    );
    if (approvedInCategory.isEmpty) return;
    final suggested = _suggestedDuplicate(item);
    final initialId =
        approvedInCategory.any((w) => w.workId == item.matchedWorkId)
        ? item.matchedWorkId
        : (suggested != null &&
                  approvedInCategory.any((w) => w.workId == suggested.workId)
              ? suggested.workId
              : approvedInCategory.first.workId);
    final chosenWorkId = await showDialog<String>(
      context: context,
      builder: (_) => _LinkAliasDialog(
        item: item,
        approvedNominees: approvedInCategory,
        initialWorkId: initialId!,
      ),
    );
    if (!mounted || chosenWorkId == null || acting) return;
    setState(() {
      acting = true;
      feedback = null;
      error = null;
    });
    try {
      await widget.service.moderateSuggestion(
        year: item.year,
        category: item.category,
        catalogId: item.catalogId,
        decision: 'link_alias',
        workId: chosenWorkId,
      );
      if (!mounted) return;
      _showFeedback(
        'Alias vinculado à obra já aprovada, sem alterar a cédula nem os votos.',
      );
      widget.onChanged?.call();
      await load();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível vincular o alias. Confirme se a obra já está aprovada nesta categoria.',
        );
      }
    } finally {
      if (mounted) setState(() => acting = false);
    }
  }

  Future<void> _startBooksSupplement() async {
    final currentQueue = queue;
    if (acting ||
        currentQueue == null ||
        !currentQueue.canStartBooksSupplement) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Iniciar suplemento de livros ${currentQueue.year}?'),
        content: const Text(
          'A cédula já aberta das 8 categorias e todos os votos continuam congelados. '
          'Será aberta apenas a coleta e aprovação de Melhor Livro e Pior Livro até haver pelo menos 2 livros aprovados em cada.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Iniciar coleta'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || acting) return;
    setState(() {
      acting = true;
      feedback = null;
      error = null;
    });
    try {
      await widget.service.startBooksSupplement(currentQueue.year);
      if (!mounted) return;
      _showFeedback(
        'Coleta do suplemento de livros iniciada. Aprove ao menos 2 livros em Melhor Livro e 2 em Pior Livro antes de abrir a votação.',
      );
      widget.onChanged?.call();
      await load();
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              error = 'Não foi possível iniciar o suplemento de livros agora.',
        );
      }
    } finally {
      if (mounted) setState(() => acting = false);
    }
  }

  Future<void> _openBooksSupplement() async {
    final currentQueue = queue;
    if (acting ||
        currentQueue == null ||
        !currentQueue.canOpenBooksSupplement) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Abrir votação de livros ${currentQueue.year}?'),
        content: Text(
          'Melhor Livro (${currentQueue.bestBookApprovedCount} aprovados) e '
          'Pior Livro (${currentQueue.worstBookApprovedCount} aprovados) entrarão em votação e ficarão congelados. '
          'Os indicados e votos existentes das demais categorias permanecem intactos.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Abrir votação de livros'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || acting) return;
    setState(() {
      acting = true;
      feedback = null;
      error = null;
    });
    try {
      await widget.service.openBooksSupplement(currentQueue.year);
      if (!mounted) return;
      _showFeedback(
        'Suplemento de Melhor Livro e Pior Livro aberto para votação.',
      );
      widget.onChanged?.call();
      await load();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível abrir o suplemento. Verifique se há ao menos 2 livros aprovados em cada categoria.',
        );
      }
    } finally {
      if (mounted) setState(() => acting = false);
    }
  }

  Future<void> _reject(AwardPendingSuggestion item) async {
    final currentQueue = queue;
    if (acting || currentQueue == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(
          currentQueue.published
              ? 'Rejeitar ou arquivar indicação?'
              : 'Rejeitar indicação?',
        ),
        content: Text(
          '${item.displayTitle} em ${item.category.label} (${item.catalogId}) não entrará na cédula. '
          'Indicados já aprovados e votos não serão alterados.',
        ),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirmar rejeição'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || acting) return;
    setState(() {
      acting = true;
      feedback = null;
      error = null;
    });
    try {
      await widget.service.moderateSuggestion(
        year: item.year,
        category: item.category,
        catalogId: item.catalogId,
        decision: 'rejected',
      );
      if (!mounted) return;
      _showFeedback(
        currentQueue.published
            ? 'Indicação arquivada/rejeitada sem alterar a cédula.'
            : 'Indicação rejeitada.',
      );
      await load();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível rejeitar a indicação. Confira o estado da edição.',
        );
      }
    } finally {
      if (mounted) setState(() => acting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final width = math.min(MediaQuery.sizeOf(context).width * 0.92, 460.0);
    final currentQueue = queue;
    return Drawer(
      width: width,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Indicações pendentes',
                          style: theme.textTheme.titleLarge,
                        ),
                        if (currentQueue != null)
                          Text(
                            'Edição ${currentQueue.year}',
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Atualizar fila',
                    onPressed: loading || acting ? null : load,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  const SizedBox(width: MiauSpacing.buttonGap),
                  IconButton(
                    tooltip: 'Fechar gaveta',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (loading || acting) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.all(16),
                children: [
                  if (feedback != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Card(
                        color: theme.colorScheme.secondaryContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            feedback!,
                            style: TextStyle(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            error!,
                            style: TextStyle(color: theme.colorScheme.error),
                          ),
                          const SizedBox(height: MiauSpacing.buttonGap),
                          OutlinedButton(
                            onPressed: loading || acting ? null : load,
                            child: const Text('Tentar novamente'),
                          ),
                        ],
                      ),
                    ),
                  if (currentQueue == null && !loading && error == null)
                    const Text('Nenhuma edição disponível para moderação.'),
                  if (currentQueue != null &&
                      (currentQueue.published || !currentQueue.canModerate))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Card(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                currentQueue.canModerateBooksSupplement
                                    ? 'A cédula principal está congelada (votos e indicados preservados). '
                                          'Você pode aprovar livros para o suplemento, vincular aliases a obras já aprovadas ou rejeitar/arquivar indicações.'
                                    : 'A cédula já está publicada e congelada para preservar votos e indicados. '
                                          'Não é possível incluir novos indicados nas categorias abertas; você pode rejeitar/arquivar ou vincular alias a uma obra já aprovada.',
                              ),
                              if (currentQueue.published &&
                                  (currentQueue.canStartBooksSupplement ||
                                      currentQueue.booksSupplementState !=
                                          'none')) ...[
                                const SizedBox(height: 10),
                                Text(
                                  currentQueue.booksSupplementState == 'open'
                                      ? 'Suplemento de livros ${currentQueue.year}: aberto e congelado '
                                            '(Melhor Livro: ${currentQueue.bestBookApprovedCount} · Pior Livro: ${currentQueue.worstBookApprovedCount}).'
                                      : currentQueue.booksSupplementState ==
                                            'collecting'
                                      ? 'Suplemento de livros ${currentQueue.year} em coleta · '
                                            'Melhor Livro: ${currentQueue.bestBookApprovedCount}/2 · '
                                            'Pior Livro: ${currentQueue.worstBookApprovedCount}/2.'
                                      : 'Suplemento de Melhor/Pior Livro ${currentQueue.year} disponível para coleta.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: MiauSpacing.buttonGap),
                                Wrap(
                                  spacing: MiauSpacing.buttonGap,
                                  runSpacing: MiauSpacing.buttonGap,
                                  children: [
                                    if (currentQueue.canStartBooksSupplement)
                                      FilledButton.tonalIcon(
                                        onPressed: acting
                                            ? null
                                            : _startBooksSupplement,
                                        icon: const Icon(
                                          Icons.menu_book_outlined,
                                        ),
                                        label: const Text(
                                          'Iniciar suplemento de livros',
                                        ),
                                      ),
                                    if (currentQueue.booksSupplementState ==
                                        'collecting')
                                      FilledButton.icon(
                                        onPressed:
                                            acting ||
                                                !currentQueue
                                                    .canOpenBooksSupplement
                                            ? null
                                            : _openBooksSupplement,
                                        icon: const Icon(
                                          Icons.how_to_vote_outlined,
                                        ),
                                        label: const Text(
                                          'Abrir votação de livros',
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (currentQueue != null &&
                      currentQueue.items.isEmpty &&
                      !loading)
                    const Text('Nenhuma indicação pendente no momento.'),
                  if (currentQueue != null)
                    for (final item in currentQueue.items)
                      _PendingSuggestionCard(
                        item: item,
                        suggestedDuplicate: _suggestedDuplicate(item),
                        published: currentQueue.published,
                        canApprove:
                            currentQueue.canApproveItem(item) && !acting,
                        canLinkAlias:
                            currentQueue.published &&
                            !currentQueue.canApproveItem(item) &&
                            currentQueue
                                .approvedWorksForCategory(item.category)
                                .isNotEmpty &&
                            !acting,
                        canReject: !acting,
                        onApprove: () => _approve(item),
                        onLinkAlias: () => _linkAlias(item),
                        onReject: () => _reject(item),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingSuggestionCard extends StatelessWidget {
  const _PendingSuggestionCard({
    required this.item,
    required this.suggestedDuplicate,
    required this.published,
    required this.canApprove,
    required this.canLinkAlias,
    required this.canReject,
    required this.onApprove,
    required this.onLinkAlias,
    required this.onReject,
  });

  final AwardPendingSuggestion item;
  final AwardExistingWork? suggestedDuplicate;
  final bool published;
  final bool canApprove;
  final bool canLinkAlias;
  final bool canReject;
  final VoidCallback onApprove;
  final VoidCallback onLinkAlias;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final posterUrl = validCatalogPoster(item.matchedPoster)
        ? item.matchedPoster
        : (suggestedDuplicate != null &&
                  validCatalogPoster(suggestedDuplicate!.poster)
              ? suggestedDuplicate!.poster
              : '');
    final countLabel = item.suggestionCount == 1
        ? '1 indicação'
        : '${item.suggestionCount} indicações';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    width: 48,
                    height: 68,
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: posterUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: posterUrl,
                            fit: BoxFit.cover,
                            memCacheWidth: 120,
                            errorWidget: (_, _, _) =>
                                Icon(_awardKindIcon(item.category.kind)),
                          )
                        : Icon(_awardKindIcon(item.category.kind)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.displayTitle,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.category.label} · ${item.category.prize.label}',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.catalogId} · $countLabel',
                        style: theme.textTheme.bodySmall,
                      ),
                      if (item.matchedWorkId != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            item.alreadyInCategory
                                ? 'Já aprovada nesta categoria (${item.existingAliases.join(', ')})'
                                : 'Obra já cadastrada na edição (${item.existingAliases.join(', ')})',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        )
                      else if (suggestedDuplicate != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            'Possível duplicata de ${suggestedDuplicate!.title} (${suggestedDuplicate!.catalogIds.join(', ')})',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.tertiary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: MiauSpacing.buttonGap,
              runSpacing: MiauSpacing.buttonGap,
              children: [
                if (canApprove || !published)
                  FilledButton.icon(
                    onPressed: canApprove ? onApprove : null,
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Aprovar'),
                  ),
                if (published && !canApprove)
                  FilledButton.tonalIcon(
                    onPressed: canLinkAlias ? onLinkAlias : null,
                    icon: const Icon(Icons.link_rounded),
                    label: const Text('Vincular alias'),
                  ),
                OutlinedButton.icon(
                  onPressed: canReject ? onReject : null,
                  icon: const Icon(Icons.close_rounded),
                  label: Text(published ? 'Rejeitar' : 'Rejeitar'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LinkAliasDialog extends StatefulWidget {
  const _LinkAliasDialog({
    required this.item,
    required this.approvedNominees,
    required this.initialWorkId,
  });

  final AwardPendingSuggestion item;
  final List<AwardExistingWork> approvedNominees;
  final String initialWorkId;

  @override
  State<_LinkAliasDialog> createState() => _LinkAliasDialogState();
}

class _LinkAliasDialogState extends State<_LinkAliasDialog> {
  late String selectedWorkId = widget.initialWorkId;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Vincular alias à obra aprovada'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Vincula ${widget.item.catalogId} a uma obra já aprovada em '
            '${widget.item.category.label}, sem alterar a cédula publicada nem os votos.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: selectedWorkId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Obra já aprovada nesta categoria',
            ),
            items: [
              for (final work in widget.approvedNominees)
                DropdownMenuItem<String>(
                  value: work.workId,
                  child: Text(
                    '${work.title} (${work.releaseYear})',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => selectedWorkId = value);
            },
          ),
        ],
      ),
    ),
    actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, selectedWorkId),
        child: const Text('Confirmar vínculo'),
      ),
    ],
  );
}

class _ApprovalDraft {
  const _ApprovalDraft({
    this.workId,
    this.title,
    this.releaseYear,
    this.posterUrl,
  });

  final String? workId;
  final String? title;
  final int? releaseYear;
  final String? posterUrl;
}

class _ApproveSuggestionDialog extends StatefulWidget {
  const _ApproveSuggestionDialog({
    required this.item,
    required this.editionYear,
    required this.candidates,
    this.initialWorkId,
  });

  final AwardPendingSuggestion item;
  final int editionYear;
  final List<AwardExistingWork> candidates;
  final String? initialWorkId;

  @override
  State<_ApproveSuggestionDialog> createState() =>
      _ApproveSuggestionDialogState();
}

class _ApproveSuggestionDialogState extends State<_ApproveSuggestionDialog> {
  late String? selectedWorkId = widget.initialWorkId;
  late final titleController = TextEditingController(
    text: widget.item.displayTitle,
  );
  late final yearController = TextEditingController(
    text: (widget.item.matchedReleaseYear ?? widget.editionYear).toString(),
  );
  late final posterController = TextEditingController(
    text: widget.item.matchedPoster,
  );
  String? validationError;

  @override
  void dispose() {
    titleController.dispose();
    yearController.dispose();
    posterController.dispose();
    super.dispose();
  }

  void _confirm() {
    final poster = posterController.text.trim();
    if (poster.isNotEmpty && !validCatalogPoster(poster)) {
      setState(() => validationError = 'A capa precisa ser um endereço HTTPS.');
      return;
    }
    if (selectedWorkId != null) {
      Navigator.pop(
        context,
        _ApprovalDraft(
          workId: selectedWorkId,
          posterUrl: poster.isEmpty ? null : poster,
        ),
      );
      return;
    }
    final title = titleController.text.trim();
    if (title.isEmpty) {
      setState(() => validationError = 'Informe o título da obra.');
      return;
    }
    final year = int.tryParse(yearController.text.trim());
    if (year == null || year < 1800 || year > widget.editionYear) {
      setState(
        () => validationError =
            'Informe um ano entre 1800 e ${widget.editionYear}.',
      );
      return;
    }
    Navigator.pop(
      context,
      _ApprovalDraft(
        title: title,
        releaseYear: year,
        posterUrl: poster.isEmpty ? null : poster,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lockedToMatched = widget.item.matchedWorkId != null;
    return AlertDialog(
      title: const Text('Aprovar indicação'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.item.category.label} · ${widget.item.catalogId}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (widget.candidates.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue: selectedWorkId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Identidade e deduplicação',
                ),
                items: [
                  if (!lockedToMatched)
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        'Criar nova obra',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  for (final work in widget.candidates)
                    if (!lockedToMatched ||
                        work.workId == widget.item.matchedWorkId)
                      DropdownMenuItem<String?>(
                        value: work.workId,
                        child: Text(
                          'Vincular a: ${work.title} (${work.releaseYear})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                ],
                onChanged: lockedToMatched
                    ? null
                    : (value) => setState(() {
                        selectedWorkId = value;
                        validationError = null;
                      }),
              ),
            if (selectedWorkId == null) ...[
              const SizedBox(height: 12),
              TextField(
                controller: titleController,
                decoration: const InputDecoration(labelText: 'Título da obra'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: yearController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Ano de lançamento',
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: posterController,
              decoration: const InputDecoration(
                labelText: 'URL da capa (HTTPS, opcional)',
              ),
            ),
            if (validationError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  validationError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _confirm,
          child: const Text('Confirmar aprovação'),
        ),
      ],
    );
  }
}

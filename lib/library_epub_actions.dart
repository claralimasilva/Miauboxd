part of 'main.dart';

/// Used only by explicit manual status actions, never cloud/reader writes.
bool bookStatusOffersLocalCleanup(MediaEntry previous, MediaEntry next) =>
    previous.id == next.id &&
    previous.kind == MediaKind.book &&
    next.kind == MediaKind.book &&
    previous.status != next.status &&
    (next.status == MediaStatus.completed ||
        next.status == MediaStatus.dropped);

/// Explicit confirmation for a file captured from local metadata only.
Future<bool> confirmLocalEpubCleanup(
  BuildContext context, {
  required int count,
  required int byteCount,
  required bool removingWorks,
}) async {
  final bytes = byteCount;
  final size = bytes >= 1024 * 1024
      ? '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll(".", ",")} MiB'
      : '${(bytes / 1024).ceil()} KiB';
  final quantity = count == 1
      ? 'O EPUB local tem $size.'
      : '${count} EPUBs locais somam $size.';
  return await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Remover arquivo local?'),
          scrollable: true,
          content: Text(
            '$quantity '
            'Isso remove somente a cópia neste dispositivo, a posição exata '
            'no arquivo e a miniatura vinculada ao arquivo. '
            '${removingWorks ? "A opção Manter deixa a cópia local sem a ficha. Desfazer a exclusão da obra não recupera o EPUB removido." : "O histórico, a ficha, o progresso geral e as resenhas continuam salvos."} '
            'Arquivos na nuvem e capas independentes não serão apagados.',
          ),
          actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
          actions: [
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Manter'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 48),
                backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Remover'),
            ),
          ],
        ),
      ) ==
      true;
}

extension _LibraryEpubActions on _LibraryScreenState {
  Future<List<EpubRemovalTarget>> chooseLocalEpubCleanup(
    Iterable<MediaEntry> entries, {
    required bool removingWorks,
    required bool Function() current,
  }) async {
    final targets = <EpubRemovalTarget>[];
    for (final entry in entries) {
      if (!mounted || !current()) return const [];
      if (entry.kind != MediaKind.book) continue;
      final target = await EpubShelf.removalTarget(entry.id);
      if (target != null) targets.add(target);
    }
    if (targets.isEmpty || !mounted || !current()) return const [];
    final remove = await confirmLocalEpubCleanup(
      context,
      count: targets.length,
      byteCount: targets.fold<int>(0, (sum, t) => sum + t.header.byteCount),
      removingWorks: removingWorks,
    );
    return remove == true && mounted && current() ? targets : const [];
  }

  Future<void> removeChosenLocalEpubs(
    List<EpubRemovalTarget> targets, {
    required bool Function(EpubRemovalTarget) stillEligible,
  }) async {
    var failed = false;
    for (final target in targets) {
      if (!mounted) return;
      try {
        final removed = await EpubShelf.removeCaptured(
          target,
          stillEligible: () => mounted && stillEligible(target),
        );
        if (!removed) failed = true;
      } catch (_) {
        failed = true;
      }
    }
    if (failed && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Não foi possível remover todos os EPUBs. O arquivo, a ficha ou a conta pode ter mudado.',
          ),
        ),
      );
    }
  }

  Future<void> offerSavedBookStatusCleanup(
    MediaEntry previous,
    MediaEntry next,
    int ownerRevision,
  ) async {
    if (!bookStatusOffersLocalCleanup(previous, next)) return;
    final expected = encodeLibrary([next]);
    bool current() =>
        mounted &&
        ownerRevision == MiauCloud.localAccountRevision.value &&
        items.any(
          (entry) => entry.id == next.id && encodeLibrary([entry]) == expected,
        );
    final targets = await chooseLocalEpubCleanup(
      [next],
      removingWorks: false,
      current: current,
    );
    await removeChosenLocalEpubs(targets, stillEligible: (_) => current());
  }

  Widget libraryEpubCover(MediaEntry item, Widget child) =>
      item.kind != MediaKind.book
      ? child
      : EpubCoverBadge(bookId: item.id, child: child);

  Future<void> openHomeBook(
    MediaEntry item, [
    String? heroTag,
    bool fallbackToDetails = false,
  ]) async {
    if (!mounted || savingProgress || _openingEntry || _openingEpub) return;
    _openingEpub = true;
    try {
      if (!await EpubShelf.contains(item.id)) {
        if (mounted) await edit(item, null, heroTag);
        return;
      }
      if (!mounted) return;
      await EpubShelf.open(
        context,
        bookId: item.id,
        title: item.title,
        onCheckpoint: (percent) => _saveEpubCheckpoint(item.id, percent),
      );
    } catch (_) {
      if (mounted && fallbackToDetails) {
        await edit(item, null, heroTag);
        return;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'O arquivo não abriu. Veja o arquivo nos detalhes do livro.',
            ),
          ),
        );
      }
    } finally {
      _openingEpub = false;
    }
  }

  Future<void> _saveEpubCheckpoint(String id, int percent) async {
    if (!mounted || savingProgress) return;
    final index = items.indexWhere((entry) => entry.id == id);
    if (index < 0) return;
    final previous = items[index];
    if ((previous.bookProgressPercent ?? 0) == percent) return;
    final next = MediaEntry.fromJson(previous.toJson())
      ..setBookProgressPercent(percent);
    if ((next.bookProgressPercent ?? 0) ==
        (previous.bookProgressPercent ?? 0)) {
      return;
    }
    next.history.add(
      ActivityRecord(
        DateTime.now(),
        null,
        next.status == MediaStatus.completed &&
                previous.status != MediaStatus.completed
            ? 'Livro lido'
            : 'Progresso de leitura atualizado',
      ),
    );
    rebuild(() => savingProgress = true);
    try {
      if (await writeEntry(index, next) && mounted) {
        rebuild(() => items[index] = next);
      }
    } finally {
      if (mounted) rebuild(() => savingProgress = false);
    }
  }
}

class LibraryCoverTapTarget extends StatelessWidget {
  const LibraryCoverTapTarget({
    super.key,
    required this.label,
    required this.onTap,
    required this.child,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    enabled: onTap != null,
    child: InkWell(onTap: onTap, child: child),
  );
}

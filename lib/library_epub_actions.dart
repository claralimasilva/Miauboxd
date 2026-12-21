part of 'main.dart';

extension _LibraryEpubActions on _LibraryScreenState {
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

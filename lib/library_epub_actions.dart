part of 'main.dart';

extension _LibraryEpubActions on _LibraryScreenState {
  Widget libraryEpubCover(MediaEntry item, Widget child) =>
      item.kind != MediaKind.book
      ? child
      : EpubCoverBadge(bookId: item.id, child: child);

  Future<void> openHomeBook(MediaEntry item, [String? heroTag]) async {
    if (!mounted || savingProgress || _openingEntry || _openingEpub) return;
    _openingEpub = true;
    try {
      if (!await EpubShelf.contains(item.id)) {
        if (mounted) await edit(item, null, heroTag);
        return;
      }
      if (!mounted) return;
      final result = await EpubShelf.open(
        context,
        bookId: item.id,
        title: item.title,
      );
      if (result == null || !mounted || savingProgress) return;
      final index = items.indexWhere((entry) => entry.id == item.id);
      if (index < 0) return;
      final previous = items[index];
      final next = MediaEntry.fromJson(previous.toJson())
        ..setBookProgressPercent(result.percent, at: DateTime.now());
      if (encodeLibrary([previous]) == encodeLibrary([next])) return;
      rebuild(() => savingProgress = true);
      try {
        if (await writeEntry(index, next) && mounted) {
          rebuild(() => items[index] = next);
        }
      } finally {
        if (mounted) rebuild(() => savingProgress = false);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'O EPUB não abriu. Veja o arquivo nos detalhes do livro.',
            ),
          ),
        );
      }
    } finally {
      _openingEpub = false;
    }
  }
}

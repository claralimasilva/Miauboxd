import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'local_comic_import.dart';
import 'local_comic_reader.dart';

/// The selected chapter's local byte stream, never an arbitrary path or URL.
typedef PickedComicChapterFile = ({
  String name,
  int size,
  Stream<List<int>>? readStream,
});

typedef ComicChapterFilePicker = Future<PickedComicChapterFile?> Function();

/// #247 and #248 integration pilot. No production entry point or persistence.
/// The caller must supply explicit opaque local identities and a current-scope
/// predicate that includes the owner generation, edition and chapter.
Future<ComicChapterPageSource?> pickLocalComicChapterSource({
  required String ownerScope,
  required String workId,
  required String editionId,
  required String chapterId,
  required String title,
  required bool Function() stillCurrent,
  ComicChapterFilePicker? picker,
}) async {
  for (final part in [ownerScope, workId, editionId, chapterId]) {
    if (part.isEmpty ||
        part.length > 256 ||
        part.trim() != part ||
        part.contains(RegExp(r'[\x00-\x1f\x7f-\x9f]'))) {
      throw const FormatException('Identidade local do capítulo inválida.');
    }
  }
  if (title.trim().isEmpty || title.length > 200) {
    throw const FormatException('Título local do capítulo inválido.');
  }

  if (!stillCurrent()) return null;
  final picked = await (picker ?? _pickComicChapterFile)();
  if (picked == null || !stillCurrent()) return null;
  final stream = picked.readStream;
  if (stream == null) {
    throw const FormatException('Não foi possível ler o capítulo selecionado.');
  }

  try {
    final chapter = await importLocalComicChapter(
      workId: workId,
      chapterId: chapterId,
      fileName: picked.name,
      readStream: _currentStream(stream, stillCurrent),
      fileSize: picked.size,
    );
    if (!stillCurrent()) return null;
    // #248 accepts up to 256 pages; #247 deliberately supports up to 250.
    // Never silently drop pages or mark an incomplete chapter as complete.
    if (chapter.pages.length > 250) {
      throw const FormatException(
        'O leitor aceita capítulos de até 250 páginas.',
      );
    }

    final random = Random.secure();
    final attachmentToken = List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    if (!stillCurrent()) return null;
    return _ImportedComicPageSource(
      chapter,
      (
        ownerScope: ownerScope,
        workId: workId,
        editionId: editionId,
        chapterId: chapterId,
        attachmentToken: attachmentToken,
      ),
      title,
      stillCurrent,
    );
  } on _SelectionCancelled {
    return null;
  } catch (_) {
    if (!stillCurrent()) return null;
    rethrow;
  }
}

Future<PickedComicChapterFile?> _pickComicChapterFile() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['zip', 'cbz'],
    allowMultiple: false,
    withData: false,
    withReadStream: true,
  );
  if (result == null || result.files.length != 1) return null;
  final file = result.files.single;
  return (name: file.name, size: file.size, readStream: file.readStream);
}

class _SelectionCancelled implements Exception {
  const _SelectionCancelled();
}

Stream<List<int>> _currentStream(
  Stream<List<int>> stream,
  bool Function() stillCurrent,
) async* {
  await for (final chunk in stream) {
    if (!stillCurrent()) throw const _SelectionCancelled();
    yield chunk;
  }
  if (!stillCurrent()) throw const _SelectionCancelled();
}

/// The validated chapter already owns ≤64 MiB of immutable encoded raster
/// bytes. The source borrows these views; it never reopens/inflates the ZIP
/// or decodes pixels. The reader independently rechecks sizes and decodes its
/// bounded active window. No chapter or marker is written by this adapter.
class _ImportedComicPageSource implements ComicChapterPageSource {
  _ImportedComicPageSource(
    this._chapter,
    this.identity,
    this.title,
    this._stillCurrent,
  );

  final LocalComicChapter _chapter;
  final bool Function() _stillCurrent;

  @override
  final ComicChapterIdentity identity;

  @override
  final String title;

  @override
  int get pageCount => _chapter.pages.length;

  @override
  ComicPageDescriptor descriptorAt(int index) {
    final page = _chapter.pages[index];
    return ComicPageDescriptor(
      index: index,
      label: page.name,
      width: page.width,
      height: page.height,
      mimeType: switch (page.format) {
        LocalComicImageFormat.jpeg => 'image/jpeg',
        LocalComicImageFormat.png => 'image/png',
        LocalComicImageFormat.webp => 'image/webp',
      },
    );
  }

  @override
  Future<Uint8List> loadPage(int index) async {
    if (!_stillCurrent()) {
      throw const FormatException('O capítulo não pertence mais à tela atual.');
    }
    return _chapter.pages[index].bytes;
  }
}

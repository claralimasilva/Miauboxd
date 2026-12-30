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
  _validateIdentity([ownerScope, workId, editionId, chapterId]);
  if (title.trim().isEmpty ||
      title.length > 200 ||
      title.contains(RegExp(r'[\x00-\x1f\x7f-\x9f]'))) {
    throw const FormatException('Título local do capítulo inválido.');
  }

  if (!stillCurrent()) return null;
  final picked = await (picker ?? pickComicChapterFile)();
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
      chapter.pages,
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

void _validateIdentity(List<String> values) {
  for (final part in values) {
    if (part.isEmpty ||
        part.length > 256 ||
        part.trim() != part ||
        part.contains(RegExp(r'[\x00-\x1f\x7f-\x9f]'))) {
      throw const FormatException('Identidade local do capítulo inválida.');
    }
  }
}

typedef ComicArchiveChapter = ({int start, String title});

/// An archive is decoded and validated exactly once by the existing ZIP
/// pipeline. Chapters are only views into this bounded ordered page list.
class PreparedComicArchive {
  PreparedComicArchive._(this._pages, this._current);

  final List<LocalComicPage> _pages;
  final bool Function() _current;

  int get pageCount => _pages.length;

  String pageName(int index) {
    if (!_current()) throw const _SelectionCancelled();
    return _pages[index].name;
  }

  Uint8List previewPage(int index) {
    if (!_current()) throw const _SelectionCancelled();
    return _pages[index].bytes;
  }

  /// All images must have an explicit chapter folder or explicit chapter
  /// marker in their filename. Bare numbered images never suggest chapters.
  List<ComicArchiveChapter> suggestChapters() {
    if (!_current()) throw const _SelectionCancelled();
    final directories = _pages.map((page) {
      final parts = page.name.split('/');
      return parts.length > 1
          ? parts.sublist(0, parts.length - 1).join('/')
          : '';
    }).toList();
    List<ComicArchiveChapter> groups(List<String> labels) {
      if (labels.any((label) => label.isEmpty)) return const [];
      final seen = <String>{};
      final result = <ComicArchiveChapter>[];
      String? last;
      for (var i = 0; i < labels.length; i++) {
        final label = labels[i];
        if (label == last) continue;
        if (!seen.add(label.toLowerCase()) || label.length > 80) {
          return const [];
        }
        result.add((start: i + 1, title: label));
        last = label;
      }
      return result.length > 1 ? result : const [];
    }

    final folders = groups(directories);
    if (folders.isNotEmpty) return folders;
    final marker = RegExp(
      r'^(?:chapter|cap[ií]tulo|cap|ch)[ _.-]*(\d+)(?:[ _.-]+(?:page|p[aá]gina|p)?[ _.-]*\d+)\.[a-z]+$',
      caseSensitive: false,
    );
    return groups(
      _pages.map((page) {
        final match = marker.firstMatch(page.name.split('/').last);
        final number = match == null ? null : int.tryParse(match.group(1)!);
        return number == null ? '' : 'Capítulo $number';
      }).toList(),
    );
  }

  /// Enforce a total contiguous partition, ordered starts, unique labels,
  /// explicit first page, and the original reader's 250-page limit.
  List<ComicArchiveChapter> validateChapters(
    List<ComicArchiveChapter> requested,
  ) {
    if (requested.isEmpty ||
        requested[0].start != 1 ||
        requested.length > pageCount) {
      throw const FormatException(
        'O primeiro capítulo deve começar na página 1.',
      );
    }
    final names = <String>{};
    for (var i = 0; i < requested.length; i++) {
      final group = requested[i];
      final end = i + 1 < requested.length
          ? requested[i + 1].start
          : pageCount + 1;
      if (group.start < 1 ||
          group.start > pageCount ||
          end <= group.start ||
          end > pageCount + 1 ||
          end - group.start > 250) {
        throw const FormatException(
          'Confira as páginas iniciais e o limite de 250 páginas por capítulo.',
        );
      }
      final title = group.title.trim();
      if (title.isEmpty ||
          title.length > 80 ||
          group.title.contains(RegExp(r'[\x00-\x1f\x7f-\x9f]')) ||
          !names.add(title.toLowerCase())) {
        throw const FormatException(
          'Informe nomes diferentes para os capítulos.',
        );
      }
    }
    return List.unmodifiable(
      requested.map((group) => (start: group.start, title: group.title.trim())),
    );
  }

  List<ComicChapterPageSource> buildSources({
    required String ownerScope,
    required String workId,
    required String editionId,
    required List<ComicArchiveChapter> chapters,
    required bool Function() stillCurrent,
  }) {
    if (!_current() || !stillCurrent()) throw const _SelectionCancelled();
    _validateIdentity([ownerScope, workId, editionId]);
    final groups = validateChapters(chapters);
    final sources = <ComicChapterPageSource>[];
    final random = Random.secure();
    String token() => List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    for (var i = 0; i < groups.length; i++) {
      final group = groups[i];
      final end = i + 1 < groups.length ? groups[i + 1].start - 1 : pageCount;
      sources.add(
        _ImportedComicPageSource(
          _pages.sublist(group.start - 1, end),
          (
            ownerScope: ownerScope,
            workId: workId,
            editionId: editionId,
            chapterId: token(),
            attachmentToken: token(),
          ),
          group.title,
          () => _current() && stillCurrent(),
        ),
      );
    }
    return sources;
  }
}

Future<PreparedComicArchive?> prepareLocalComicArchive(
  PickedComicChapterFile file, {
  required bool Function() stillCurrent,
}) async {
  if (!stillCurrent()) return null;
  final stream = file.readStream;
  if (stream == null) {
    throw const FormatException('Não foi possível ler o arquivo selecionado.');
  }
  try {
    final archive = await importLocalComicChapter(
      workId: 'pending-local-work',
      chapterId: 'pending-local-archive',
      fileName: file.name,
      readStream: _currentStream(stream, stillCurrent),
      fileSize: file.size,
    );
    if (!stillCurrent()) return null;
    return PreparedComicArchive._(archive.pages, stillCurrent);
  } on _SelectionCancelled {
    return null;
  } catch (_) {
    if (!stillCurrent()) return null;
    rethrow;
  }
}

Future<PickedComicChapterFile?> pickComicChapterFile() async {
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
    this._pages,
    this.identity,
    this.title,
    this._stillCurrent,
  );

  final List<LocalComicPage> _pages;
  final bool Function() _stillCurrent;

  @override
  final ComicChapterIdentity identity;

  @override
  final String title;

  @override
  int get pageCount => _pages.length;

  @override
  ComicPageDescriptor descriptorAt(int index) {
    final page = _pages[index];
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
    return _pages[index].bytes;
  }
}

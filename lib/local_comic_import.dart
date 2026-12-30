import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';

import 'local_comic_archive_backing.dart';

part 'local_comic_zip.dart';
part 'local_comic_image.dart';

const _maxPageBytes = 12 * 1024 * 1024;
const _maxPages = 256;
const _maxEntries = 512;
const _maxSide = 8192;
const _maxPagePixels = 12 * 1000 * 1000;
const _maxChapterPixels = 256 * 1000 * 1000;
// Android's private disk staging validates one encoded page and decoded
// image at a time. Its maximum aggregate decode work is derived from the
// existing page count and per-page pixel caps: 256 × 12 MP = 3,072 MP.
// The ZIP compressed/expanded budgets, per-page codec limits and all-header
// preflight still apply. Web and desktop retain the original 256 MP cap.
const _maxStagedChapterPixels = _maxPages * _maxPagePixels;

enum LocalComicImageFormat { jpeg, png, webp }

class LocalComicPageInfo {
  const LocalComicPageInfo(this.name, this.format, this.width, this.height);

  final String name;
  final LocalComicImageFormat format;
  final int width;
  final int height;
}

class LocalComicPage extends LocalComicPageInfo {
  const LocalComicPage._(
    super.name,
    super.format,
    super.width,
    super.height,
    this.bytes,
  );

  final Uint8List bytes;
}

class LocalComicChapter {
  LocalComicChapter._(this.workId, this.chapterId, List<LocalComicPage> pages)
    : pages = List.unmodifiable(pages);

  final String workId;
  final String chapterId;
  final List<LocalComicPage> pages;
}

/// Validates one local selection for an explicitly identified chapter.
/// Pass the picker's read stream, without preloading the entire file.
/// Returns an in-memory result only after every entry passes validation.
Future<LocalComicChapter> importLocalComicChapter({
  required String workId,
  required String chapterId,
  required String fileName,
  required Stream<List<int>> readStream,
  required int fileSize,
}) async {
  if (workId.trim().isEmpty || chapterId.trim().isEmpty) {
    throw const FormatException('Identifique a obra e o capítulo.');
  }
  if (!RegExp(r'\.(zip|cbz)$', caseSensitive: false).hasMatch(fileName)) {
    throw const FormatException('Escolha um arquivo ZIP ou CBZ.');
  }
  if (fileSize < 22) {
    throw const FormatException('O ZIP está vazio ou incompleto.');
  }
  if (fileSize > comicMemoryArchiveBytes) {
    throw comicArchiveSizeError(fileSize, comicMemoryArchiveBytes);
  }

  final bytes = Uint8List(fileSize);
  var received = 0;
  await for (final chunk in readStream) {
    if (chunk.length > fileSize - received) {
      throw const FormatException(
        'O tamanho do arquivo ZIP mudou durante a leitura.',
      );
    }
    bytes.setRange(received, received + chunk.length, chunk);
    received += chunk.length;
  }
  if (received != fileSize) {
    throw const FormatException('O arquivo ZIP está incompleto.');
  }

  final zip = _ComicZip(_MemoryComicArchive(bytes));
  final entries = zip.readDirectory()
    ..sort((a, b) => _comparePageNames(a.name, b.name));
  final pending = <(_ComicZipEntry, Uint8List, (int, int))>[];
  var pixels = 0;
  for (final entry in entries) {
    final image = zip.readPage(entry);
    final size = _inspectImage(image, entry.format!);
    pixels += size.$1 * size.$2;
    if (pixels > _maxChapterPixels) {
      throw const FormatException('O capítulo ultrapassa o limite de pixels.');
    }
    pending.add((entry, image, size));
  }

  final pages = <LocalComicPage>[];
  for (final (entry, image, headerSize) in pending) {
    final size = await _verifyImage(image, entry.format!, headerSize);
    pages.add(
      LocalComicPage._(
        entry.name,
        entry.format!,
        size.$1,
        size.$2,
        image.asUnmodifiableView(),
      ),
    );
  }
  return LocalComicChapter._(workId, chapterId, pages);
}

/// The old memory-only API remains for web and synthetic fixtures. The
/// production Android flow owns a private disk backing instead.
class _MemoryComicArchive implements ComicArchiveBacking {
  _MemoryComicArchive(this.bytes);
  final Uint8List bytes;
  @override
  int get length => bytes.length;

  @override
  bool get diskBacked => false;

  @override
  Uint8List readAt(int offset, int length) =>
      Uint8List.sublistView(bytes, offset, offset + length);

  @override
  Future<void> checkCommitSpace(int expandedBytes) async {}

  @override
  Future<void> dispose() async {}
}

/// A validated archive stores metadata only. Every read returns one encoded
/// page from the private, immutable ZIP and checks the directory's CRC again.
class StagedLocalComicArchive {
  StagedLocalComicArchive._(
    this._backing,
    this._zip,
    this._entries,
    this.pages,
  );

  final ComicArchiveBacking _backing;
  final _ComicZip _zip;
  final List<_ComicZipEntry> _entries;
  final List<LocalComicPageInfo> pages;
  bool _closed = false;

  Future<Uint8List> loadPage(int index) async {
    if (_closed) throw const ComicArchiveSelectionCancelled();
    final bytes = _zip.readPage(_entries[index]);
    if (_closed) throw const ComicArchiveSelectionCancelled();
    return bytes.asUnmodifiableView();
  }

  Future<void> checkCommitSpace() async {
    if (_closed) throw const ComicArchiveSelectionCancelled();
    await _backing.checkCommitSpace(_zip.expandedBytes);
    if (_closed) throw const ComicArchiveSelectionCancelled();
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    await _backing.dispose();
  }
}

/// Validate an already-spooled file without holding its bytes or all images
/// in memory. On failure ownership remains with the caller, which disposes
/// the backing in a finally block. No local chapter is written here.
Future<StagedLocalComicArchive> validateStagedLocalComicArchive(
  ComicArchiveBacking backing, {
  required bool Function() current,
  void Function(int, int)? headerProgress,
  void Function(int, int)? progress,
}) async {
  if (!backing.diskBacked) {
    throw const FormatException('O armazenamento temporário não é privado.');
  }
  if (backing.length < 22) {
    throw const FormatException('O ZIP está vazio ou incompleto.');
  }
  if (backing.length > comicDiskArchiveBytes) {
    throw comicArchiveSizeError(backing.length, comicDiskArchiveBytes);
  }
  if (!current()) throw const ComicArchiveSelectionCancelled();
  final zip = _ComicZip(backing);
  final entries = zip.readDirectory()
    ..sort((a, b) => _comparePageNames(a.name, b.name));
  await backing.checkCommitSpace(zip.expandedBytes);
  // Preflight every page header before decoding any full raster. Retain
  // only two integers per page; reread bounded encoded bytes in the decoding
  // pass. The backing checks size and CRC on both reads.
  final dimensions = <(int, int)>[];
  var pixels = 0;
  for (final entry in entries) {
    if (!current()) throw const ComicArchiveSelectionCancelled();
    (int, int) size;
    try {
      size = _inspectImage(zip.readPage(entry), entry.format!);
    } on FormatException catch (error) {
      throw FormatException(
        'Página ${dimensions.length + 1}: ${error.message} '
        'O limite é 12 MiB de imagem e 12 megapixels por página.',
      );
    }
    pixels += size.$1 * size.$2;
    if (pixels > _maxStagedChapterPixels) {
      throw const FormatException(
        'O arquivo ultrapassa os limites de páginas ou dimensões. '
        'Confira o limite de 256 páginas e 12 megapixels por página.',
      );
    }
    dimensions.add(size);
    headerProgress?.call(dimensions.length, entries.length);
    await Future<void>.delayed(Duration.zero);
  }

  final pages = <LocalComicPageInfo>[];
  for (var index = 0; index < entries.length; index++) {
    if (!current()) throw const ComicArchiveSelectionCancelled();
    final entry = entries[index];
    try {
      final image = zip.readPage(entry);
      final size = await _verifyImage(image, entry.format!, dimensions[index]);
      if (!current()) throw const ComicArchiveSelectionCancelled();
      pages.add(
        LocalComicPageInfo(entry.name, entry.format!, size.$1, size.$2),
      );
    } on FormatException catch (error) {
      throw FormatException(
        'Página ${pages.length + 1}: ${error.message} '
        'O limite é 12 MiB de imagem e 12 megapixels por página.',
      );
    }
    progress?.call(pages.length, entries.length);
    // Each image is scoped to this iteration; never accumulate encoded pages
    // or decoded pixels. Yield to allow cancellation and progress rendering.
    await Future<void>.delayed(Duration.zero);
  }
  if (!current()) throw const ComicArchiveSelectionCancelled();
  return StagedLocalComicArchive._(
    backing,
    zip,
    List.unmodifiable(entries),
    List.unmodifiable(pages),
  );
}

final _nameTokens = RegExp(r'[0-9]+|[^0-9]+');
final _numericToken = RegExp(r'^[0-9]+$');
final _leadingZeros = RegExp(r'^0+(?=[0-9])');

int _comparePageNames(String a, String b) {
  final left = _nameTokens.allMatches(a.toLowerCase()).iterator;
  final right = _nameTokens.allMatches(b.toLowerCase()).iterator;
  while (left.moveNext()) {
    if (!right.moveNext()) {
      return 1;
    }
    final x = left.current[0]!;
    final y = right.current[0]!;
    if (_numericToken.hasMatch(x) && _numericToken.hasMatch(y)) {
      final numberX = x.replaceFirst(_leadingZeros, '');
      final numberY = y.replaceFirst(_leadingZeros, '');
      final lengthOrder = numberX.length.compareTo(numberY.length);
      if (lengthOrder != 0) {
        return lengthOrder;
      }
      final valueOrder = numberX.compareTo(numberY);
      if (valueOrder != 0) {
        return valueOrder;
      }
    } else {
      final order = x.compareTo(y);
      if (order != 0) {
        return order;
      }
    }
  }
  return right.moveNext() ? -1 : a.compareTo(b);
}

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';

part 'local_comic_zip.dart';
part 'local_comic_image.dart';

const _maxArchiveBytes = 48 * 1024 * 1024;
const _maxExpandedBytes = 64 * 1024 * 1024;
const _maxPageBytes = 12 * 1024 * 1024;
const _maxPages = 256;
const _maxEntries = 512;
const _maxSide = 8192;
const _maxPagePixels = 12 * 1000 * 1000;
const _maxChapterPixels = 256 * 1000 * 1000;

enum LocalComicImageFormat { jpeg, png, webp }

class LocalComicPage {
  const LocalComicPage._(
    this.name,
    this.format,
    this.width,
    this.height,
    this.bytes,
  );

  final String name;
  final LocalComicImageFormat format;
  final int width;
  final int height;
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
  if (fileSize < 22 || fileSize > _maxArchiveBytes) {
    throw const FormatException('O tamanho do arquivo ZIP é inválido.');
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

  final zip = _ComicZip(bytes);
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

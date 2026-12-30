import 'dart:typed_data';

const comicMemoryArchiveBytes = 48 * 1024 * 1024;
const comicMemoryExpandedBytes = 64 * 1024 * 1024;
const comicDiskArchiveBytes = 512 * 1024 * 1024;
const comicDiskExpandedBytes = 1024 * 1024 * 1024;
const comicDiskReadBytes = 16 * 1024 * 1024;
const comicDiskReserveBytes = 64 * 1024 * 1024;

String comicBytesLabel(int bytes) {
  final mib = bytes / (1024 * 1024);
  return '${mib.toStringAsFixed(1)} MiB';
}

FormatException comicArchiveSizeError(int size, int limit) => FormatException(
  'O arquivo tem ${comicBytesLabel(size)}. O limite de importação neste '
  'dispositivo é ${comicBytesLabel(limit)}. Escolha um ZIP/CBZ menor '
  'ou divida-o em arquivos de capítulos.',
);

abstract interface class ComicArchiveBacking {
  int get length;
  bool get diskBacked;

  /// Read an exact bounded region. Never expose the whole archive.
  Uint8List readAt(int offset, int length);

  /// Verify available disk space again before committing the local SQLite
  /// attachment. Memory-only implementations need no staging check.
  Future<void> checkCommitSpace(int expandedBytes);
  Future<void> dispose();
}

typedef ComicArchiveStageFactory = Future<ComicArchiveBacking?> Function({
  required int fileSize,
  required Stream<List<int>> stream,
  required bool Function() current,
  void Function(int, int)? progress,
});

class ComicArchiveSelectionCancelled implements Exception {
  const ComicArchiveSelectionCancelled();
}

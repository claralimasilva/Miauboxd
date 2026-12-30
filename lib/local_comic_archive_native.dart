import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'local_comic_archive_backing.dart';

const _stagePrefix = 'stage-';
const _channel = MethodChannel('com.clara.miauboxd/app');
final _cleanupByRoot = <String, Future<void>>{};

Future<ComicArchiveBacking?> stagePlatformComicArchive({
  required int fileSize,
  required Stream<List<int>> stream,
  required bool Function() current,
  void Function(int, int)? progress,
}) async {
  // Keep the established bounded-memory path on desktop and web. Android
  // uses the same no_backup volume that already contains local comic SQLite.
  if (!Platform.isAndroid) return null;
  final support = await getApplicationSupportDirectory();
  final files = support.path.replaceFirst(RegExp(r'/+$'), '');
  if (!files.endsWith('/files')) {
    throw const FormatException('Armazenamento privado indisponível.');
  }
  return stageComicArchiveAt(
    Directory('${support.parent.path}/no_backup/comic-imports'),
    fileSize: fileSize,
    stream: stream,
    current: current,
    progress: progress,
    availableBytes: () async {
      final bytes = await _channel.invokeMethod<int>(
        'comicImportAvailableBytes',
      );
      if (bytes == null || bytes < 0) {
        throw const FormatException(
          'Não foi possível verificar o espaço livre para o arquivo.',
        );
      }
      return bytes;
    },
  );
}

/// Also used with a private synthetic test directory. No user-selected filename
/// is ever interpolated into a filesystem path.
Future<ComicArchiveBacking> stageComicArchiveAt(
  Directory root, {
  required int fileSize,
  required Stream<List<int>> stream,
  required bool Function() current,
  required Future<int> Function() availableBytes,
  void Function(int, int)? progress,
}) async {
  if (!current()) throw const ComicArchiveSelectionCancelled();
  if (fileSize < 22) {
    throw const FormatException('O ZIP está vazio ou incompleto.');
  }
  if (fileSize > comicDiskArchiveBytes) {
    throw comicArchiveSizeError(fileSize, comicDiskArchiveBytes);
  }
  // Recover private stale spool space before rejecting a new valid file.
  // File-size and cancellation guards above still run before touching disk.
  await root.create(recursive: true);
  // One cleanup per process/root: any previous private staging directories
  // are incomplete imports from a prior process. Wait before starting any
  // new staging directory so concurrent selections cannot delete each other.
  final cleanup = _cleanupByRoot.putIfAbsent(root.path, () async {
    await for (final entity in root.list(followLinks: false)) {
      if (entity is Directory &&
          entity.path
              .split(Platform.pathSeparator)
              .last
              .startsWith(_stagePrefix)) {
        await entity.delete(recursive: true);
      }
    }
  });
  try {
    await cleanup;
  } catch (_) {
    if (identical(_cleanupByRoot[root.path], cleanup)) {
      _cleanupByRoot.remove(root.path);
    }
    throw const FormatException(
      'Não foi possível limpar uma importação anterior. Confira o espaço livre e tente novamente.',
    );
  }
  if (!current()) throw const ComicArchiveSelectionCancelled();
  await _requireSpace(availableBytes, fileSize + comicDiskReserveBytes);
  if (!current()) throw const ComicArchiveSelectionCancelled();
  final directory = await root.createTemp(_stagePrefix);
  final file = File('${directory.path}/archive.zip');
  RandomAccessFile? writer;
  RandomAccessFile? reader;
  var handedOff = false;
  try {
    if (!current()) throw const ComicArchiveSelectionCancelled();
    writer = await file.open(mode: FileMode.write);
    var received = 0;
    await for (final chunk in stream) {
      if (!current()) throw const ComicArchiveSelectionCancelled();
      if (chunk.length > fileSize - received) {
        throw const FormatException(
          'O tamanho do arquivo ZIP mudou durante a leitura.',
        );
      }
      for (var offset = 0; offset < chunk.length; offset += 128 * 1024) {
        if (!current()) throw const ComicArchiveSelectionCancelled();
        await writer.writeFrom(
          chunk,
          offset,
          math.min(offset + 128 * 1024, chunk.length),
        );
      }
      received += chunk.length;
      progress?.call(received, fileSize);
    }
    if (!current()) throw const ComicArchiveSelectionCancelled();
    if (received != fileSize) {
      throw const FormatException('O arquivo ZIP está incompleto.');
    }
    await writer.flush();
    await writer.close();
    writer = null;
    if (await file.length() != fileSize) {
      throw const FormatException('O arquivo ZIP está incompleto.');
    }
    if (!current()) throw const ComicArchiveSelectionCancelled();
    reader = await file.open();
    final backing = _DiskComicArchive(
      directory,
      reader,
      fileSize,
      availableBytes,
    );
    handedOff = true;
    return backing;
  } on FileSystemException {
    throw const FormatException(
      'Não foi possível ler ou gravar o ZIP. Confira o espaço livre e tente novamente.',
    );
  } finally {
    if (!handedOff) {
      // Preserve the original cancellation/validation error even if a disk
      // failure prevents this cleanup. A later process removes stale stages.
      try {
        await writer?.close();
      } on FileSystemException {
        // The app-private directory remains eligible for stale cleanup.
      }
      try {
        await reader?.close();
      } on FileSystemException {
        // As above.
      }
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        // Do not replace an actionable import error with a cleanup error.
      }
    }
  }
}

Future<void> _requireSpace(
  Future<int> Function() availableBytes,
  int requiredBytes,
) async {
  final available = await availableBytes();
  if (available < requiredBytes) {
    throw FormatException(
      'Espaço livre insuficiente para importar com segurança. '
      'Disponível: ${comicBytesLabel(available)}; necessário: '
      '${comicBytesLabel(requiredBytes)} (inclui espaço temporário). '
      'Libere espaço e tente novamente.',
    );
  }
}

class _DiskComicArchive implements ComicArchiveBacking {
  _DiskComicArchive(
    this._directory,
    this._file,
    this.length,
    this._availableBytes,
  );
  final Directory _directory;
  final RandomAccessFile _file;
  final Future<int> Function() _availableBytes;
  bool _closed = false;

  @override
  final int length;
  @override
  bool get diskBacked => true;

  @override
  Uint8List readAt(int offset, int length) {
    if (_closed ||
        offset < 0 ||
        length < 0 ||
        length > comicDiskReadBytes ||
        offset > this.length - length) {
      throw const FormatException('Trecho inválido no ZIP.');
    }
    try {
      _file.setPositionSync(offset);
      final bytes = _file.readSync(length);
      if (bytes.length != length) {
        throw const FormatException('O arquivo ZIP está incompleto.');
      }
      return bytes;
    } on FileSystemException {
      throw const FormatException('Não foi possível ler o ZIP selecionado.');
    }
  }

  @override
  Future<void> checkCommitSpace(int expandedBytes) {
    if (_closed) throw const ComicArchiveSelectionCancelled();
    // Spool already exists; reserve for SQLite writes/journal overhead and
    // a margin. A disk-full exception still rolls the transaction back.
    return _requireSpace(
      _availableBytes,
      2 * expandedBytes + comicDiskReserveBytes,
    );
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    try {
      await _file.close();
    } on FileSystemException {
      // A committed SQLite record must not be reported as unsaved because
      // closing its temporary private spool failed.
    }
    try {
      await _directory.delete(recursive: true);
    } on FileSystemException {
      // Removed by stale-stage cleanup on the next app process.
    }
  }
}

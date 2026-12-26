part of 'local_comic_import.dart';

Never _invalidZip() => throw const FormatException(
  'ZIP inválido, incompatível ou acima dos limites de importação.',
);

class _ComicZipEntry {
  const _ComicZipEntry({
    required this.name,
    required this.format,
    required this.offset,
    required this.dataOffset,
    required this.end,
    required this.method,
    required this.compressedSize,
    required this.size,
    required this.crc,
  });

  final String name;
  final LocalComicImageFormat? format;
  final int offset;
  final int dataOffset;
  final int end;
  final int method;
  final int compressedSize;
  final int size;
  final int crc;
}

// A ZIP decoder may trust conflicting metadata, coalesce duplicate paths, or
// inflate entries before applying limits. Preflight both headers and the full
// layout, then use archive only for CRC and bounded raw DEFLATE.
class _ComicZip {
  _ComicZip(this.bytes) : data = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData data;

  int _u16(int offset) => data.getUint16(offset, Endian.little);
  int _u32(int offset) => data.getUint32(offset, Endian.little);

  static final _unsafePath = RegExp(r'[\\:<>|"*?\x00-\x1f\x7f-\x9f]');
  static final _deviceName = RegExp(
    r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])(?:\.|$)',
    caseSensitive: false,
  );

  List<_ComicZipEntry> readDirectory() {
    final eocd = _findEnd();
    final count = _u16(eocd + 10);
    final centralStart = _u32(eocd + 16);
    if (_u16(eocd + 4) != 0 ||
        _u16(eocd + 6) != 0 ||
        _u16(eocd + 8) != count ||
        count == 0 ||
        count > _maxEntries ||
        centralStart + _u32(eocd + 12) != eocd) {
      _invalidZip();
    }

    final entries = <_ComicZipEntry>[];
    final paths = <String, bool>{};
    var offset = centralStart;
    var pageCount = 0;
    var totalSize = 0;
    for (var index = 0; index < count; index++) {
      if (offset + 46 > eocd || _u32(offset) != 0x02014b50) {
        _invalidZip();
      }
      final version = _u16(offset + 6);
      final flags = _u16(offset + 8);
      final method = _u16(offset + 10);
      final crc = _u32(offset + 16);
      final compressed = _u32(offset + 20);
      final size = _u32(offset + 24);
      final nameLength = _u16(offset + 28);
      final extraLength = _u16(offset + 30);
      final local = _u32(offset + 42);
      final nameStart = offset + 46;
      final nameEnd = nameStart + nameLength;
      final extraEnd = nameEnd + extraLength;
      final next = extraEnd + _u16(offset + 32);
      final allowedFlags = method == 8 ? 0x080e : 0x0808;
      if (next > eocd ||
          version > 20 ||
          (flags & ~allowedFlags) != 0 ||
          (method != 0 && method != 8) ||
          (method == 0 && compressed != size) ||
          _u16(offset + 34) != 0 ||
          nameLength == 0 ||
          nameLength > 512 ||
          size > _maxPageBytes) {
        _invalidZip();
      }
      totalSize += size;
      if (totalSize > _maxExpandedBytes) {
        _invalidZip();
      }

      final nameBytes = Uint8List.sublistView(bytes, nameStart, nameEnd);
      // Accept UTF-8 and ASCII. Legacy non-ASCII filenames can be repacked as
      // UTF-8 so every path has exactly one interpretation.
      if ((flags & 0x0800) == 0 && nameBytes.any((byte) => byte > 0x7f)) {
        _invalidZip();
      }
      final name = utf8.decode(nameBytes);
      final isDirectory = name.endsWith('/');
      final path = isDirectory ? name.substring(0, name.length - 1) : name;
      final key = path.toLowerCase();
      _checkPath(path);
      if (paths.containsKey(key)) {
        _invalidZip();
      }
      paths[key] = isDirectory;

      final attributes = _u32(offset + 38);
      final unixType = (attributes >> 28) & 0xf;
      if ((attributes & 0x448) != 0 ||
          ((attributes & 0x10) != 0 && !isDirectory) ||
          (unixType != 0 && unixType != (isDirectory ? 4 : 8))) {
        _invalidZip();
      }
      final format = isDirectory ? null : _imageFormat(name);
      if (isDirectory) {
        if (size != 0 || crc != 0) {
          _invalidZip();
        }
      } else {
        pageCount++;
        if (pageCount > _maxPages || compressed == 0 || size == 0) {
          _invalidZip();
        }
      }
      _checkExtra(nameEnd, extraEnd);

      if (local + 30 > centralStart ||
          _u32(local) != 0x04034b50 ||
          _u16(local + 4) != version ||
          _u16(local + 6) != flags ||
          _u16(local + 8) != method ||
          _u16(local + 26) != nameLength) {
        _invalidZip();
      }
      final localName = local + 30;
      final localExtra = localName + nameLength;
      final dataOffset = localExtra + _u16(local + 28);
      final dataEnd = dataOffset + compressed;
      if (dataEnd > centralStart) {
        _invalidZip();
      }
      for (var i = 0; i < nameLength; i++) {
        if (bytes[localName + i] != nameBytes[i]) {
          _invalidZip();
        }
      }
      _checkExtra(localExtra, dataOffset);
      final usesDescriptor = (flags & 8) != 0;
      bool matches(int localValue, int centralValue) =>
          localValue == centralValue || (usesDescriptor && localValue == 0);
      if (!matches(_u32(local + 14), crc) ||
          !matches(_u32(local + 18), compressed) ||
          !matches(_u32(local + 22), size)) {
        _invalidZip();
      }
      final end = usesDescriptor
          ? _descriptorEnd(dataEnd, centralStart, crc, compressed, size)
          : dataEnd;
      entries.add(
        _ComicZipEntry(
          name: name,
          format: format,
          offset: local,
          dataOffset: dataOffset,
          end: end,
          method: method,
          compressedSize: compressed,
          size: size,
          crc: crc,
        ),
      );
      offset = next;
    }
    if (offset != eocd || pageCount == 0) {
      _invalidZip();
    }

    entries.sort((a, b) => a.offset.compareTo(b.offset));
    var expectedOffset = 0;
    for (final entry in entries) {
      if (entry.offset != expectedOffset) {
        _invalidZip();
      }
      expectedOffset = entry.end;

      var parentEnd = entry.name.lastIndexOf(
        '/',
        entry.name.length - (entry.format == null ? 2 : 1),
      );
      while (parentEnd >= 0) {
        if (paths[entry.name.substring(0, parentEnd).toLowerCase()] == false) {
          _invalidZip();
        }
        parentEnd = parentEnd == 0
            ? -1
            : entry.name.lastIndexOf('/', parentEnd - 1);
      }
      if (entry.format == null) {
        readPage(entry);
      }
    }
    if (expectedOffset != centralStart) {
      _invalidZip();
    }
    return entries.where((entry) => entry.format != null).toList();
  }

  int _findEnd() {
    final last = bytes.length - 22;
    final first = last > 0xffff ? last - 0xffff : 0;
    int? found;
    for (var p = last; p >= first; p--) {
      if (_u32(p) == 0x06054b50 && p + 22 + _u16(p + 20) == bytes.length) {
        if (found != null) {
          _invalidZip();
        }
        found = p;
      }
    }
    return found ?? _invalidZip();
  }

  int _descriptorEnd(int start, int limit, int crc, int compressed, int size) {
    bool matches(int p) =>
        p + 12 <= limit &&
        _u32(p) == crc &&
        _u32(p + 4) == compressed &&
        _u32(p + 8) == size;
    final unsigned = matches(start);
    final signed =
        start + 16 <= limit && _u32(start) == 0x08074b50 && matches(start + 4);
    if (unsigned == signed) {
      _invalidZip();
    }
    return start + (signed ? 16 : 12);
  }

  void _checkPath(String path) {
    if (_unsafePath.hasMatch(path)) {
      _invalidZip();
    }
    for (final part in path.split('/')) {
      if (part.isEmpty ||
          part.trim() != part ||
          part.endsWith('.') ||
          _deviceName.hasMatch(part)) {
        _invalidZip();
      }
    }
  }

  void _checkExtra(int start, int end) {
    final seen = <int>{};
    while (start < end) {
      if (start + 4 > end) {
        _invalidZip();
      }
      final type = _u16(start);
      final length = _u16(start + 2);
      start += 4 + length;
      // NTFS, extended timestamp, and Unix UID/GID. Other fields may change
      // member type, name, size, or encryption semantics.
      if (start > end ||
          !seen.add(type) ||
          !const {0x000a, 0x5455, 0x7875}.contains(type)) {
        _invalidZip();
      }
    }
  }

  Uint8List readPage(_ComicZipEntry entry) {
    final compressed = Uint8List.sublistView(
      bytes,
      entry.dataOffset,
      entry.dataOffset + entry.compressedSize,
    );
    final expanded = entry.method == 0
        ? Uint8List.fromList(compressed)
        : _inflatePage(compressed, entry.size);
    if (expanded.length != entry.size || getCrc32(expanded) != entry.crc) {
      _invalidZip();
    }
    return expanded;
  }
}

Uint8List _inflatePage(Uint8List compressed, int size) {
  final output = _BoundedInflateOutput(size);
  final input = InputMemoryStream(compressed);
  try {
    final inflate = Inflate.stream(input, output: output, throwOnError: true);
    if (!inflate.isFinished || !input.isEOS || output.length != size) {
      _invalidZip();
    }
  } on ArchiveException {
    _invalidZip();
  } on RangeError {
    _invalidZip();
  }
  return output.getBytes();
}

class _BoundedInflateOutput extends OutputMemoryStream {
  _BoundedInflateOutput(this.limit) : super(size: limit);

  final int limit;

  void _check(int count) {
    if (count < 0 || count > limit - length) {
      _invalidZip();
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    super.writeBackReference(distance, count);
  }
}

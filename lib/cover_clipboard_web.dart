import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

const _types = ['image/png', 'image/jpeg', 'image/webp', 'image/avif'];

Future<Uint8List> _readBlob(web.Blob blob, int limit) async {
  if (blob.size <= 0 || blob.size > limit) {
    throw const FormatException('Escolha uma imagem de até 8 MiB.');
  }
  if (!_types.contains(blob.type.toLowerCase())) {
    throw const FormatException('Cole uma imagem JPG, PNG, WebP ou AVIF.');
  }
  return (await blob.arrayBuffer().toDart).toDart.asUint8List();
}

Future<Uint8List> readCoverClipboard(int limit) async {
  try {
    final items = (await web.window.navigator.clipboard.read().toDart).toDart;
    for (final item in items) {
      final types = item.types.toDart.map((t) => t.toDart);
      for (final type in _types) {
        if (!types.contains(type)) continue;
        return await _readBlob(await item.getType(type).toDart, limit);
      }
    }
    throw const FormatException(
      'Copie uma imagem JPG, PNG, WebP ou AVIF primeiro.',
    );
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException(
      'O navegador não liberou a imagem. Tente Ctrl+V ou escolha na galeria.',
    );
  }
}

Future<Uint8List> _readTransfer(web.DataTransfer? data, int limit) async {
  if (data == null || data.files.length != 1) {
    throw const FormatException(
      'Cole ou arraste somente uma imagem, não um link.',
    );
  }
  final file = data.files.item(0);
  if (file == null) {
    throw const FormatException('Não foi possível obter a imagem.');
  }
  return _readBlob(file, limit);
}

VoidCallback? listenCoverClipboard({
  required bool Function() active,
  required bool Function(double x, double y) insideDropZone,
  required int limit,
  required void Function(Future<Uint8List> image) accept,
}) {
  final paste = ((web.Event event) {
    if (!active()) return;
    event.preventDefault();
    final data = (event as web.ClipboardEvent).clipboardData;
    accept(_readTransfer(data, limit));
  }).toJS;
  final dragover = ((web.Event event) {
    final drag = event as web.DragEvent;
    if (!active() ||
        !insideDropZone(drag.clientX.toDouble(), drag.clientY.toDouble())) {
      return;
    }
    event.preventDefault();
  }).toJS;
  final drop = ((web.Event event) {
    final drag = event as web.DragEvent;
    if (!active() ||
        !insideDropZone(drag.clientX.toDouble(), drag.clientY.toDouble())) {
      return;
    }
    event.preventDefault();
    accept(_readTransfer(drag.dataTransfer, limit));
  }).toJS;
  web.document.addEventListener('paste', paste, true.toJS);
  web.document.addEventListener('dragover', dragover, true.toJS);
  web.document.addEventListener('drop', drop, true.toJS);
  return () {
    web.document.removeEventListener('paste', paste, true.toJS);
    web.document.removeEventListener('dragover', dragover, true.toJS);
    web.document.removeEventListener('drop', drop, true.toJS);
  };
}

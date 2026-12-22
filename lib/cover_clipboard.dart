import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'cover_clipboard_stub.dart'
    if (dart.library.js_interop) 'cover_clipboard_web.dart'
    as platform;

/// Only user actions in the cover editor call this API.
Future<Uint8List> readCoverClipboard(int limit) =>
    platform.readCoverClipboard(limit);

/// Registers paste/drop handlers for the lifetime of the editor. Other routes
/// and pointer positions outside the designated zone are excluded by callers.
VoidCallback? listenCoverClipboard({
  required bool Function() active,
  required bool Function(double x, double y) insideDropZone,
  required int limit,
  required void Function(Future<Uint8List> image) accept,
}) => platform.listenCoverClipboard(
  active: active,
  insideDropZone: insideDropZone,
  limit: limit,
  accept: accept,
);

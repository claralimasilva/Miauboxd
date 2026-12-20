import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

import 'share_image_file_native.dart'
    if (dart.library.js_interop) 'share_image_file_web.dart'
    as backend;

Future<XFile> createShareImage(Uint8List bytes, String name) =>
    backend.createShareImage(bytes, name);

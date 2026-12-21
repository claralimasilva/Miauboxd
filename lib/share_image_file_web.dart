import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

Future<XFile> createShareImage(Uint8List bytes, String name) async =>
    XFile.fromData(bytes, name: name, mimeType: 'image/png');

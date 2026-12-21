import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'share_temp.dart';

Future<XFile> createShareImage(Uint8List bytes, String name) async {
  final directory = await getTemporaryDirectory();
  await pruneShareImages(directory);
  final file = File('${directory.path}/$name');
  await file.writeAsBytes(bytes);
  return XFile(file.path, mimeType: 'image/png');
}

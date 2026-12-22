import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('com.clara.miauboxd/cover_clipboard');

Future<Uint8List> readCoverClipboard(int limit) async {
  if (defaultTargetPlatform != TargetPlatform.android) {
    throw const FormatException(
      'Colar imagem não está disponível neste dispositivo. Escolha na galeria.',
    );
  }
  try {
    final bytes = await _channel.invokeMethod<Uint8List>('readImage');
    if (bytes == null || bytes.isEmpty) {
      throw const FormatException('Copie uma imagem antes de colar.');
    }
    if (bytes.length > limit) {
      throw const FormatException('A imagem ultrapassa 8 MiB.');
    }
    return bytes;
  } on PlatformException catch (error) {
    throw FormatException(error.message ?? 'Não foi possível colar a imagem.');
  } on MissingPluginException {
    throw const FormatException(
      'Colar imagem indisponível. Escolha na galeria.',
    );
  }
}

VoidCallback? listenCoverClipboard({
  required bool Function() active,
  required bool Function(double x, double y) insideDropZone,
  required int limit,
  required void Function(Future<Uint8List> image) accept,
}) => null;

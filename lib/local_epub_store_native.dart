import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

Future<String> localEpubDatabasePath(
  DatabaseFactory factory, {
  String filename = 'miauboxd_epub_local.db',
}) async {
  final support = await getApplicationSupportDirectory();
  if (!Platform.isAndroid) return '${support.path}/$filename';

  // path_provider's Android app-support path is Context.getFilesDir().
  // Its no_backup sibling is excluded from Android backup/device transfer; do
  // not fall back to a backed-up location if the platform layout changes.
  final files = support.path.replaceFirst(RegExp(r'/+$'), '');
  if (!files.endsWith('/files')) {
    throw StateError('Diretório privado de anexos indisponível.');
  }
  final directory = Directory('${support.parent.path}/no_backup');
  await directory.create(recursive: true);
  return '${directory.path}/$filename';
}

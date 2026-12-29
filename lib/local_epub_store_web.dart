import 'package:sqflite/sqflite.dart';

/// The same existing app SQLite backend uses browser-local IndexedDB on web.
Future<String> localEpubDatabasePath(
  DatabaseFactory factory, {
  String filename = 'miauboxd_epub_local.db',
}) async => '${await factory.getDatabasesPath()}/$filename';

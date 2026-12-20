import 'package:sqflite/sqflite.dart';

/// The same existing app SQLite backend uses browser-local IndexedDB on web.
Future<String> localEpubDatabasePath(DatabaseFactory factory) async =>
    '${await factory.getDatabasesPath()}/miauboxd_epub_local.db';

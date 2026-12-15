import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'library.dart';
import 'library_activity_index.dart';

/// Versioned schema and verified import of legacy JSON, separate from writes.
class LibrarySchema {
  static OpenDatabaseOptions get options => OpenDatabaseOptions(
        version: 2,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onUpgrade: (db, oldVersion, _) async {
          if (oldVersion < 2) await LibraryActivityIndex.create(db);
        },
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE library (id TEXT PRIMARY KEY, position INTEGER NOT NULL, kind TEXT NOT NULL, status TEXT NOT NULL, favorite INTEGER NOT NULL, payload TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE INDEX library_position ON library(position)',
          );
          await db.execute(
            'CREATE INDEX library_kind_status ON library(kind, status)',
          );
          await db.execute(
            'CREATE INDEX library_favorite ON library(favorite)',
          );
          await db.execute(
            'CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
          await LibraryActivityIndex.create(db);
        },
      );

  static Future<void> importLegacy(
    Database database,
    String raw,
    String migrationKey,
    Map<String, Object?> Function(MediaEntry, int) encodeRow,
  ) async {
    await database.transaction((txn) async {
        final marker = await txn.query(
          'metadata',
          where: 'key = ?',
          whereArgs: [migrationKey],
        );
        if (marker.isNotEmpty) return;
        final entries = decodeLibrary(raw);
        final rows = await txn.query('library');
        if (rows.isNotEmpty) {
          throw StateError('Database contains unverified migration data');
        }
        final batch = txn.batch();
        final ids = <String>{};
        for (var i = 0; i < entries.length; i++) {
          if (!ids.add(entries[i].id)) {
            throw StateError('Duplicate library ID; original data preserved');
          }
          batch.insert('library', encodeRow(entries[i], i));
          LibraryActivityIndex.update(batch, entries[i]);
        }
        await batch.commit(noResult: true);
        final restored = await txn.query('library', orderBy: 'position');
        final verified = restored
            .map(
              (row) => MediaEntry.fromJson(
                jsonDecode(row['payload'] as String) as Map<String, dynamic>,
              ),
            )
            .toList();
        if (encodeLibrary(verified) != encodeLibrary(entries)) {
          throw StateError('Library migration verification failed');
        }
        await txn.insert('metadata', {'key': migrationKey, 'value': '1'});
      });
  }
}

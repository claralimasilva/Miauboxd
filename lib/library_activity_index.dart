import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'library.dart';

/// Transactional projection of the canonical activity history.
class LibraryActivityIndex {
  // The JSON payload remains the canonical, portable representation. The
  // relational projection is rebuilt transactionally on upgrade and writes.
  static Future<void> create(DatabaseExecutor db) async {
    await db.execute(
      'CREATE TABLE library_activity (entry_id TEXT NOT NULL REFERENCES library(id) ON DELETE CASCADE, position INTEGER NOT NULL, at_ms INTEGER NOT NULL, episode INTEGER, minutes INTEGER, label TEXT NOT NULL, PRIMARY KEY(entry_id, position))',
    );
    await db.execute(
      'CREATE INDEX library_activity_date ON library_activity(at_ms)',
    );
    final rows = await db.query('library');
    final batch = db.batch();
    for (final row in rows) {
      final entry = MediaEntry.fromJson(
        jsonDecode(row['payload'] as String) as Map<String, dynamic>,
      );
      _appendActivity(batch, entry);
    }
    await batch.commit(noResult: true);
  }

  static void _appendActivity(Batch batch, MediaEntry entry, {int start = 0}) {
    for (var i = start; i < entry.history.length; i++) {
      final record = entry.history[i];
      batch.insert('library_activity', {
        'entry_id': entry.id,
        'position': i,
        'at_ms': record.at.millisecondsSinceEpoch,
        'episode': record.episode,
        'minutes': record.minutes,
        'label': record.label,
      });
    }
  }

  static void update(Batch batch, MediaEntry entry, {String? oldPayload}) {
    final oldHistory = oldPayload == null
        ? const <dynamic>[]
        : (jsonDecode(oldPayload) as Map<String, dynamic>)['history']
                  as List? ??
              const <dynamic>[];
    var prefix = 0;
    while (prefix < oldHistory.length && prefix < entry.history.length) {
      if (jsonEncode(oldHistory[prefix]) !=
          jsonEncode(entry.history[prefix].toJson())) {
        break;
      }
      prefix++;
    }
    if (prefix == oldHistory.length && prefix == entry.history.length) return;
    batch.delete(
      'library_activity',
      where: 'entry_id = ? AND position >= ?',
      whereArgs: [entry.id, prefix],
    );
    _appendActivity(batch, entry, start: prefix);
  }

}

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:sqflite/sqflite.dart';

/// Which copy of the account payload a row holds.
enum CloudCopy {
  /// Last state confirmed on both sides, the common ancestor of a merge.
  base,

  /// This device's library at its last unconfirmed upload.
  sent,
}

/// Full payload copies used by the account sync, scoped by user.
///
/// Kept in its own file. The library must keep opening in an earlier version of
/// the app, so its schema does not change for this, and the cache database is
/// disposable while these copies are not.
class CloudSyncStore {
  static DatabaseFactory? _factory;
  static String? _path;
  static Future<Database>? _opening;

  /// Android reads at most about 2 MB per row.
  static const _partSize = 512 * 1024;

  /// Another browser tab may still depend on a slightly older base.
  static const _keptBases = 3;

  @visibleForTesting
  static Future<void> configure({
    DatabaseFactory? factory,
    String? path,
  }) async {
    final opening = _opening;
    _opening = null;
    _factory = factory;
    _path = path;
    try {
      await (await opening)?.close();
    } catch (_) {
      // It never opened.
    }
  }

  static DatabaseFactory get _backend => _factory ?? databaseFactory;
  static Future<String> _databasePath() async =>
      _path ?? '${await _backend.getDatabasesPath()}/miauboxd-sync.db';

  static Future<Database> _open() async {
    final opening = _opening ??= Future(
      () async => _backend.openDatabase(
        await _databasePath(),
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute(
            'CREATE TABLE copy (owner TEXT NOT NULL, kind TEXT NOT NULL, '
            'digest TEXT NOT NULL, basis TEXT NOT NULL, part INTEGER NOT NULL, '
            'data BLOB NOT NULL, PRIMARY KEY (owner, kind, digest, part))',
          ),
        ),
      ),
    );
    try {
      return await opening;
    } catch (_) {
      if (identical(_opening, opening)) _opening = null;
      rethrow;
    }
  }

  /// Fails if copies cannot be stored on this device.
  static Future<void> prepare() => _open();

  /// Stores a whole copy or nothing. The base named by [basis] is kept, so it
  /// survives an interruption right after this.
  static Future<void> write(
    String owner,
    CloudCopy kind,
    String digest,
    String payload, {
    String basis = '',
  }) async {
    final bytes = utf8.encode(payload);
    final isBase = kind == CloudCopy.base;
    await (await _open()).transaction((txn) async {
      await txn.delete(
        'copy',
        where: 'owner = ? AND kind = ?${isBase ? ' AND digest = ?' : ''}',
        whereArgs: [owner, kind.name, if (isBase) digest],
      );
      for (var start = 0; start < bytes.length; start += _partSize) {
        await txn.insert('copy', {
          'owner': owner,
          'kind': kind.name,
          'digest': digest,
          'basis': basis,
          'part': start ~/ _partSize,
          'data': bytes.sublist(start, min(start + _partSize, bytes.length)),
        });
      }
      await txn.rawDelete(
        'DELETE FROM copy WHERE owner = ? AND kind = ? AND digest <> ? '
        'AND digest NOT IN (SELECT digest FROM copy WHERE owner = ? '
        'AND kind = ? GROUP BY digest ORDER BY MAX(rowid) DESC LIMIT ?)',
        [owner, kind.name, basis, owner, kind.name, _keptBases],
      );
    });
    await _flush();
  }

  /// The copy with [digest], or the one made on top of [basis].
  static Future<String?> read(
    String owner,
    CloudCopy kind, {
    String? digest,
    String? basis,
  }) async {
    final rows = await (await _open()).query(
      'copy',
      columns: ['data'],
      where:
          'owner = ? AND kind = ?'
          '${digest == null ? '' : ' AND digest = ?'}'
          '${basis == null ? '' : ' AND basis = ?'}',
      whereArgs: [owner, kind.name, ?digest, ?basis],
      orderBy: 'part',
    );
    if (rows.isEmpty) return null;
    final bytes = BytesBuilder(copy: false);
    for (final row in rows) {
      bytes.add(row['data'] as Uint8List);
    }
    return utf8.decode(bytes.takeBytes());
  }

  static Future<void> remove(String owner, [CloudCopy? kind]) async {
    await (await _open()).delete(
      'copy',
      where: 'owner = ?${kind == null ? '' : ' AND kind = ?'}',
      whereArgs: [owner, ?kind?.name],
    );
    await _flush();
  }

  /// Erases the copies of every account, even if the file cannot be opened.
  static Future<void> clear() async {
    try {
      await (await _open()).delete('copy');
      await _flush();
    } catch (_) {
      _opening = null;
      await _backend.deleteDatabase(await _databasePath());
      // A deletion that failed silently must not be reported as done.
      await (await _open()).delete('copy');
      await _flush();
    }
  }

  /// IndexedDB receives a commit in the background. Reading database bytes
  /// waits for it; the missing file keeps that wait from copying anything.
  static Future<void> _flush() async {
    if (!kIsWeb) return;
    try {
      await _backend.readDatabaseBytes('${await _databasePath()}-flush');
    } catch (_) {
      // Expected: only the wait before opening the file matters.
    }
  }
}

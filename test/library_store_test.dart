import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';
import 'package:miauboxd/library_repository.dart';
import 'package:miauboxd/library_store.dart';
import 'package:miauboxd/statistics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'migration preserves complete entries and never reimports deleted data',
    () async {
      final entry = MediaEntry(
        id: 'mal:12',
        title: 'Anime',
        kind: MediaKind.anime,
        total: 12,
        favorite: true,
        favoriteEpisodes: {2},
        subRatings: {'episode:2': 4.5},
        subReviews: {'episode:2': 'Review'},
        subEmotions: {'episode:2': 'happy'},
      )..setEpisodeWatched(2, true, at: DateTime.utc(2026, 1, 1), minutes: 24);
      final game = MediaEntry(
        id: 'steam:1',
        title: 'Game',
        kind: MediaKind.game,
        steamAppId: 1,
        steamMinutes: 120,
      );
      final raw = encodeLibrary([entry, game]);
      SharedPreferences.setMockInitialValues({'library_v1': raw});
      final prefs = await SharedPreferences.getInstance();
      final store = await LibraryStore.open(
        prefs,
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      expect(encodeLibrary(await store.read()), raw);
      entry.favorite = false;
      expect(await store.save([entry, game]), isTrue);
      expect((await store.read()).first.favorite, isFalse);
      expect(await store.save([game]), isTrue);
      expect((await store.read()).single.id, 'steam:1');
      expect(await store.save([]), isTrue);
      expect(await store.read(), isEmpty);
      expect(prefs.getString('library_v1'), raw);
      expect(
        await store.db.query(
          'metadata',
          where: 'key = ?',
          whereArgs: [LibraryStore.migrationKey],
        ),
        hasLength(1),
      );
    },
  );

  test(
    'record incarnation survives edits and differs after recreation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = await LibraryStore.open(
        prefs,
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      final repository = LibraryRepository(prefs, store: store);
      MediaEntry newEntry() => MediaEntry(
        id: 'comic:1',
        title: 'Synthetic comic',
        kind: MediaKind.book,
      );
      final entry = newEntry();
      final legacy = LibraryBackup.encode([entry]);
      expect(await repository.save([entry]), isTrue);
      final original = (await store.read()).single;
      expect(original.incarnationId, isNotNull);
      final updated = newEntry()..favorite = true;
      expect(updated.incarnationId, isNull);
      expect(await repository.saveEntry([original], 0, updated), isTrue);
      expect(updated.incarnationId, original.incarnationId);
      final saved = (await store.read()).single;
      expect(saved.incarnationId, original.incarnationId);
      expect(saved.favorite, isTrue);

      expect(await repository.save([]), isTrue);
      expect(await repository.save([newEntry()]), isTrue);
      final recreated = (await store.read()).single;
      expect(recreated.incarnationId, isNot(equals(original.incarnationId)));
      expect(recreated.id, original.id);
      final staleDraft = newEntry()..favorite = true;
      expect(await repository.saveEntry([original], 0, staleDraft), isFalse);
      expect((await store.read()).single.toJson(), recreated.toJson());

      final restored = LibraryBackup.decode(legacy);
      expect(
        await repository.save(restored, assignIncarnations: false),
        isTrue,
      );
      expect((await store.read()).single.incarnationId, isNull);
      expect((await store.read()).single.title, original.title);
    },
  );

  test('invalid legacy data is not replaced by an empty library', () async {
    SharedPreferences.setMockInitialValues({'library_v1': 'invalid'});
    final prefs = await SharedPreferences.getInstance();
    await expectLater(
      LibraryStore.open(
        prefs,
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(prefs.getString('library_v1'), 'invalid');
  });
  test('individual save preserves other rows and ordering', () async {
    final a = MediaEntry(id: 'a', title: 'A', kind: MediaKind.film);
    final b = MediaEntry(id: 'b', title: 'B', kind: MediaKind.game);
    SharedPreferences.setMockInitialValues({
      'library_v1': encodeLibrary([a, b]),
    });
    final prefs = await SharedPreferences.getInstance();
    final store = await LibraryStore.open(
      prefs,
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    a.favorite = true;
    expect(await store.saveEntry(a), isTrue);
    final rows = await store.read();
    expect(rows.map((row) => row.id), ['a', 'b']);
    expect(rows.first.favorite, isTrue);
    expect(rows.last.toJson(), b.toJson());
    expect(
      await store.saveEntry(
        MediaEntry(id: 'missing', title: 'Missing', kind: MediaKind.film),
      ),
      isFalse,
    );
    expect(await store.read(), hasLength(2));
  });
  test(
    'non-preloaded store replaces previous rows without resurrecting them',
    () async {
      final a = MediaEntry(id: 'a', title: 'A', kind: MediaKind.film);
      final b = MediaEntry(id: 'b', title: 'B', kind: MediaKind.film);
      SharedPreferences.setMockInitialValues({
        'library_v1': encodeLibrary([a, b]),
      });
      final store = await LibraryStore.open(
        await SharedPreferences.getInstance(),
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
        preload: false,
      );
      addTearDown(store.close);
      expect(await store.save([b]), isTrue);
      expect((await store.read()).map((e) => e.id), ['b']);
    },
  );
  test('queued reads observe earlier writes', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LibraryStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    final entry = MediaEntry(id: 'a', title: 'A', kind: MediaKind.film);
    final write = store.save([entry]);
    final read = store.read();
    expect(await write, isTrue);
    expect((await read).single.id, 'a');
  });
  test('activity index tracks saved history, edits and deletion', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LibraryStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    final start = DateTime.utc(2026, 1, 1);
    final end = DateTime.utc(2026, 2, 1);
    final entry = MediaEntry(
      id: 'film:1',
      title: 'Film',
      kind: MediaKind.film,
      history: [ActivityRecord(start, null, 'Assistido', minutes: 90)],
    );
    expect(await store.save([entry]), isTrue);
    expect(await store.activityCount(start, end), 1);
    entry.history.add(ActivityRecord(end, null, 'Reassistido'));
    expect(await store.saveEntry(entry), isTrue);
    expect(await store.activityCount(start, end), 1);
    expect(await store.activityCount(start, DateTime.utc(2027)), 2);
    expect(encodeLibrary(await store.read()), encodeLibrary([entry]));
    expect(await store.save([]), isTrue);
    expect(await store.activityCount(start, DateTime.utc(2027)), 0);
  });

  test('upgrading schema v1 preserves existing history and metadata', () async {
    final directory = await Directory.systemTemp.createTemp('miau_migration_');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/library.db';
    final entry = MediaEntry(
      id: 'game:1',
      title: 'Game',
      kind: MediaKind.game,
      history: [ActivityRecord(DateTime.utc(2026), null, 'Jogou', minutes: 60)],
    );
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE library (id TEXT PRIMARY KEY, position INTEGER NOT NULL, kind TEXT NOT NULL, status TEXT NOT NULL, favorite INTEGER NOT NULL, payload TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        },
      ),
    );
    await old.insert('library', {
      'id': entry.id,
      'position': 0,
      'kind': entry.kind.name,
      'status': entry.status.name,
      'favorite': 0,
      'payload': jsonEncode(entry.toJson()),
    });
    await old.insert('metadata', {
      'key': LibraryStore.migrationKey,
      'value': '1',
    });
    await old.close();
    SharedPreferences.setMockInitialValues({});
    final store = await LibraryStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: path,
    );
    addTearDown(store.close);
    expect(encodeLibrary(await store.read()), encodeLibrary([entry]));
    expect(
      await store.activityCount(DateTime.utc(2026), DateTime.utc(2027)),
      1,
    );
  });
  test(
    'indexed statistics match canonical history and reject stale revisions',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LibraryStore.open(
        await SharedPreferences.getInstance(),
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      );
      addTearDown(store.close);
      final entry = MediaEntry(
        id: 'series:1',
        title: 'Series',
        kind: MediaKind.series,
        rating: 4.5,
        history: [
          ActivityRecord(DateTime(2025, 12, 31), 1, 'Assistido', minutes: 20),
          ActivityRecord(DateTime(2026, 1, 1), 2, 'Assistido', minutes: 25),
          ActivityRecord(DateTime(2026, 1, 1), 2, 'Assistido', minutes: 25),
        ],
      );
      expect(await store.save([entry]), isTrue);
      final revision = store.revision;
      final positions = await store.activityPositions(
        DateTime(2026),
        DateTime(2027),
        expectedRevision: revision,
      );
      final indexed = StatisticsCache([
        entry,
      ], historyPositions: positions).forPeriod(2026);
      final canonical = StatisticsCache([entry]).forPeriod(2026);
      expect(indexed.activities, canonical.activities);
      expect(indexed.watchedMinutes, canonical.watchedMinutes);
      expect(indexed.frequency, canonical.frequency);
      expect(
        indexed.ranked.map((row) => row.id),
        canonical.ranked.map((row) => row.id),
      );
      entry.favorite = true;
      expect(await store.saveEntry(entry), isTrue);
      await expectLater(
        store.activityPositions(
          DateTime(2026),
          DateTime(2027),
          expectedRevision: revision,
        ),
        throwsStateError,
      );
    },
  );
  test('read-only diagnostics report SQLite integrity and activity counts without modifying works', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await LibraryStore.open(
      await SharedPreferences.getInstance(),
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    addTearDown(store.close);
    final entry = MediaEntry(
      id: 'series:health',
      title: 'Test',
      kind: MediaKind.series,
      total: 2,
    )..setEpisodeWatched(1, true, at: DateTime.utc(2026));
    expect(await store.save([entry]), isTrue);
    final revision = store.revision;
    final health = await store.inspectHealth();
    expect(health['schema'], 2);
    expect(health['integrityOk'], isTrue);
    expect(health['foreignKeyViolations'], 0);
    expect(health['works'], 1);
    expect(health['activities'], 1);
    expect(store.revision, revision);
    expect(encodeLibrary(await store.read()), encodeLibrary([entry]));
  });
}

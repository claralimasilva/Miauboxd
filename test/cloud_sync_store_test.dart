import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cloud_sync_store.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const uid = 'store-fixture';

MediaEntry film(String id, {double rating = 0, String synopsis = ''}) =>
    MediaEntry(
      id: id,
      title: id,
      kind: MediaKind.film,
      rating: rating,
      synopsis: synopsis,
    );

/// Stops the app at a chosen preference write.
class InterruptedPrefs implements SharedPreferences {
  InterruptedPrefs(this.prefs, this.remaining);
  final SharedPreferences prefs;
  int remaining;

  Future<bool> _write(Future<bool> Function() action) {
    if (remaining-- <= 0) throw StateError('interrupted');
    return action();
  }

  @override
  Set<String> getKeys() => prefs.getKeys();
  @override
  bool? getBool(String key) => prefs.getBool(key);
  @override
  int? getInt(String key) => prefs.getInt(key);
  @override
  String? getString(String key) => prefs.getString(key);
  @override
  List<String>? getStringList(String key) => prefs.getStringList(key);
  @override
  Future<bool> setBool(String key, bool value) =>
      _write(() => prefs.setBool(key, value));
  @override
  Future<bool> setInt(String key, int value) =>
      _write(() => prefs.setInt(key, value));
  @override
  Future<bool> setString(String key, String value) =>
      _write(() => prefs.setString(key, value));
  @override
  Future<bool> remove(String key) => _write(() => prefs.remove(key));
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory temp;
  var files = 0;

  Future<void> useStore(String path) =>
      CloudSyncStore.configure(factory: databaseFactoryFfi, path: path);
  Future<void> useBrokenStore() => useStore('/proc/unavailable/sync.db');

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('miau-sync-store');
    await useStore('${temp.path}/sync-${files++}.db');
    FlutterSecureStorage.setMockInitialValues({
      MiauCloud.sessionKey: jsonEncode({
        'user': {'id': uid},
        'access_token': 'fictional-access',
        'refresh_token': 'fictional-refresh',
        'local_expiry': DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      }),
    });
  });
  tearDown(() async {
    await CloudSyncStore.configure();
    await temp.delete(recursive: true);
  });

  Future<SharedPreferences> preferences([
    Map<String, Object> values = const {},
  ]) async {
    SharedPreferences.setMockInitialValues({
      cloudAutoKey: true,
      cloudLocalOwnerKey: uid,
      ...values,
    });
    return SharedPreferences.getInstance();
  }

  /// State written by the previous version: everything in the preferences.
  Future<(SharedPreferences, Map<String, dynamic>)> legacy([
    Map<String, Object> values = const {},
  ]) async {
    final prefs = await preferences(values);
    final base = {
      ...cloudPayload([film('a', synopsis: 'ação ✨')], prefs),
      cloudUnsentKey: ['discover_hidden_works_v1'],
    };
    await prefs.setString(cloudBaseKey(uid), jsonEncode(base));
    await prefs.setString(cloudDigestKey(uid), cloudDigest(base));
    await prefs.setInt(cloudRevisionKey(uid), 4);
    return (prefs, base);
  }

  test('the old base moves to SQLite with its local markers', () async {
    final (prefs, base) = await legacy();
    await migrateCloudBase(prefs, uid);
    expect(prefs.getString(cloudBaseKey(uid)), isNull);
    expect(await readCloudBase(prefs, uid), base);
    expect(prefs.getInt(cloudRevisionKey(uid)), 4);
  });

  test('a move interrupted anywhere keeps a base and finishes later', () async {
    for (var writes = 0; writes < 3; writes++) {
      await useStore('${temp.path}/sync-move-$writes.db');
      final (prefs, base) = await legacy();
      await migrateCloudBase(InterruptedPrefs(prefs, writes), uid);
      expect(prefs.getString(cloudBaseKey(uid)), isNotNull);
      expect(await readCloudBase(prefs, uid), base, reason: 'stop $writes');
      await migrateCloudBase(prefs, uid);
      expect(prefs.getString(cloudBaseKey(uid)), isNull);
      expect(await readCloudBase(prefs, uid), base);
    }
  });

  test('without SQLite the old copy is used until it works again', () async {
    final (prefs, base) = await legacy();
    final path = '${temp.path}/sync-later.db';
    await useBrokenStore();
    await migrateCloudBase(prefs, uid);
    expect(await readCloudBase(prefs, uid), base);

    final next = cloudPayload([film('b')], prefs);
    await recordCloudSync(prefs, uid, 5, next);
    expect(await readCloudBase(prefs, uid), next);
    expect(prefs.getInt(cloudRevisionKey(uid)), 5);

    await useStore(path);
    await migrateCloudBase(prefs, uid);
    expect(prefs.getString(cloudBaseKey(uid)), isNull);
    expect(await readCloudBase(prefs, uid), next);
  });

  test('a mismatched or damaged copy is never used as a base', () async {
    final (prefs, _) = await legacy();
    await prefs.setString(cloudDigestKey(uid), 'another');
    await migrateCloudBase(prefs, uid);
    expect(await readCloudBase(prefs, uid), isNull);
    await CloudSyncStore.write(uid, CloudCopy.base, 'another', '{broken');
    expect(await readCloudBase(prefs, uid), isNull);
  });

  test('copies above the Android row limit survive a reopen', () async {
    final prefs = await preferences();
    // Multi-byte text also crosses the boundaries between parts.
    final large = cloudPayload([film('a', synopsis: '界✨é' * 400000)], prefs);
    await recordCloudSync(prefs, uid, 1, large);
    final path = '${temp.path}/sync-${files - 1}.db';
    await useStore(path);
    expect(await readCloudBase(prefs, uid), large);
    final db = await databaseFactoryFfi.openDatabase(path);
    final rows = await db.rawQuery(
      'SELECT MAX(LENGTH(data)) AS size FROM copy',
    );
    expect(rows.single['size'], lessThan(1024 * 1024));
  });

  test(
    'recent bases are kept, older ones and other accounts are not mixed',
    () async {
      final prefs = await preferences();
      final payloads = [
        for (var i = 0; i < 6; i++)
          cloudPayload([film('a', rating: i / 2)], prefs),
      ];
      await recordCloudSync(prefs, 'other', 1, payloads.first);
      for (final (i, payload) in payloads.indexed) {
        await recordCloudSync(prefs, uid, i + 1, payload);
      }
      Future<bool> has(String user, int i) async =>
          await CloudSyncStore.read(
            user,
            CloudCopy.base,
            digest: cloudDigest(payloads[i]),
          ) !=
          null;
      expect(
        [for (var i = 0; i < 6; i++) await has(uid, i)],
        [false, false, false, true, true, true],
      );
      expect(await has('other', 0), isTrue);
      await forgetCloudSync(prefs, uid);
      expect(await has(uid, 5), isFalse);
      expect(await readCloudBase(prefs, uid), isNull);
      expect(await has('other', 0), isTrue);
    },
  );

  test('recording interrupted anywhere never overwrites the cloud', () async {
    for (var writes = 0; writes < 10; writes++) {
      await useStore('${temp.path}/sync-record-$writes.db');
      final prefs = await preferences();
      final before = cloudPayload([film('a'), film('b')], prefs);
      await recordCloudSync(prefs, uid, 1, before);

      // The other device rated B; this one received it and stopped while
      // recording, then the person rated A and both sides went on.
      var items = [film('a'), film('b', rating: 4)];
      var server = cloudPayload(items, prefs);
      var revision = 2;
      try {
        await recordCloudSync(
          InterruptedPrefs(prefs, writes),
          uid,
          revision,
          server,
        );
      } catch (_) {
        // The app stopped here.
      }
      expect(await readCloudBase(prefs, uid), isNotNull, reason: '$writes');
      items = [film('a', rating: 3), film('b', rating: 4)];
      final client = MockClient((request) async {
        if (request.url.path.endsWith('backup_upload')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['expected_revision'], revision);
          server = body['snapshot'] as Map<String, dynamic>;
          return http.Response('[{"revision":${++revision}}]', 200);
        }
        if (request.url.path.endsWith('backup_fetch')) {
          return http.Response(
            jsonEncode([
              {'revision': revision, 'payload': server},
            ]),
            200,
          );
        }
        return http.Response('[]', 200);
      });
      await automaticCloudBackup(
        items,
        prefs,
        client: client,
        applyRemote: (payload, _) async {
          items = validateCloudPayload(payload);
          return true;
        },
      );
      expect(
        [for (final e in validateCloudPayload(server)) e.rating],
        [3, 4],
        reason: 'stop $writes',
      );
      expect([for (final e in items) e.rating], [3, 4]);
      expect(prefs.getString(cloudStatusKey), isNot(contains('Mesclar')));
      client.close();
    }
  });

  test('a device-only catalog address still sends the account value', () async {
    const safe = 'https://catalog.example/search?q={titulo}';
    const sensitive = 'https://catalog.example/?token=private';
    final (prefs, _) = await legacy({personalBookCatalogKey: safe});
    await prefs.setString(personalBookCatalogKey, sensitive);
    String? sent() =>
        (cloudPayload([], prefs)['preferences'] as Map)[personalBookCatalogKey]
            as String?;
    expect(sent(), safe);
    await migrateCloudBase(prefs, uid);
    expect(sent(), safe);
    await clearAccountPreferences(prefs);
    await prefs.setString(cloudLocalOwnerKey, 'next-fixture');
    expect(sent(), isNull);
  });

  group('signing out', () {
    test('erases the copies of every account', () async {
      final prefs = await preferences();
      final payload = cloudPayload([film('a')], prefs);
      await recordCloudSync(prefs, uid, 1, payload);
      await clearAccountPreferences(prefs);
      expect(
        await CloudSyncStore.read(
          uid,
          CloudCopy.base,
          digest: cloudDigest(payload),
        ),
        isNull,
      );
      expect(
        prefs.getKeys().where((key) => key.startsWith('miauboxd_cloud_')),
        isEmpty,
      );
      // A new account starts without any base, even with the same library.
      expect(await readCloudBase(prefs, 'next-fixture'), isNull);
    });

    test('is not reported as done while a copy may remain', () async {
      final prefs = await preferences();
      await recordCloudSync(prefs, uid, 1, cloudPayload([film('a')], prefs));
      await useBrokenStore();
      await expectLater(
        clearAccountPreferences(prefs),
        throwsA(isA<CloudFailure>()),
      );
      expect(prefs.getString(cloudLocalOwnerKey), uid);
    });

    test('recovers from a damaged file', () async {
      final prefs = await preferences();
      await recordCloudSync(prefs, uid, 1, cloudPayload([film('a')], prefs));
      final path = '${temp.path}/damaged.db';
      await File(path).writeAsString('not a database' * 1000);
      await useStore(path);
      await clearAccountPreferences(prefs);
      await recordCloudSync(prefs, uid, 1, cloudPayload([film('a')], prefs));
      expect(prefs.getString(cloudBaseKey(uid)), isNull);
      expect(await readCloudBase(prefs, uid), isNotNull);
    });
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/cloud_sync_store.dart';
import 'package:miauboxd/library.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const uid = 'sent-fixture';

MediaEntry film(String id, {double rating = 0, bool favorite = false}) =>
    MediaEntry(
      id: id,
      title: id,
      kind: MediaKind.film,
      rating: rating,
      favorite: favorite,
    );

enum Upload { answered, answerLost, neverArrived }

class Account {
  Map<String, dynamic>? payload;
  int revision = 0, uploads = 0;
  var next = Upload.answered;
  Future<void> Function()? onUpload;

  late final client = MockClient((request) async {
    if (request.url.path.endsWith('backup_fetch')) {
      return http.Response(
        jsonEncode([
          if (payload != null) {'revision': revision, 'payload': payload},
        ]),
        200,
      );
    }
    if (request.url.path.endsWith('backup_upload')) {
      await onUpload?.call();
      final outcome = next;
      next = Upload.answered;
      if (outcome == Upload.neverArrived) return http.Response('{}', 503);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['expected_revision'] != (payload == null ? null : revision)) {
        return http.Response('{}', 409);
      }
      write(body['snapshot'] as Map<String, dynamic>);
      uploads++;
      return outcome == Upload.answerLost
          ? http.Response('{}', 503)
          : http.Response('[{"revision":$revision}]', 200);
    }
    return http.Response('[]', 200);
  });

  void write(Map<String, dynamic> value) {
    payload = jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
    revision++;
  }

  List<MediaEntry> get works => validateCloudPayload(payload!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory temp;
  late SharedPreferences prefs;
  late Account account;
  late List<MediaEntry> items;
  var accepts = true;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('miau-last-sent');
    await CloudSyncStore.configure(
      factory: databaseFactoryFfi,
      path: '${temp.path}/sync.db',
    );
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
    SharedPreferences.setMockInitialValues({
      cloudAutoKey: true,
      cloudLocalOwnerKey: uid,
    });
    prefs = await SharedPreferences.getInstance();
    account = Account();
    items = [film('a'), film('b')];
    accepts = true;
  });
  tearDown(() async {
    await CloudSyncStore.configure();
    await temp.delete(recursive: true);
  });

  Future<void> synced() async {
    final payload = cloudPayload(items, prefs);
    account.write(payload);
    await recordCloudSync(prefs, uid, account.revision, payload);
  }

  Future<void> sync() async {
    await prefs.remove(cloudRetryAtKey(uid));
    await automaticCloudBackup(
      List.of(items),
      prefs,
      client: account.client,
      applyRemote: (payload, digest) async {
        expect(digest, cloudDigest(cloudPayload(items, prefs)));
        if (accepts) items = validateCloudPayload(payload);
        return accepts;
      },
    );
    expect(cloudNeedsDecision(prefs, uid), isFalse);
  }

  /// Another device changes the cloud copy.
  void elsewhere(List<MediaEntry> works) =>
      account.write(cloudPayload(works, prefs));

  List<double> ratings(List<MediaEntry> works) => [
    for (final e in works) e.rating,
  ];

  test('the upload is stored before it leaves and dropped after', () async {
    await synced();
    items = [film('a', rating: 4), film('b')];
    final sent = cloudPayload(items, prefs);
    account.onUpload = () async {
      final stored = await readCloudLastSent(prefs, uid);
      expect(cloudDigest(stored!), cloudDigest(sent));
    };
    await sync();
    expect(account.uploads, 1);
    expect(await readCloudLastSent(prefs, uid), isNull);
  });

  test('a lost answer does not conflict with later edits', () async {
    await synced();
    items = [film('a', rating: 4), film('b')];
    account.next = Upload.answerLost;
    await sync();
    expect(ratings(account.works), [4, 0]);
    // The same field again, and one the first upload did not touch.
    items = [film('a', rating: 5), film('b', rating: 1)];
    await sync();
    expect(ratings(account.works), [5, 1]);
    expect(ratings(items), [5, 1]);
    expect(await readCloudLastSent(prefs, uid), isNull);
  });

  test('undoing an edit whose answer was lost still counts', () async {
    await synced();
    items = [film('a', rating: 4), film('b')];
    account.next = Upload.answerLost;
    await sync();
    items = [film('a'), film('b')];
    await sync();
    expect(ratings(items), [0, 0]);
    expect(ratings(account.works), [0, 0]);
  });

  test('another device may build on the unconfirmed upload', () async {
    await synced();
    items = [film('a', rating: 4), film('b')];
    account.next = Upload.answerLost;
    await sync();
    elsewhere([film('a', rating: 4, favorite: true), film('b', rating: 2)]);
    items = [film('a', rating: 5), film('b')];
    await sync();
    for (final works in [items, account.works]) {
      expect(ratings(works), [5, 2]);
      expect(works.first.favorite, isTrue);
    }
  });

  test('an upload that never arrived is sent again', () async {
    await synced();
    items = [film('a', rating: 4), film('b')];
    account.next = Upload.neverArrived;
    await sync();
    elsewhere([film('a'), film('b', rating: 2)]);
    items = [film('a', rating: 3), film('b')];
    await sync();
    expect(ratings(account.works), [3, 2]);
    expect(ratings(items), [3, 2]);
  });

  test('a merge refused here is finished without undoing the other', () async {
    await synced();
    elsewhere([film('a'), film('b', rating: 2)]);
    items = [film('a', rating: 4), film('b')];
    accepts = false;
    await sync();
    expect(ratings(account.works), [4, 2]);
    expect(ratings(items), [4, 0]);

    // B was never received here, so its old value is not an edit.
    items = [film('a', rating: 5), film('b')];
    accepts = true;
    await sync();
    expect(ratings(account.works), [5, 2]);
    expect(ratings(items), [5, 2]);
  });

  test(
    'an item removed elsewhere after a refused merge stays removed',
    () async {
      items = [film('a')];
      await synced();
      elsewhere([film('a', rating: 2)]);
      items = [film('a'), film('new')];
      accepts = false;
      await sync();
      expect(account.works, hasLength(2));
      // The other device received the new work and removed it.
      elsewhere([film('a', rating: 2)]);
      accepts = true;
      await sync();
      expect(items.map((e) => e.id), ['a']);
      expect(ratings(items), [2]);
    },
  );

  test('a merge with a lost answer survives another failed upload', () async {
    await synced();
    elsewhere([film('a'), film('b', rating: 2)]);
    items = [film('a', rating: 4), film('b')];
    account.next = Upload.answerLost;
    await sync();
    items = [film('a', rating: 5), film('b')];
    account.next = Upload.neverArrived;
    await sync();
    items = [film('a', rating: 3), film('b')];
    await sync();
    expect(ratings(items), [3, 2]);
    expect(ratings(account.works), [3, 2]);
  });

  test('a first backup with a lost answer is recognized', () async {
    await markFirstCloudBackupPending(prefs, uid);
    account.next = Upload.answerLost;
    await sync();
    expect(prefs.getInt(cloudRevisionKey(uid)), isNull);
    items = [film('a', rating: 4), film('b')];
    await sync();
    expect(ratings(account.works), [4, 0]);
    expect(prefs.getInt(cloudRevisionKey(uid)), 2);
  });

  test('it belongs to one account and is erased when signing out', () async {
    await synced();
    items = [film('a', rating: 4), film('b')];
    account.next = Upload.answerLost;
    await sync();
    expect(await readCloudLastSent(prefs, uid), isNotNull);
    expect(await readCloudLastSent(prefs, 'other-fixture'), isNull);
    // Useless once another base is current, even if it was not erased.
    final digest = prefs.getString(cloudDigestKey(uid))!;
    await prefs.setString(cloudDigestKey(uid), 'another');
    expect(await readCloudLastSent(prefs, uid), isNull);
    await prefs.setString(cloudDigestKey(uid), digest);

    await clearAccountPreferences(prefs);
    expect(
      await CloudSyncStore.read(uid, CloudCopy.sent, basis: digest),
      isNull,
    );
  });
}

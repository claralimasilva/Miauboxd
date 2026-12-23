import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/artist_favorites.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/discover_hidden.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

const uid = 'sync-fixture';
const unknownToOldApp = [artistFavoritesKey, discoverHiddenKey];

MediaEntry film(String id, {double rating = 0}) =>
    MediaEntry(id: id, title: id, kind: MediaKind.film, rating: rating);

String favorites(List<int> ids, {Set<int> removed = const {}}) => jsonEncode([
  for (final id in ids)
    ArtistFavorite(
      ArtistCredit(
        id: 'tmdb:person:$id',
        name: 'Artista $id',
        role: ArtistRole.actor,
      ),
      removed: removed.contains(id),
    ).toJson(),
]);

String hidden(List<int> ids) => jsonEncode([
  for (final id in ids)
    HiddenDiscoverWork.fromEntry(film('tmdb:movie:$id')).toJson(),
]);

Set<String> ids(String? raw) => {
  for (final row in jsonDecode(raw ?? '[]') as List)
    if ((row as Map)['removed'] != true) row['id'] as String,
};

Map<String, dynamic> copy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

Map<String, dynamic> withoutKeys(
  Map<String, dynamic> payload, [
  List<String> keys = unknownToOldApp,
]) {
  final result = copy(payload);
  (result['preferences'] as Map).removeWhere((key, _) => keys.contains(key));
  return result;
}

class Server {
  int revision = 0;
  Map<String, dynamic>? payload;
  int uploads = 0;

  late final client = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('backup_fetch')) {
      return http.Response(
        jsonEncode([
          if (payload != null) {'revision': revision, 'payload': payload},
        ]),
        200,
      );
    }
    if (path.endsWith('backup_upload')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['expected_revision'] != (payload == null ? null : revision)) {
        return http.Response('{}', 409);
      }
      write(Map<String, dynamic>.from(body['snapshot'] as Map));
      return http.Response('[{"revision":$revision}]', 200);
    }
    if (path == '/rest/v1/miau_backups') {
      return http.Response('[{"revision":$revision}]', 200);
    }
    return http.Response('[]', 200);
  });

  void write(Map<String, dynamic> next) {
    expect(next.keys.toSet().difference({cloudWriterKey, cloudRebuiltKey}), {
      'library',
      'preferences',
    });
    payload = copy(next);
    revision++;
    uploads++;
  }

  Map<String, dynamic> get preferences =>
      payload!['preferences'] as Map<String, dynamic>;
}

/// Runs the real sync code, applying incoming data as the library screen does.
class CurrentDevice {
  CurrentDevice(this.server, this.prefs, this.items);
  final Server server;
  final SharedPreferences prefs;
  List<MediaEntry> items;
  bool accept = true;

  Future<void> sync() => automaticCloudBackup(
    List.of(items),
    prefs,
    client: server.client,
    revisionCheckFirst: true,
    applyRemote: (payload, digest) async {
      if (!accept || cloudDigest(cloudPayload(items, prefs)) != digest) {
        return false;
      }
      items = validateCloudPayload(payload);
      await restoreCloudExtras(payload, prefs);
      return true;
    },
  );

  String? get status => prefs.getString(cloudStatusKey);
}

/// The previous protocol: ignores what it does not know, then treats its own
/// smaller payload as a new local edit and sends it.
class OldDevice {
  OldDevice(this.server, this.items, this.preferences);
  final Server server;
  List<MediaEntry> items;
  Map<String, dynamic> preferences;
  int? revision;
  String? digest;

  Map<String, dynamic> get payload {
    final result = withoutKeys(
      cloudPayload(items, _empty)..['preferences'] = preferences,
    );
    // A field added to works after this version was released.
    for (final row in (result['library'] as Map)['entries'] as List) {
      (row as Map).remove('gameHundredPercent');
    }
    return result;
  }

  static late SharedPreferences _empty;

  void sync() {
    final remote = server.payload!;
    if (server.revision != revision) {
      if (digest != null && cloudDigest(payload) != digest) return; // conflict
      items = validateCloudPayload(remote);
      preferences = withoutKeys(remote)['preferences'] as Map<String, dynamic>;
      revision = server.revision;
      digest = cloudDigest(remote);
    } else if (cloudDigest(payload) != digest) {
      server.write(payload);
      revision = server.revision;
      digest = cloudDigest(payload);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  setUp(() async {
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
    SharedPreferences.setMockInitialValues({});
    OldDevice._empty = await SharedPreferences.getInstance();
  });

  /// A device already in sync with the server.
  Future<CurrentDevice> device(
    Server server,
    List<MediaEntry> items, [
    Map<String, Object> values = const {},
  ]) async {
    final prefs = await preferences(values);
    final payload = cloudPayload(items, prefs);
    if (server.payload == null) server.write(payload);
    await recordCloudSync(prefs, uid, server.revision, payload);
    return CurrentDevice(server, prefs, items);
  }

  final personal = <String, Object>{
    artistFavoritesKey: favorites([1, 2]),
    discoverHiddenKey: hidden([7]),
  };

  void expectPersonal(CurrentDevice device) {
    expect(ids(device.prefs.getString(artistFavoritesKey)), {
      'tmdb:person:1',
      'tmdb:person:2',
    });
    expect(ids(device.prefs.getString(discoverHiddenKey)), {'tmdb:movie:7'});
  }

  test(
    'restoring keeps every absent key and applies explicit empties',
    () async {
      final prefs = await preferences({
        for (final key in cloudStringKeys)
          key: key == 'miau_rewards_unlocked_v1' ? '{"a":"2026-01-01"}' : '[]',
        ...personal,
        for (final key in cloudListKeys) key: ['a'],
      });
      final before = cloudPayload([], prefs);
      final absent = copy(before)..['preferences'] = <String, dynamic>{};
      await restoreCloudExtras(absent, prefs);
      expect(cloudDigest(cloudPayload([], prefs)), cloudDigest(before));

      final empty = copy(before);
      (empty['preferences'] as Map<String, dynamic>).addAll({
        for (final key in cloudStringKeys)
          key: key == 'miau_rewards_unlocked_v1' ? '{}' : '[]',
        for (final key in cloudListKeys) key: <String>[],
      });
      await restoreCloudExtras(empty, prefs);
      expect(emptyAccountLibrary([], prefs), isTrue);
    },
  );

  test('old and current apps settle without a loop or lost data', () async {
    final server = Server();
    final current = await device(server, [film('a'), film('b')], personal);
    final old = OldDevice(server, [], {})..sync();
    for (var round = 0; round < 10; round++) {
      old.sync();
      await current.sync();
    }
    expect(server.uploads, lessThanOrEqualTo(2), reason: 'First + old echo');
    expectPersonal(current);

    // Edits on each side cost a bounded number of uploads and reach the other.
    for (var edit = 1; edit <= 4; edit++) {
      final before = server.uploads;
      final fromOld = edit.isOdd;
      final target = fromOld ? old.items : current.items;
      target[0] = film('a', rating: edit.toDouble());
      for (var round = 0; round < 10; round++) {
        old.sync();
        await current.sync();
      }
      expect(
        server.uploads - before,
        inInclusiveRange(1, 2),
        reason: 'edit $edit',
      );
      expect(old.items[0].rating, edit);
      expect(current.items[0].rating, edit);
      expectPersonal(current);
      expect(current.status, isNot(contains('Mesclar')));
    }
  });

  test('two current devices and an old one also settle', () async {
    final server = Server();
    final one = await device(server, [film('a'), film('b')], personal);
    final two = await device(server, [film('a'), film('b')], personal);
    final old = OldDevice(server, [], {})..sync();
    old.items[0] = film('a', rating: 3);
    for (var round = 0; round < 10; round++) {
      old.sync();
      await one.sync();
      await two.sync();
    }
    expect(server.uploads, lessThanOrEqualTo(3));
    for (final current in [one, two]) {
      expectPersonal(current);
      expect(current.items[0].rating, 3);
    }
  });

  test('a simultaneous local edit merges and sends the missing keys', () async {
    final server = Server();
    final current = await device(server, [film('a'), film('b')], personal);
    server.write(
      withoutKeys(
        cloudPayload([film('a', rating: 4), film('b')], current.prefs),
      ),
    );
    current.items = [film('a'), film('b', rating: 5)];
    await current.sync();
    expect(current.items.map((e) => e.rating), [4, 5]);
    expectPersonal(current);
    expect(ids(server.preferences[artistFavoritesKey] as String?).length, 2);
    expect(ids(server.preferences[discoverHiddenKey] as String?).length, 1);
    final uploads = server.uploads;
    await current.sync();
    expect(server.uploads, uploads);
  });

  test(
    'a favorite added while the cloud lacks the key is still sent',
    () async {
      final server = Server();
      final current = await device(server, [film('a')], personal);
      server.write(withoutKeys(server.payload!));
      await current.prefs.setString(artistFavoritesKey, favorites([1, 2, 3]));
      await current.sync();
      expect(ids(server.preferences[artistFavoritesKey] as String?).length, 3);

      // The following old echo is only registered.
      server.write(withoutKeys(server.payload!));
      final uploads = server.uploads;
      await current.sync();
      await current.sync();
      expect(server.uploads, uploads);
      expect(current.prefs.getInt(cloudRevisionKey(uid)), server.revision);
      expect(ids(current.prefs.getString(artistFavoritesKey)).length, 3);
    },
  );

  test('refused apply keeps local data and finishes later', () async {
    final server = Server();
    final current = await device(server, [film('a')], personal);
    server.write(
      withoutKeys(cloudPayload([film('a', rating: 4)], current.prefs)),
    );
    current.accept = false;
    await current.sync();
    expect(current.items.single.rating, 0);
    current.accept = true;
    await current.sync();
    expect(current.items.single.rating, 4);
    expectPersonal(current);
  });

  test('explicit deletion propagates before and after an old upload', () async {
    for (final oldInBetween in [false, true]) {
      final server = Server();
      final one = await device(server, [film('a')], personal);
      final two = await device(server, [film('a')], personal);
      if (oldInBetween) {
        server.write(withoutKeys(server.payload!));
        await one.sync();
        await two.sync();
      }
      await two.prefs.setString(discoverHiddenKey, '[]');
      await two.prefs.setString(
        artistFavoritesKey,
        favorites([1, 2], removed: {1}),
      );
      await two.sync();
      await one.sync();
      expect(readHiddenDiscover(one.prefs), isEmpty);
      expect(ids(one.prefs.getString(artistFavoritesKey)), {'tmdb:person:2'});
      final uploads = server.uploads;
      await two.sync();
      await one.sync();
      expect(server.uploads, uploads);
    }
  });

  test(
    'a device restored from an old backup cannot erase the others',
    () async {
      final server = Server();
      final one = await device(server, [film('a')], personal);
      server.write(withoutKeys(server.payload!));
      await one.sync();

      // New installation: the cloud has no favorites to restore yet.
      final prefs = await preferences();
      final fresh = CurrentDevice(server, prefs, []);
      expect(
        await restoreEmptyAccount(
          MiauCloud(server.client),
          [],
          prefs,
          user: uid,
          restore: (next) async {
            fresh.items = next;
            return true;
          },
        ),
        isTrue,
      );
      expect(prefs.getString(artistFavoritesKey), isNull);

      // Its first favorite joins the ones that only the other device has.
      await prefs.setString(artistFavoritesKey, favorites([9]));
      for (var round = 0; round < 4; round++) {
        await fresh.sync();
        await one.sync();
      }
      for (final current in [one, fresh]) {
        expect(ids(current.prefs.getString(artistFavoritesKey)), {
          'tmdb:person:1',
          'tmdb:person:2',
          'tmdb:person:9',
        });
        expect(ids(current.prefs.getString(discoverHiddenKey)), {
          'tmdb:movie:7',
        });
        expect(current.status, isNot(contains('Mesclar')));
      }
      final uploads = server.uploads;
      await fresh.sync();
      await one.sync();
      expect(server.uploads, uploads);
    },
  );

  test('a favorite missed between two uploads is not a deletion', () async {
    final server = Server();
    final one = await device(server, [film('a')], personal);
    final two = await device(server, [film('a')], personal);
    await one.prefs.setString(artistFavoritesKey, favorites([1, 2, 3]));
    await one.sync();
    server.write(withoutKeys(server.payload!));
    // This device never saw favorite 3 and sends its own list.
    await two.prefs.setString(artistFavoritesKey, favorites([1, 2, 4]));
    await two.sync();
    for (final current in [one, two]) {
      await current.sync();
      expect(ids(current.prefs.getString(artistFavoritesKey)), {
        for (var id = 1; id <= 4; id++) 'tmdb:person:$id',
      });
    }
  });

  test('a merge never invents an empty value nobody sent', () async {
    final prefs = await preferences();
    final base = cloudPayload([film('a'), film('b')], prefs);
    final merged = CloudMergePlan(
      cloudPayload([film('a', rating: 1), film('b')], prefs),
      cloudPayload([film('a'), film('b', rating: 2)], prefs),
      base: base,
    ).resolve(const {}, remotePreferences: false);
    expect(merged['preferences'], isEmpty);
  });

  test('an updated device recovers keys still present in the cloud', () async {
    final server = Server();
    final source = await device(server, [film('a')], personal);
    final prefs = await preferences();
    await recordCloudSync(prefs, uid, server.revision, server.payload!);
    final updated = CurrentDevice(server, prefs, List.of(source.items));
    await updated.sync();
    expectPersonal(updated);
    expect(server.uploads, 1, reason: 'Never uploads the smaller copy');
    await updated.sync();
    expect(server.uploads, 1);
  });

  group('accounts', () {
    test('logout sends preferences that only this device still has', () async {
      final server = Server();
      final current = await device(server, [film('a')], personal);
      server.write(withoutKeys(server.payload!));
      await current.sync();
      await protectBeforeLogout(
        MiauCloud(server.client),
        current.items,
        current.prefs,
        user: uid,
      );
      expect(ids(server.preferences[artistFavoritesKey] as String?).length, 2);
      expect(ids(server.preferences[discoverHiddenKey] as String?).length, 1);
      final uploads = server.uploads;
      await protectBeforeLogout(
        MiauCloud(server.client),
        current.items,
        current.prefs,
        user: uid,
      );
      expect(server.uploads, uploads);
    });

    test('logout joins, not replaces, favorites from a fresh device', () async {
      final server = Server();
      final current = await device(server, [film('a')], personal);
      server.write(withoutKeys(server.payload!));
      await current.sync();
      final other = copy(server.payload!);
      (other['preferences'] as Map)[artistFavoritesKey] = favorites([9]);
      server.write(other);
      await protectBeforeLogout(
        MiauCloud(server.client),
        current.items,
        current.prefs,
        user: uid,
      );
      expect(ids(server.preferences[artistFavoritesKey] as String?).length, 3);
    });

    test('the next account receives nothing from the previous one', () async {
      const catalog = 'https://catalog.example/search?q={titulo}';
      final server = Server();
      final first = await device(
        server,
        [film('a')],
        {...personal, personalBookCatalogKey: catalog},
      );
      await clearAccountPreferences(first.prefs);

      FlutterSecureStorage.setMockInitialValues({
        MiauCloud.sessionKey: jsonEncode({
          'user': {'id': 'second-fixture'},
          'access_token': 'fictional-access',
          'refresh_token': 'fictional-refresh',
          'local_expiry': DateTime.now()
              .add(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      });
      final second = Server()
        ..write(withoutKeys(cloudPayload([film('z')], OldDevice._empty)));
      final restored = await restoreEmptyAccount(
        MiauCloud(second.client),
        [],
        first.prefs,
        user: 'second-fixture',
        restore: (_) async => true,
      );
      expect(restored, isTrue);
      expect(cloudPayload([], first.prefs)['preferences'], isEmpty);
    });

    test('a library that was never linked is not used to fill gaps', () async {
      final server = Server()
        ..write(withoutKeys(cloudPayload([film('a')], OldDevice._empty)));
      SharedPreferences.setMockInitialValues({cloudAutoKey: true, ...personal});
      final prefs = await SharedPreferences.getInstance();
      final guest = CurrentDevice(server, prefs, [film('a')]);
      await guest.sync();
      expect(server.uploads, 1);
      expect(prefs.getString(cloudLocalOwnerKey), isNull);
      expect(guest.status, contains('Mesclar dispositivos'));
    });

    test('replacing another origin clears absent preferences', () async {
      final prefs = await preferences(personal);
      final remote = receiveCloudPayload(
        withoutKeys(cloudPayload([film('a')], prefs)),
      );
      await restoreCloudExtras(remote, prefs, replaceAll: true);
      expect(prefs.getString(artistFavoritesKey), isNull);
      expect(prefs.getString(discoverHiddenKey), isNull);
    });
  });
}

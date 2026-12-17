import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/artist_catalog.dart';
import 'package:miauboxd/artist_favorites.dart';
import 'package:miauboxd/cloud_backup.dart';

const a = ArtistCredit(
  id: 'tmdb:person:42',
  name: 'Alex',
  role: ArtistRole.actor,
);
const b = ArtistCredit(
  id: 'anilist:staff:42',
  name: 'Alex',
  role: ArtistRole.voiceActor,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'offline favorites distinguish provider identities and retain removals',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final store = ArtistFavoriteStore(prefs);
      expect(await store.set(a, true), isTrue);
      expect(await store.set(b, true), isTrue);
      expect(await store.set(a, false), isTrue);
      expect(ArtistFavoriteStore(prefs).favorites.map((c) => c.id), [b.id]);
      expect(
        store.read().firstWhere((r) => r.credit.id == a.id).removed,
        isTrue,
      );
      expect(await store.set(a, true, allowed: () async => false), isFalse);
      expect(store.contains(a.id), isFalse);
    },
  );

  test('backup restores favorites and clears them on logout', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = ArtistFavoriteStore(prefs);
    await store.set(a, true);
    final payload = cloudPayload([], prefs);
    expect(validateCloudPayload(payload), isEmpty);
    await clearAccountPreferences(prefs);
    expect(store.favorites, isEmpty);
    await restoreCloudExtras(payload, prefs);
    expect(store.contains(a.id), isTrue);
    await clearAccountPreferences(prefs);
    expect(prefs.getString(artistFavoritesKey), isNull);
  });

  test('merge keeps explicit removal even without a common base', () async {
    final prefs = await SharedPreferences.getInstance();
    final store = ArtistFavoriteStore(prefs);
    await store.set(a, true);
    final base = cloudPayload([], prefs);
    await store.set(a, false);
    final local = cloudPayload([], prefs);
    final remote = base;
    for (final common in [null, base]) {
      final plan = CloudMergePlan(local, remote, base: common);
      final merged = plan.resolve({}, remotePreferences: false);
      final raw = (merged['preferences'] as Map)[artistFavoritesKey] as String;
      expect(decodeArtistFavorites(raw).single.removed, isTrue);
    }
  });

  test('reject invalid or duplicate records', () {
    final row = ArtistFavorite(a).toJson();
    expect(
      () => decodeArtistFavorites(jsonEncode([row, row])),
      throwsFormatException,
    );
    expect(
      () => decodeArtistFavorites(
        jsonEncode([
          {...row, 'id': 'invented'},
        ]),
      ),
      throwsFormatException,
    );
  });
}

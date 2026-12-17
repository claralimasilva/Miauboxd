import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/discover_hidden.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final film = MediaEntry(
    id: 'tmdb:movie:42',
    title: 'Filme',
    kind: MediaKind.film,
    externalIds: ['imdb:tt1234567'],
  );
  final alias = MediaEntry(
    id: 'imdb:tt1234567',
    title: 'Outro título',
    kind: MediaKind.film,
  );
  final other = MediaEntry(
    id: 'tmdb:movie:43',
    title: 'Filme',
    kind: MediaKind.film,
  );

  test(
    'hide uses verified IDs, not a title match, and does not modify library',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await hideDiscoverWork(prefs, film);
      expect(isDiscoverHidden(alias, readHiddenDiscover(prefs)), isTrue);
      expect(isDiscoverHidden(other, readHiddenDiscover(prefs)), isFalse);
      expect(film.id, 'tmdb:movie:42');
      await hideDiscoverWork(prefs, alias);
      expect(readHiddenDiscover(prefs), hasLength(1));
      await unhideDiscoverWork(prefs, alias);
      expect(readHiddenDiscover(prefs), isEmpty);
    },
  );

  test(
    'cloud backup roundtrip and merge preserve an explicit unblock',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await hideDiscoverWork(prefs, film);
      final base = cloudPayload([film], prefs);
      await unhideDiscoverWork(prefs, film);
      final local = cloudPayload([film], prefs);
      final merged = CloudMergePlan(
        local,
        base,
        base: base,
      ).resolve({}, remotePreferences: false);
      await restoreCloudExtras(merged, prefs);
      expect(readHiddenDiscover(prefs), isEmpty);
      await restoreCloudExtras(base, prefs);
      expect(isDiscoverHidden(alias, readHiddenDiscover(prefs)), isTrue);
      await clearAccountPreferences(prefs);
      expect(readHiddenDiscover(prefs), isEmpty);
    },
  );

  test('invalid aliases are rejected rather than hiding unrelated works', () {
    expect(
      () => decodeHiddenDiscover(
        '[{"id":"tmdb:movie:42","title":"Filme","kind":"film","aliases":["fake:42"]}]',
      ),
      throwsFormatException,
    );
  });
}

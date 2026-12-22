import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/personal_book_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const address = 'https://catalog.example/search?q={titulo}&lang=pt';
  const another = 'http://192.168.1.10:8743/';
  const third = 'https://catalog.example/other';

  Future<SharedPreferences> prefsWith(String? value) async {
    SharedPreferences.setMockInitialValues({personalBookCatalogKey: ?value});
    return SharedPreferences.getInstance();
  }

  test(
    'private account payload includes a safe catalog and no URL credentials',
    () async {
      var prefs = await prefsWith(address);
      expect(
        (cloudPayload([], prefs)['preferences'] as Map)[personalBookCatalogKey],
        address,
      );
      expect(
        personalBookCatalogCanSync(
          'https://catalog.example/search?access_token=private',
        ),
        isFalse,
      );
      prefs = await prefsWith('https://catalog.example/search?api_key=private');
      expect(
        (cloudPayload([], prefs)['preferences'] as Map).containsKey(
          personalBookCatalogKey,
        ),
        isFalse,
      );
      final invalid = cloudPayload([], prefs);
      (invalid['preferences'] as Map)[personalBookCatalogKey] =
          'https://catalog.example/?secret=private';
      expect(() => validateCloudPayload(invalid), throwsFormatException);
    },
  );

  test(
    'restoration preserves old absence and applies explicit clearing',
    () async {
      final old = cloudPayload([], await prefsWith(null));
      final backup = cloudPayload([], await prefsWith(address));
      final cleared = cloudPayload([], await prefsWith(''));
      final prefs = await prefsWith(another);
      await restoreCloudExtras(old, prefs);
      expect(prefs.getString(personalBookCatalogKey), another);
      await restoreCloudExtras(backup, prefs);
      expect(prefs.getString(personalBookCatalogKey), address);
      await restoreCloudExtras(cleared, prefs);
      expect(prefs.getString(personalBookCatalogKey), '');
    },
  );

  test('a prior confirmed catalog survives an older client and conflicts are explicit', () async {
    final base = cloudPayload([], await prefsWith(address));
    final remoteLegacy = cloudPayload([], await prefsWith(null));
    final local = cloudPayload([], await prefsWith(another));
    final remoteDifferent = cloudPayload([], await prefsWith(third));
    final plan = CloudMergePlan(local, remoteLegacy, base: base);
    expect(plan.conflicts, isEmpty);
    expect(
      (plan.resolve(const {}, remotePreferences: false)['preferences']
          as Map)[personalBookCatalogKey],
      another,
    );
    final conflict = CloudMergePlan(local, remoteDifferent, base: base);
    expect(conflict.conflicts.single, '$personalBookCatalogKey/value');
    expect(
      conflict.label(conflict.conflicts.single),
      'Endereço do catálogo de livros',
    );
    expect(
      (conflict.resolve(
            conflict.conflicts.toSet(),
            remotePreferences: false,
          )['preferences']
          as Map)[personalBookCatalogKey],
      third,
    );
  });

  test('a sensitive local address remains device-only and does not erase the safe backup', () async {
    const sensitive = 'https://catalog.example/?token=private';
    final safe = cloudPayload([], await prefsWith(address));
    final prefs = await prefsWith(sensitive);
    await prefs.setString(cloudLocalOwnerKey, 'fixture');
    await recordCloudSync(prefs, 'fixture', 2, safe);
    expect(
      (cloudPayload([], prefs)['preferences'] as Map)[personalBookCatalogKey],
      address,
    );
    await restoreCloudExtras(safe, prefs);
    expect(prefs.getString(personalBookCatalogKey), sensitive);
  });

  test('account reset removes the synced address so a new account cannot inherit it', () async {
    final prefs = await prefsWith(address);
    await prefs.setString(cloudLocalOwnerKey, 'first');
    await recordCloudSync(prefs, 'first', 2, cloudPayload([], prefs));
    await clearAccountPreferences(prefs);
    expect(prefs.getString(personalBookCatalogKey), isNull);
    expect(prefs.getString(cloudLocalOwnerKey), isNull);
    expect(
      (cloudPayload([], prefs)['preferences'] as Map).containsKey(
        personalBookCatalogKey,
      ),
      isFalse,
    );
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/social_library.dart';
import 'package:miauboxd/social_profiles.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  SocialProfileDraft profile(bool? auto, {bool share = true}) =>
      SocialProfileDraft(
        username: 'miau',
        displayName: 'Miau',
        shareLibrary: share,
        autoSync: auto,
      );

  test(
    'explicit consent activates on a new device only for its bound account',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await SocialLibrary.applyAutoConsent(prefs, 'owner', profile(true));
      expect(prefs.getString(SocialLibrary.autoOwnerKey), isNull);
      await prefs.setString(cloudLocalOwnerKey, 'owner');
      await SocialLibrary.applyAutoConsent(prefs, 'other', profile(true));
      expect(prefs.getString(SocialLibrary.autoOwnerKey), isNull);
      await SocialLibrary.applyAutoConsent(prefs, 'owner', profile(true));
      expect(prefs.getString(SocialLibrary.autoOwnerKey), 'owner');
    },
  );

  test(
    'legacy consent is preserved and explicit privacy disables sync',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cloudLocalOwnerKey, 'owner');
      await SocialLibrary.applyAutoConsent(prefs, 'owner', profile(null));
      expect(prefs.getString(SocialLibrary.autoOwnerKey), isNull);
      await prefs.setString(SocialLibrary.autoOwnerKey, 'owner');
      await SocialLibrary.applyAutoConsent(prefs, 'owner', profile(null));
      expect(prefs.getString(SocialLibrary.autoOwnerKey), 'owner');
      await SocialLibrary.applyAutoConsent(prefs, 'owner', profile(false));
      expect(prefs.getString(SocialLibrary.autoOwnerKey), isNull);
      await SocialLibrary.applyAutoConsent(
        prefs,
        'owner',
        profile(true, share: false),
      );
      expect(prefs.getString(SocialLibrary.autoOwnerKey), isNull);
    },
  );

  test(
    'unchanged local version avoids network scheduling; new changes and withdrawal retry',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cloudLocalOwnerKey, 'owner');
      await SocialLibrary.applyAutoConsent(prefs, 'owner', profile(true));
      await SocialLocalVersion.initialize(prefs, []);
      expect(SocialLibrary.needsAutomaticSync(prefs, 'owner'), isTrue);
      final version = SocialLocalVersion.read(prefs)!;
      await prefs.setString(
        SocialLibrary.syncedLocalKey('owner'),
        version.digest,
      );
      expect(SocialLibrary.needsAutomaticSync(prefs, 'owner'), isFalse);
      await prefs.setBool(
        SocialLibrary.privateWithdrawalPendingKey('owner'),
        true,
      );
      expect(SocialLibrary.needsAutomaticSync(prefs, 'owner'), isTrue);
      await prefs.remove(SocialLibrary.privateWithdrawalPendingKey('owner'));
      await SocialLocalVersion.record(prefs, [
        MediaEntry(id: 'manual', title: 'Film', kind: MediaKind.film),
      ]);
      expect(SocialLibrary.needsAutomaticSync(prefs, 'owner'), isTrue);
      await prefs.setBool(cloudResetPendingKey, true);
      expect(SocialLibrary.needsAutomaticSync(prefs, 'owner'), isFalse);
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/app_updater.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'acceptance survives reopen but never authorizes another version or digest',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      ReleaseUpdate release(String version, String hash) => ReleaseUpdate(
        version,
        '',
        Uri.parse('https://example.invalid/apk'),
        Uri.parse('https://example.invalid/hash'),
        hash,
      );
      final accepted = release('1.0.115', 'a' * 64);
      await AppUpdater.rememberIntent(prefs, accepted);
      expect(AppUpdater.hasIntent(prefs, accepted), true);
      expect(AppUpdater.hasIntent(prefs, release('1.0.116', 'a' * 64)), false);
      expect(AppUpdater.hasIntent(prefs, release('1.0.115', 'b' * 64)), false);
      await AppUpdater.clearIntent(prefs);
      expect(AppUpdater.hasIntent(prefs, accepted), false);
    },
  );
}

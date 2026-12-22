import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/notification_defaults.dart';

void main() {
  test('new installs and undecided upgrades opt in by default', () {
    expect(
      NotificationDefaults.deviceWanted(
        explicitChoice: null,
        legacyDecision: false,
        previouslyRegistered: false,
      ),
      isTrue,
    );
  });

  test('registered upgrade retains consent, old refusal stays disabled', () {
    expect(
      NotificationDefaults.deviceWanted(
        explicitChoice: null,
        legacyDecision: true,
        previouslyRegistered: true,
      ),
      isTrue,
    );
    expect(
      NotificationDefaults.deviceWanted(
        explicitChoice: null,
        legacyDecision: true,
        previouslyRegistered: false,
      ),
      isFalse,
    );
  });

  test('explicit per-account choice wins over migration and registration', () {
    expect(
      NotificationDefaults.deviceWanted(
        explicitChoice: false,
        legacyDecision: false,
        previouslyRegistered: true,
      ),
      isFalse,
    );
    expect(
      NotificationDefaults.deviceWanted(
        explicitChoice: true,
        legacyDecision: true,
        previouslyRegistered: false,
      ),
      isTrue,
    );
  });

  test('visitor, wrong account and master opt-out never reconcile', () {
    for (final (signedIn, matching, master, wanted) in [
      (false, true, true, true),
      (true, false, true, true),
      (true, true, false, true),
      (true, true, true, false),
    ]) {
      expect(
        NotificationDefaults.shouldReconcile(
          signedIn: signedIn,
          matchingAccount: matching,
          masterEnabled: master,
          deviceWanted: wanted,
        ),
        isFalse,
      );
    }
    expect(
      NotificationDefaults.shouldReconcile(
        signedIn: true,
        matchingAccount: true,
        masterEnabled: true,
        deviceWanted: true,
      ),
      isTrue,
    );
  });

  test('denied permission or all muted channels blocks token acquisition', () {
    for (final (permission, channel) in [
      (false, false),
      (false, true),
      (true, false),
    ]) {
      expect(
        NotificationDefaults.mayRequestToken(
          systemPermission: permission,
          allowedChannel: channel,
        ),
        isFalse,
      );
    }
    expect(
      NotificationDefaults.mayRequestToken(
        systemPermission: true,
        allowedChannel: true,
      ),
      isTrue,
    );
  });

  test('a selected price watch may coexist with community opt-out', () {
    expect(
      NotificationDefaults.backendAllowsPush(
        socialEnabled: false,
        priceWatchEnabled: false,
      ),
      isFalse,
    );
    expect(
      NotificationDefaults.backendAllowsPush(
        socialEnabled: false,
        priceWatchEnabled: true,
      ),
      isTrue,
    );
  });

  test('award default requires permission, explicit refusal is preserved', () {
    expect(
      NotificationDefaults.awardEnabled(
        explicitChoice: null,
        masterEnabled: true,
        androidPermissionGranted: false,
      ),
      isFalse,
    );
    expect(
      NotificationDefaults.awardEnabled(
        explicitChoice: null,
        masterEnabled: true,
        androidPermissionGranted: true,
      ),
      isTrue,
    );
    expect(
      NotificationDefaults.awardEnabled(
        explicitChoice: false,
        masterEnabled: true,
        androidPermissionGranted: true,
      ),
      isFalse,
    );
    expect(
      NotificationDefaults.awardEnabled(
        explicitChoice: null,
        masterEnabled: false,
        androidPermissionGranted: true,
      ),
      isFalse,
    );
  });
}

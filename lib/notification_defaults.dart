/// Pure preferences used by Android entry points. An old positive prompt
/// flag without a registered owner is ambiguous: it may be an explicit
/// refusal. Never override it when upgrading.
abstract final class NotificationDefaults {
  static const masterKey = 'notifications_enabled';
  static const androidPermissionKey = 'android_notification_permission_v1';

  static bool deviceWanted({
    required bool? explicitChoice,
    required bool legacyDecision,
    required bool previouslyRegistered,
  }) => explicitChoice ?? (previouslyRegistered || !legacyDecision);

  static bool shouldReconcile({
    required bool signedIn,
    required bool matchingAccount,
    required bool masterEnabled,
    required bool deviceWanted,
  }) => signedIn && matchingAccount && masterEnabled && deviceWanted;

  static bool mayRequestToken({
    required bool systemPermission,
    required bool allowedChannel,
  }) => systemPermission && allowedChannel;

  static bool backendAllowsPush({
    required bool socialEnabled,
    required bool priceWatchEnabled,
  }) => socialEnabled || priceWatchEnabled;

  static bool awardEnabled({
    required bool? explicitChoice,
    required bool masterEnabled,
    required bool androidPermissionGranted,
  }) => explicitChoice ?? (masterEnabled && androidPermissionGranted);
}

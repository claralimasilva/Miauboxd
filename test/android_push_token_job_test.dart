import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/android_social_push.dart';
import 'package:miauboxd/cloud_backup.dart';
import 'package:miauboxd/notification_defaults.dart';

/// The native job reads what Dart stores, so both must use the same names.
void main() {
  final job = File('android-res/kotlin/SocialPushTokenJob.kt')
      .readAsStringSync();
  final service = File('android-res/kotlin/SocialPushService.kt')
      .readAsStringSync();

  test('server and preference names match the app', () {
    for (final value in [
      cloudUrl,
      cloudKey,
      MiauCloud.sessionKey,
      'flutter.$cloudLocalOwnerKey',
      'flutter.$cloudResetPendingKey',
      'flutter.${NotificationDefaults.masterKey}',
      'flutter.${AndroidSocialPush.preference}',
      'flutter.${AndroidSocialPush.choiceKey(r'$owner')}',
    ]) {
      expect(job, contains('$value"'), reason: value);
    }
  });

  test('the job never renews the session, repeats or logs', () {
    final code = job.replaceAll(RegExp(r'/\*\*.*?\*/|//.*', dotAll: true), '');
    expect(job, isNot(contains('"refresh_token"')));
    expect(job, isNot(contains('/auth/v1')));
    expect(job, isNot(contains('setPeriodic')));
    expect(job, isNot(contains('Log.')));
    expect(job, isNot(contains('println')));
    expect(code, isNot(contains('.edit()')), reason: 'nothing is stored');
  });

  test('a rotation schedules it and losing the account cancels it', () {
    final rotated = service.substring(service.indexOf('fun onNewToken'));
    expect(rotated, contains('SocialPushTokenJob.schedule('));
    final clear = service.substring(service.indexOf('fun clear('));
    expect(
      clear.indexOf('SocialPushTokenJob.cancel(c)'),
      inInclusiveRange(1, clear.indexOf('deleteToken()')),
    );
    expect(
      File('scripts/bootstrap-android.sh').readAsStringSync(),
      contains('android:name=".SocialPushTokenJob" android:exported="false"'),
    );
  });
}

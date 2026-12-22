import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/android_social_push.dart';

void main() {
  test('permission and channel failures offer Android settings', () {
    expect(
      AndroidPushResult.fromNativeCode('permission').needsSettings,
      isTrue,
    );
    expect(AndroidPushResult.fromNativeCode('channel').needsSettings, isTrue);
    expect(
      AndroidPushResult.fromNativeCode('firebase_token'),
      AndroidPushResult.firebase,
    );
    expect(
      AndroidPushResult.fromNativeCode('firebase_config'),
      AndroidPushResult.configuration,
    );
    expect(AndroidPushResult.fromHttp(403), AndroidPushResult.authorization);
    expect(AndroidPushResult.fromHttp(503), AndroidPushResult.server);
  });

  test('only confirmed registration for the current account is active', () {
    final state = <Object?, Object?>{
      'configured': true,
      'allowed': true,
      'channelAllowed': true,
      'owner': 'alice',
      'registeredOwner': 'alice',
      'device': 'device-1',
    };
    expect(AndroidSocialPush.isRegistered(state, 'alice'), isTrue);
    expect(AndroidSocialPush.isRegistered(state, 'bob'), isFalse);
    expect(
      AndroidSocialPush.isRegistered({
        ...state,
        'masterEnabled': false,
      }, 'alice'),
      isFalse,
    );
    expect(AndroidSocialPush.isRegistered(state, null), isFalse);
    expect(
      AndroidSocialPush.isRegistered({
        ...state,
        'channelAllowed': false,
      }, 'alice'),
      isFalse,
    );
    expect(
      AndroidSocialPush.isRegistered({...state, 'allowed': false}, 'alice'),
      isFalse,
    );
    expect(
      AndroidSocialPush.isRegistered({
        ...state,
        'registeredOwner': null,
      }, 'alice'),
      isFalse,
    );
    expect(
      AndroidSocialPush.isRegistered({...state, 'configured': false}, 'alice'),
      isFalse,
    );
  });
}

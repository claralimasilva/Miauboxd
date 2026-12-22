import 'web_push_stub.dart'
    if (dart.library.js_interop) 'web_push_web.dart'
    as platform;

Future<bool> prepareWebPush() => platform.prepare();
Future<String> currentWebPush() => platform.current();
Future<String> subscribeWebPush(String key) => platform.subscribe(key);
Future<bool> unsubscribeWebPush() => platform.unsubscribe();

Future<bool> setWebPushDelivery(bool enabled, {int epoch = -1}) =>
    platform.setDelivery(enabled, epoch);
Future<int> webPushDeliveryEpoch() => platform.deliveryEpoch();

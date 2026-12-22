import 'dart:js_interop';

@JS('miauPush')
external _Push get _push;

extension type _Push(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> prepare();
  external JSPromise<JSString> current();
  external JSPromise<JSString> subscribe(JSString key);
  external JSPromise<JSBoolean> unsubscribe();
  external JSPromise<JSBoolean> deliveryEnabled(
    JSBoolean enabled,
    JSNumber expectedEpoch,
  );
  external JSPromise<JSNumber> deliveryEpoch();
}

Future<bool> prepare() async => (await _push.prepare().toDart).toDart;
Future<String> current() async => (await _push.current().toDart).toDart;
Future<String> subscribe(String key) async =>
    (await _push.subscribe(key.toJS).toDart).toDart;
Future<bool> unsubscribe() async => (await _push.unsubscribe().toDart).toDart;

Future<bool> setDelivery(bool enabled, int epoch) async =>
    (await _push.deliveryEnabled(enabled.toJS, epoch.toJS).toDart).toDart;
Future<int> deliveryEpoch() async =>
    (await _push.deliveryEpoch().toDart).toDartInt;

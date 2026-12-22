Future<bool> prepare() async => false;
Future<String> current() async => '';
Future<String> subscribe(String key) async => '';
Future<bool> unsubscribe() async => true;

Future<bool> setDelivery(bool enabled, int epoch) async => false;

Future<int> deliveryEpoch() async => -1;

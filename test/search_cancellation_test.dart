import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/api_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'obsolete queued search does not reach network or consume budget',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var calls = 0;
      final transport = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      addTearDown(transport.close);
      final first = ApiCacheClient(transport, prefs, closeInner: false);
      await first.get(Uri.https('cancel.example', '/first'));
      var cancelled = false;
      final second = ApiCacheClient(
        transport,
        prefs,
        closeInner: false,
        isCancelled: () => cancelled,
      );
      final pending = second.get(Uri.https('cancel.example', '/second'));
      final assertion = expectLater(
        pending,
        throwsA(isA<http.ClientException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancelled = true;
      await assertion;
      expect(calls, 1);
      expect(prefs.getInt('api_budget_v1:cancel.example'), 1);
    },
  );
}

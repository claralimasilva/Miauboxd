import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:miauboxd/integration_http.dart';

void main() {
  test(
    'private transport preserves status and credentials without sharing responses',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        expect(request.headers['authorization'], 'Bearer account-$calls');
        return http.Response('{"revision":$calls}', 409);
      });
      addTearDown(client.close);
      final transport = IntegrationHttp(client, const Duration(seconds: 2));
      final uri = Uri.https('example.test', '/backup');
      for (var i = 1; i <= 2; i++) {
        final response = await transport.get(
          uri,
          headers: {'Authorization': 'Bearer account-$i'},
        );
        expect(response.statusCode, 409);
        expect(response.body, '{"revision":$i}');
      }
      expect(calls, 2);
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:miauboxd/api_cache.dart';
import 'package:miauboxd/api_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('records network and cache without recording credentials', () async {
    ApiDiagnostics.reset();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final client = ApiCacheClient(
      MockClient((_) async => http.Response('{"data":[]}', 200)),
      prefs,
    );
    addTearDown(client.close);
    final uri = Uri.https('diagnostics.example', '/catalog', {
      'key': 'private',
    });
    await client.get(uri);
    await client.get(uri);
    final metrics = ApiDiagnostics.metrics['diagnostics.example']!;
    expect(metrics.network, 1);
    expect(metrics.cacheHits, 1);
    expect(metrics.errors, 0);
    expect(ApiDiagnostics.metrics.keys, ['diagnostics.example']);
    ApiDiagnostics.reset();
    expect(ApiDiagnostics.metrics, isEmpty);
  });

  test('records failures independently of cached fallback', () async {
    ApiDiagnostics.reset();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var now = DateTime.utc(2026, 12, 13);
    var calls = 0;
    final client = ApiCacheClient(
      MockClient(
        (_) async =>
            ++calls == 1 ? http.Response('{}', 200) : http.Response('', 503),
      ),
      prefs,
      clock: () => now,
    );
    addTearDown(client.close);
    final uri = Uri.https('fallback.example', '/catalog');
    await client.get(uri);
    now = now.add(const Duration(days: 8));
    await client.get(uri);
    final row = ApiDiagnostics.metrics['fallback.example']!;
    expect(row.network, 2);
    expect(row.errors, 1);
    expect(row.staleHits, 1);
  });
}

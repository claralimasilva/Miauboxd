import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/benchmark_history.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'retains measurements across versions and new store instances',
    () async {
      SharedPreferences.setMockInitialValues({
        BenchmarkHistory.referenceKey:
            '{"version":"1.0.1","date":"2026-12-01T00:00:00Z","ram":100}',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = BenchmarkHistory(prefs);
      for (var i = 2; i <= 35; i++) {
        await store.append({
          'version': '1.0.$i',
          'date': DateTime.utc(2026, 12, 2, i).toIso8601String(),
          'ram': 100 + i,
        });
      }
      final restored = await BenchmarkHistory(prefs).read();
      expect(restored.length, 35);
      expect(restored.first['version'], '1.0.1');
      expect(restored.last['version'], '1.0.35');
      expect(await store.append(restored.last), hasLength(35));
    },
  );

  test('does not overwrite malformed history', () async {
    SharedPreferences.setMockInitialValues({
      BenchmarkHistory.historyKey: 'invalid',
    });
    final prefs = await SharedPreferences.getInstance();
    await expectLater(
      BenchmarkHistory(
        prefs,
      ).append({'version': '1.0.2', 'date': '2026-12-02T10:00:00'}),
      throwsFormatException,
    );
    expect(prefs.getString(BenchmarkHistory.historyKey), 'invalid');
  });
}

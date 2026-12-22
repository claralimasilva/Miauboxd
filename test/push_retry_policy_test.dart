import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/push_retry_policy.dart';

void main() {
  test('bounded retries and clock rollback', () {
    final now = DateTime.utc(2026, 12, 22);
    var retry = PushRetryPolicy.initial.failed(now);
    expect(retry.waiting(now), true);
    expect(retry.waiting(now.add(const Duration(seconds: 30))), false);
    expect(PushRetryPolicy.decode(retry.encode()).until, retry.until);
    for (var i = 0; i < 30; i++) {
      retry = retry.failed(now);
    }
    expect(retry.attempts, 8);
    expect(
      retry.until - now.millisecondsSinceEpoch,
      const Duration(hours: 1).inMilliseconds,
    );
    expect(retry.waiting(now.subtract(const Duration(days: 1))), false);
    expect(PushRetryPolicy.decode('invalid').attempts, 0);
  });
}

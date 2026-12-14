import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/request_queue.dart';

void main() {
  test('interactive request precedes waiting prefetch', () async {
    final queue = RequestQueue(interval: const Duration(milliseconds: 20));
    await queue.acquire();
    final order = <String>[];
    final background = queue
        .acquire(background: true)
        .then((_) => order.add('background'));
    final interactive = queue.acquire().then((_) => order.add('interactive'));
    await Future.wait([background, interactive]);
    expect(order, ['interactive', 'background']);
  });
}

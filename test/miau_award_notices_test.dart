import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/miau_award_notices.dart';

void main() {
  test('notices are limited to opening, deadline and published results', () {
    for (final phase in ['open', 'deadline', 'results']) {
      final row = AwardNotice.parse({'year': 2027, 'phase': phase});
      expect(row?.id, '2027:$phase');
      expect(row?.title, isNotNull);
    }
    for (final phase in ['upcoming', 'closed', 'unknown']) {
      expect(AwardNotice.parse({'year': 2027, 'phase': phase}), isNull);
    }
    expect(AwardNotice.parse(null), isNull);
  });
}

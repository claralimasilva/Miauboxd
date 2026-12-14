import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/steam.dart';

void main() {
  test('global achievement percentages accept valid numbers only', () {
    expect(
      steamAchievementPercentages([
        {'name': 'A', 'percent': 2.5},
        {'name': 'B', 'percent': '10.2'},
        {'name': 'C', 'percent': 101},
        {'name': 'D', 'percent': 'NaN'},
      ]),
      {'A': 2.5, 'B': 10.2},
    );
  });
}

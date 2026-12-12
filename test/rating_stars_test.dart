import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/rating_stars.dart';

void main() {
  test('3.5 is three full stars, one half and one empty', () {
    expect(List.generate(5, (index) => starFraction(3.5, index)), [
      1.0,
      1.0,
      1.0,
      .5,
      0.0,
    ]);
  });

  test('rating limits', () {
    expect(starFraction(0, 0), 0);
    expect(starFraction(5, 4), 1);
  });
}

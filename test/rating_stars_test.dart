// ignore: deprecated_member_use
import 'package:flutter/material.dart';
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

  testWidgets('unselected stars use filled artwork in dark mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: RatingStars(rating: .5)),
      ),
    );
    expect(find.byType(Image), findsNWidgets(5));
    expect(find.byIcon(Icons.star_border_rounded), findsNothing);
    final images = tester.widgetList<Image>(find.byType(Image)).toList();
    String assetName(Image image) {
      final resized = image.image as ResizeImage;
      expect(resized.width, 128);
      expect(resized.height, isNull);
      return (resized.imageProvider as AssetImage).assetName;
    }

    expect(assetName(images.first), 'assets/star_half.png');
    expect(
      images.skip(1).every((image) => assetName(image) == 'assets/star.png'),
      isTrue,
    );
    expect(find.byType(ColorFiltered), findsNWidgets(4));
    expect(images.every((image) => image.color == null), isTrue);
  });

  test('rating limits', () {
    expect(starFraction(0, 0), 0);
    expect(starFraction(5, 4), 1);
  });
}

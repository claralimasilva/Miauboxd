// ignore: deprecated_member_use
import 'package:flutter/material.dart';

double starFraction(double rating, int index) =>
    (rating - index).clamp(0.0, 1.0).toDouble();

class RatingStars extends StatelessWidget {
  const RatingStars({
    super.key,
    required this.rating,
    this.size = 28,
    this.onChanged,
  });

  final double rating;
  final double size;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: List.generate(5, (index) {
      final fraction = starFraction(rating, index);
      return GestureDetector(
        onTapUp: onChanged == null
            ? null
            : (event) => onChanged!(
                index + (event.localPosition.dx < size / 2 ? .5 : 1),
              ),
        child: SizedBox(
          width: size,
          height: size,
          child: Opacity(
            opacity: fraction == 0 ? .25 : 1,
            child: Image.asset(
              fraction == .5 ? 'assets/star_half.png' : 'assets/star.png',
              fit: BoxFit.contain,
            ),
          ),
        ),
      );
    }),
  );
}

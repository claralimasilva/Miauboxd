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
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(opacity: .25, child: Image.asset('assets/star.png')),
              if (fraction > 0)
                ClipRect(
                  clipper: _StarClipper(fraction),
                  child: Image.asset('assets/star.png'),
                ),
            ],
          ),
        ),
      );
    }),
  );
}

class _StarClipper extends CustomClipper<Rect> {
  const _StarClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_StarClipper oldClipper) => oldClipper.fraction != fraction;
}

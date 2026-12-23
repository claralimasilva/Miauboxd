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
  Widget build(BuildContext context) {
    final change = onChanged;
    Widget star(int index) {
      final fraction = starFraction(rating, index);
      final artwork = Image.asset(
        fraction == .5 ? 'assets/star_half.png' : 'assets/star.png',
        fit: BoxFit.contain,
        // Share cards export at 3x or more, so this does not follow the screen.
        cacheWidth: 128,
        excludeFromSemantics: true,
      );
      return SizedBox(
        width: size,
        height: size,
        child: fraction == 0
            ? Opacity(
                opacity: .55,
                child: ColorFiltered(
                  colorFilter: const ColorFilter.matrix(<double>[
                    .2126,
                    .7152,
                    .0722,
                    0,
                    0,
                    .2126,
                    .7152,
                    .0722,
                    0,
                    0,
                    .2126,
                    .7152,
                    .0722,
                    0,
                    0,
                    0,
                    0,
                    0,
                    1,
                    0,
                  ]),
                  child: artwork,
                ),
              )
            : artwork,
      );
    }

    String describe(double value) =>
        '${value.toStringAsFixed(value % 1 == 0 ? 0 : 1).replaceAll('.', ',')} de 5 estrelas';
    final label = describe(rating);
    if (change == null) {
      return Semantics(
        label: label,
        child: Wrap(children: List.generate(5, star)),
      );
    }

    final target = size < 48 ? 48.0 : size;
    return Semantics(
      container: true,
      slider: true,
      label: 'Avaliação',
      value: label,
      increasedValue: rating < 5
          ? describe((rating + .5).clamp(0.0, 5.0).toDouble())
          : null,
      decreasedValue: rating > 0
          ? describe((rating - .5).clamp(0.0, 5.0).toDouble())
          : null,
      onIncrease: rating < 5
          ? () => change((rating + .5).clamp(0.0, 5.0).toDouble())
          : null,
      onDecrease: rating > 0
          ? () => change((rating - .5).clamp(0.0, 5.0).toDouble())
          : null,
      child: ExcludeSemantics(
        child: Wrap(
          alignment: WrapAlignment.center,
          children: List.generate(
            5,
            (index) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (event) => change(
                index + (event.localPosition.dx < target / 2 ? .5 : 1),
              ),
              child: SizedBox(
                width: target,
                height: target,
                child: Center(child: star(index)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

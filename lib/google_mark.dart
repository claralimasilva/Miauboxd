import 'package:flutter/material.dart';

/// Local vector mark; no network request or additional dependency.
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: const _GoogleMarkPainter()),
  );
}

class _GoogleMarkPainter extends CustomPainter {
  const _GoogleMarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48, size.height / 48);
    void draw(Path path, int color) {
      canvas.drawPath(path, Paint()..color = Color(color));
    }

    draw(
      Path()
        ..moveTo(43.61, 24.46)
        ..cubicTo(43.61, 23.07, 43.49, 21.73, 43.26, 20.44)
        ..lineTo(24, 20.44)
        ..lineTo(24, 28.05)
        ..lineTo(35, 28.05)
        ..cubicTo(34.46, 30.75, 33.02, 32.85, 30.92, 34.22)
        ..lineTo(30.92, 39.35)
        ..lineTo(37.53, 39.35)
        ..cubicTo(41.39, 35.8, 43.61, 30.57, 43.61, 24.46)
        ..close(),
      0xff4285f4,
    );
    draw(
      Path()
        ..moveTo(24, 44)
        ..cubicTo(29.51, 44, 34.13, 42.17, 37.51, 39.35)
        ..lineTo(30.92, 34.22)
        ..cubicTo(29.09, 35.45, 26.75, 36.19, 24, 36.19)
        ..cubicTo(18.68, 36.19, 14.16, 32.6, 12.55, 27.76)
        ..lineTo(5.73, 27.76)
        ..lineTo(5.73, 33.05)
        ..cubicTo(9.03, 39.6, 16.02, 44, 24, 44)
        ..close(),
      0xff34a853,
    );
    draw(
      Path()
        ..moveTo(12.55, 27.76)
        ..cubicTo(11.73, 25.31, 11.73, 22.69, 12.55, 20.24)
        ..lineTo(12.55, 14.95)
        ..lineTo(5.73, 14.95)
        ..cubicTo(3.42, 20.04, 3.42, 27.96, 5.73, 33.05)
        ..lineTo(12.55, 27.76)
        ..close(),
      0xfffbbc05,
    );
    draw(
      Path()
        ..moveTo(24, 11.81)
        ..cubicTo(27.01, 11.81, 29.69, 12.84, 31.81, 14.86)
        ..lineTo(37.66, 9.01)
        ..cubicTo(34.13, 5.67, 29.44, 4, 24, 4)
        ..cubicTo(16.02, 4, 9.03, 8.4, 5.73, 14.95)
        ..lineTo(12.55, 20.24)
        ..cubicTo(14.16, 15.4, 18.68, 11.81, 24, 11.81)
        ..close(),
      0xffea4335,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GoogleMarkPainter oldDelegate) => false;
}

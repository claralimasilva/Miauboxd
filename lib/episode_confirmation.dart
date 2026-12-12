// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const episodeConfirmationDuration = Duration(milliseconds: 440);

class EpisodeConfirmation extends StatelessWidget {
  const EpisodeConfirmation({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Episódio assistido',
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: episodeConfirmationDuration,
      builder: (context, value, child) {
        final opacity = value < .25
            ? (value / .25).clamp(0.0, 1.0).toDouble()
            : value > .72
            ? ((1 - value) / .28).clamp(0.0, 1.0).toDouble()
            : 1.0;
        final scale = value < .32
            ? .65 + .35 * Curves.easeOutBack.transform(value / .32)
            : 1.0;
        return Opacity(
          opacity: opacity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFFF6B7D4),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Center(
              child: Transform.scale(scale: scale, child: child),
            ),
          ),
        );
      },
      child: const SizedBox(
        width: 80,
        height: 80,
        child: CustomPaint(painter: _CatThumbsUp()),
      ),
    ),
  );
}

class _CatThumbsUp extends CustomPainter {
  const _CatThumbsUp();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    final fill = Paint()..color = const Color(0xFFFFF5F9);
    final ink = Paint()
      ..color = const Color(0xFF71324E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void shape(Path path) {
      canvas.drawPath(path, fill);
      canvas.drawPath(path, ink);
    }

    final head = Path()
      ..moveTo(16, 47)
      ..lineTo(17, 14)
      ..quadraticBezierTo(18, 9, 22, 13)
      ..lineTo(36, 27)
      ..quadraticBezierTo(48, 23, 60, 27)
      ..lineTo(75, 13)
      ..quadraticBezierTo(79, 9, 80, 15)
      ..lineTo(81, 47)
      ..quadraticBezierTo(87, 74, 49, 79)
      ..quadraticBezierTo(10, 77, 16, 47)
      ..close();
    shape(head);
    final face = Paint()..color = const Color(0xFF71324E);
    canvas.drawOval(const Rect.fromLTWH(29, 42, 6, 9), face);
    canvas.drawOval(const Rect.fromLTWH(61, 42, 6, 9), face);
    final cheeks = Paint()..color = const Color(0xFFECA0BF);
    canvas.drawOval(const Rect.fromLTWH(23, 55, 12, 6), cheeks);
    canvas.drawOval(const Rect.fromLTWH(62, 55, 12, 6), cheeks);
    canvas.drawPath(
      Path()
        ..moveTo(44, 53)
        ..quadraticBezierTo(48, 56, 52, 53)
        ..moveTo(48, 56)
        ..quadraticBezierTo(43, 63, 39, 58)
        ..moveTo(48, 56)
        ..quadraticBezierTo(53, 63, 57, 58),
      ink,
    );
    final paw = Path()
      ..moveTo(66, 88)
      ..lineTo(66, 66)
      ..quadraticBezierTo(66, 61, 72, 61)
      ..lineTo(76, 61)
      ..lineTo(77, 48)
      ..quadraticBezierTo(78, 39, 84, 44)
      ..quadraticBezierTo(88, 47, 86, 61)
      ..lineTo(92, 61)
      ..quadraticBezierTo(98, 61, 96, 69)
      ..lineTo(93, 83)
      ..quadraticBezierTo(92, 88, 86, 88)
      ..close();
    shape(paw);
    canvas.drawLine(const Offset(72, 70), const Offset(72, 84), ink);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CatThumbsUp oldDelegate) => false;
}

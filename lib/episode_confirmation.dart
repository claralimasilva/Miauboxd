// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'episode_mascot.dart';

const episodeConfirmationDuration = Duration(milliseconds: 800);

class EpisodeConfirmation extends StatelessWidget {
  const EpisodeConfirmation({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Episódio assistido',
    child: TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: episodeConfirmationDuration,
      builder: (context, value, child) {
        final opacity = value < .16
            ? (value / .16).clamp(0.0, 1.0).toDouble()
            : value > .78
            ? ((1 - value) / .22).clamp(0.0, 1.0).toDouble()
            : 1.0;
        final scale = value < .24
            ? .85 + .15 * Curves.easeOutBack.transform(value / .24)
            : 1.0;
        return Opacity(
          opacity: opacity,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0xFFF5A0B5),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Center(
              child: Transform.scale(scale: scale, child: child),
            ),
          ),
        );
      },
      child: Image.memory(
        episodeMascotBytes,
        width: 180,
        height: 124,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
      ),
    ),
  );
}

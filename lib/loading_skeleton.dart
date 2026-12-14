// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// A lightweight static placeholder matching the Discover loading style.
class SkeletonBlock extends StatelessWidget {
  const SkeletonBlock({
    super.key,
    this.width = double.infinity,
    required this.height,
    this.radius = 8,
  });

  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}

class SynopsisSkeleton extends StatelessWidget {
  const SynopsisSkeleton({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Carregando sinopse',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final fraction
            in (compact
                ? const [.85, .55]
                : const [1.0, .96, 1.0, .78, .48])) ...[
          FractionallySizedBox(
            widthFactor: fraction,
            child: const SkeletonBlock(height: 12, radius: 6),
          ),
          const SizedBox(height: 7),
        ],
      ],
    ),
  );
}

class EpisodeListSkeleton extends StatelessWidget {
  const EpisodeListSkeleton({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Carregando temporadas e episódios',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var season = 0; season < 3; season++)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkeletonBlock(width: 150, height: 16),
                  const SizedBox(height: 8),
                  const SkeletonBlock(width: 100, height: 11),
                  if (season == 0)
                    for (var episode = 0; episode < 3; episode++) ...[
                      const SizedBox(height: 14),
                      const Row(
                        children: [
                          SkeletonBlock(width: 56, height: 56),
                          SizedBox(width: 12),
                          Expanded(child: SynopsisSkeleton(compact: true)),
                          SizedBox(width: 12),
                          SkeletonBlock(width: 28, height: 28, radius: 14),
                        ],
                      ),
                    ],
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'rating_stars.dart';

/// Dismissing the dialog cancels the activity. Saving zero stars records
/// the viewing without requiring a rating.
Future<double?> showFilmExperienceDialog(
  BuildContext context,
  double initial, {
  VoidCallback? onReviewRequested,
  int? episode,
  String? workTitle,
}) {
  var rating = initial.clamp(0.0, 5.0).toDouble();
  return showDialog<double>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(
          episode == null
              ? 'Como foi sua experiência?'
              : 'Como foi o episódio $episode?',
          textAlign: TextAlign.center,
        ),
        content: SizedBox(
          width: 240,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (workTitle != null) ...[
                Text(
                  workTitle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 12),
              ],
              RatingStars(
                rating: rating,
                size: 30,
                onChanged: (value) => update(() => rating = value),
              ),
              if (onReviewRequested != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: rating <= 0
                      ? null
                      : () {
                          onReviewRequested();
                          Navigator.pop(context, rating);
                        },
                  icon: const Icon(Icons.rate_review_outlined),
                  label: const Text('Resenhar'),
                ),
              ],
            ],
          ),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context, rating),
            child: const Text('Salvar'),
          ),
        ],
      ),
    ),
  );
}

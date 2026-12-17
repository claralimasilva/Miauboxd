// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'rating_stars.dart';

/// Dismissing the dialog cancels the activity. Saving zero stars records
/// the viewing without requiring a rating.
Future<double?> showFilmExperienceDialog(BuildContext context, double initial) {
  var rating = initial.clamp(0.0, 5.0).toDouble();
  return showDialog<double>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text(
          'Como foi sua experiência?',
          textAlign: TextAlign.center,
        ),
        content: SizedBox(
          width: 240,
          child: RatingStars(
            rating: rating,
            size: 30,
            onChanged: (value) => update(() => rating = value),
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

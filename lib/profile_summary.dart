import 'library.dart';

/// Aggregate-only profile. Never includes titles, reviews, IDs or account data.
class ProfileSummary {
  ProfileSummary(Iterable<MediaEntry> entries) {
    final ids = <String>{};
    final activities = <(String, DateTime, int?, String)>{};
    var ratingSum = 0.0;
    for (final entry in entries) {
      if (entry.isSoftware || !ids.add(entry.id)) continue;
      total++;
      if (entry.status == MediaStatus.completed) {
        completed[entry.kind] = completed[entry.kind]! + 1;
      }
      if (entry.status == MediaStatus.active) active++;
      if (entry.favorite) favorites++;
      if (entry.rating > 0 && entry.rating <= 5) {
        ratingSum += entry.rating;
        rated++;
      }
      for (final record in entry.history) {
        if (!activities.add((
          entry.id,
          record.at.toUtc(),
          record.episode,
          record.label,
        ))) {
          continue;
        }
        if (entry.episodic && record.episode != null) episodes++;
        final minutes = record.minutes ?? 0;
        if (minutes <= 0) continue;
        if (entry.kind == MediaKind.game) {
          manualGameMinutes += minutes;
        } else {
          watchedMinutes += minutes;
        }
      }
    }
    averageRating = rated == 0 ? null : ratingSum / rated;
  }

  int total = 0;
  int active = 0;
  int favorites = 0;
  int episodes = 0;
  int rated = 0;
  int manualGameMinutes = 0;
  int watchedMinutes = 0;
  double? averageRating;
  final completed = {for (final kind in MediaKind.values) kind: 0};
}

const profileNameKey = 'miau_profile_name_v1';

String profileDisplayName(String? name) {
  final cleaned = (name ?? '').trim();
  return cleaned.isEmpty ? 'Meu perfil Miau' : cleaned;
}

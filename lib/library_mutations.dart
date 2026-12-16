import 'library.dart';

/// Pure entry transformations. The caller decides when to persist the result.
class LibraryMutations {
  static MediaEntry mergeMetadata(MediaEntry current, MediaEntry details) {
    final data = current.toJson();
    final updated = details.toJson();
    for (final key in [
      'synopsis',
      'externalRating',
      'releaseYear',
      'runtimeMinutes',
      'genres',
      'platforms',
      'externalIds',
    ]) {
      final value = updated[key];
      if (value != null &&
          value != '' &&
          (value is! List || value.isNotEmpty)) {
        data[key] = value;
      }
    }
    if (details.total > current.total) data['total'] = details.total;
    return MediaEntry.fromJson(data);
  }

  static MediaEntry recordActivity(
    MediaEntry current,
    DateTime at, {
    bool gameSession = false,
    int? minutes,
  }) {
    final next = MediaEntry.fromJson(current.toJson())
      ..recordActivity(at, gameSession: gameSession);
    if (minutes != null &&
        minutes > 0 &&
        next.history.length > current.history.length) {
      final record = next.history.last;
      next.history[next.history.length - 1] = ActivityRecord(
        record.at,
        record.episode,
        record.label,
        minutes: minutes,
      );
    }
    return next;
  }

  static MediaEntry? episodeReaction(
    MediaEntry current,
    int number,
    double rating,
    String review,
    String emotion, {
    bool? privateReview,
  }) {
    if (!current.watchedEpisodes.contains(number)) return null;
    final next = MediaEntry.fromJson(current.toJson());
    final key = 'episode:$number';
    if (privateReview == true) {
      next.privateEpisodeReviews.add(number);
    } else if (privateReview == false) {
      next.privateEpisodeReviews.remove(number);
    }
    if (rating == 0) {
      next.subRatings.remove(key);
    } else {
      next.subRatings[key] = rating;
    }
    if (review.isEmpty) {
      next.subReviews.remove(key);
    } else {
      next.subReviews[key] = review;
    }
    if (emotion.isEmpty) {
      next.subEmotions.remove(key);
    } else {
      next.subEmotions[key] = emotion;
    }
    return next;
  }
}

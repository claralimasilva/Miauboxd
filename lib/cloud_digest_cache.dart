import 'package:flutter/foundation.dart' show visibleForTesting;

import 'library.dart';

/// Keeps the last digest of this device's library, so checks that find no
/// change do not encode every work again.
///
/// Nobody has to report a change: everything the digest depends on is compared
/// each time. Works can be edited in place, so besides the objects this keeps
/// a shallow copy of what is mutable in them. The records inside (activities,
/// playtime, PlayStation games) are immutable and are compared by identity; an
/// equal copy only costs one more calculation.
abstract final class CloudDigestCache {
  static List<Object?>? _state;
  static String? _digest;

  @visibleForTesting
  static int calculations = 0;

  static String read(
    List<MediaEntry> entries,
    Map<String, dynamic> preferences,
    String Function() calculate,
  ) {
    final state = _stateOf(entries, preferences);
    final saved = _digest;
    if (saved != null && _same(state, _state!)) return saved;
    calculations++;
    final digest = calculate();
    _state = state;
    return _digest = digest;
  }

  static void clear() {
    _state = null;
    _digest = null;
  }

  static bool _same(List<Object?> a, List<Object?> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i]) && a[i] != b[i]) return false;
    }
    return true;
  }

  /// One flat list. Each collection is preceded by its length, so items never
  /// pass for those of the next one.
  static List<Object?> _stateOf(
    List<MediaEntry> entries,
    Map<String, dynamic> preferences,
  ) {
    final state = <Object?>[];
    void all(Iterable<Object?> values) => state
      ..add(values.length)
      ..addAll(values);
    void map(Map<Object?, Object?> values) {
      all(values.keys);
      state.addAll(values.values);
    }

    for (final MapEntry(:key, :value) in preferences.entries) {
      state.add(key);
      value is List ? all(value) : state.add(value);
    }
    state.add(entries.length);
    for (final e in entries) {
      // The object itself covers its final values.
      state
        ..add(e)
        ..add(e.incarnationId)
        ..add(e.status)
        ..add(e.total)
        ..add(e.progress)
        ..add(e.bookExplicitPercent)
        ..add(e.rating)
        ..add(e.review)
        ..add(e.privateReview)
        ..add(e.favorite)
        ..add(e.gameStoryPercent)
        ..add(e.gameHundredPercent)
        ..add(e.gamePlatinum)
        ..add(e.steamAppId)
        ..add(e.steamMinutes)
        ..add(e.steamUnlocked)
        ..add(e.steamAchievements)
        ..add(e.steamLastPlayed);
      all(e.externalIds);
      all(e.comicCatalogTitles);
      all(e.genres);
      all(e.platforms);
      all(e.bookCharacters);
      map(e.bookImportDetails);
      all(e.history);
      all(e.playtimeSnapshots);
      all(e.watchedEpisodes);
      all(e.favoriteEpisodes);
      all(e.privateEpisodeReviews);
      map(e.playStation);
      map(e.subRatings);
      map(e.subReviews);
      map(e.subEmotions);
    }
    return state;
  }
}

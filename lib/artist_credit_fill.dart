import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'artist_catalog.dart';
import 'artist_feature_cache.dart';
import 'artist_statistics.dart';
import 'library.dart';
import 'shared_catalog.dart';

/// Foreground-only, bounded metadata enrichment. The caller uses the existing
/// low-priority ApiCacheClient; these limits count work lookups, not HTTP calls.
class ArtistCreditFill {
  static const budgetKey = 'artist_credit_fill_budget_v1';
  static const emptyKey = 'artist_credit_fill_empty_v1';
  static const perBatch = 5, perDay = 20;
  static const pause = Duration(minutes: 1);
  static const failurePause = Duration(minutes: 15);
  static const emptyPause = Duration(days: 7);
  static bool _running = false;

  static Map<String, dynamic> _map(String? raw) {
    try {
      final value = jsonDecode(raw ?? '{}');
      return value is Map<String, dynamic> ? value : {};
    } catch (_) {
      return {};
    }
  }

  static int _day(DateTime now) => now.year * 10000 + now.month * 100 + now.day;

  static bool supported(MediaEntry entry, String tmdb) {
    if (entry.kind == MediaKind.anime) {
      return ArtistCatalog.exactId(entry, 'anilist:') != null ||
          ArtistCatalog.exactId(entry, 'mal:') != null;
    }
    if (entry.kind == MediaKind.game) return false;
    final type = entry.kind == MediaKind.film ? 'movie' : 'tv';
    final ids = catalogIdentifiers(entry);
    return (catalogAccessKey(tmdb).isNotEmpty &&
            (ArtistCatalog.exactId(entry, 'tmdb:$type:') != null ||
                ids.any((id) => id.startsWith('imdb:')))) ||
        (entry.kind == MediaKind.series &&
            ArtistCatalog.exactId(entry, 'tvmaze:') != null);
  }

  static List<MediaEntry> pending(
    Iterable<MediaEntry> entries,
    Map<String, List<ArtistCredit>> index,
    SharedPreferences prefs,
    String tmdb, {
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final empty = _map(prefs.getString(emptyKey));
    final candidates = uniqueCatalogWorks(
      entries.where(
        (entry) =>
            entry.status == MediaStatus.completed && supported(entry, tmdb),
      ),
    );
    return candidates.where((entry) {
      if (ArtistCreditIndex.forWork(index, entry).isNotEmpty) return false;
      return !ArtistCreditIndex.keys(entry).any((key) {
        final until = empty[key];
        return until is int && until > at.millisecondsSinceEpoch;
      });
    }).toList();
  }

  static DateTime? nextAllowed(SharedPreferences prefs, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final budget = _map(prefs.getString(budgetKey));
    if (budget['day'] == _day(at) &&
        budget['count'] is int &&
        (budget['count'] as int) >= perDay) {
      return DateTime(at.year, at.month, at.day + 1);
    }
    final until = budget['next'];
    if (until is int && until > at.millisecondsSinceEpoch) {
      return DateTime.fromMillisecondsSinceEpoch(until);
    }
    return null;
  }

  static Future<int> run({
    required SharedPreferences prefs,
    required List<MediaEntry> entries,
    required String tmdb,
    required Future<List<ArtistCredit>> Function(MediaEntry) fetch,
    required bool Function() active,
    DateTime Function()? clock,
  }) async {
    if (_running || !active()) return 0;
    final time = clock ?? DateTime.now;
    if (nextAllowed(prefs, now: time()) != null) return 0;
    _running = true;
    var attempted = 0;
    var failed = false;
    try {
      final index = await ArtistCreditIndex.read(prefs);
      final candidates = pending(entries, index, prefs, tmdb, now: time());
      var keys = index.length;
      final collected = <(MediaEntry, List<ArtistCredit>)>[];
      final empty = _map(prefs.getString(emptyKey));
      empty.removeWhere(
        (_, v) => v is! int || v <= time().millisecondsSinceEpoch,
      );
      for (final entry in candidates.take(perBatch)) {
        if (!active()) break;
        final at = time();
        final budget = _map(prefs.getString(budgetKey));
        final count = budget['day'] == _day(at) && budget['count'] is int
            ? budget['count'] as int
            : 0;
        if (count >= perDay) break;
        // Stop at capacity instead of repeatedly evicting and downloading
        // the same works for libraries larger than the retained index.
        final missing = ArtistCreditIndex.keys(entry)
            .where((k) => !index.containsKey(k))
            .length;
        if (keys + missing > ArtistCreditIndex.maxWorks ||
            (prefs.getString(ArtistCreditIndex.key)?.length ?? 0) >
                ArtistCreditIndex.maxBytes - 600000) {
          break;
        }
        if (!await prefs.setString(
          budgetKey,
          jsonEncode({
            'day': _day(at),
            'count': count + 1,
            'next': at.add(pause).millisecondsSinceEpoch,
          }),
        )) {
          break;
        }
        if (!active()) break;
        attempted++;
        try {
          final credits = await fetch(entry);
          if (credits.isEmpty) {
            for (final key in ArtistCreditIndex.keys(entry)) {
              empty[key] = time().add(emptyPause).millisecondsSinceEpoch;
            }
          } else {
            collected.add((entry, credits));
            ArtistFeatureCache.remember(entry, credits.map((c) => c.id));
            keys += missing;
          }
        } catch (_) {
          // A connection, authorization or provider error is not an empty cast.
          failed = true;
          break;
        }
      }
      if (collected.isNotEmpty) {
        await ArtistCreditIndex.remember(prefs, collected);
      }
      while (empty.length > 1000) {
        empty.remove(empty.keys.first);
      }
      if (attempted > 0) {
        await prefs.setString(emptyKey, jsonEncode(empty));
        final budget = _map(prefs.getString(budgetKey));
        budget['next'] = time()
            .add(failed ? failurePause : pause)
            .millisecondsSinceEpoch;
        await prefs.setString(budgetKey, jsonEncode(budget));
      }
      return attempted;
    } finally {
      _running = false;
    }
  }
}

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'artist_catalog.dart';
import 'library.dart';

/// Disposable public catalog metadata; no viewing history or account data.
/// One bounded snapshot, read once per statistics visit. Writes are serialized
/// and happen only after a successful credits or filmography request.
class ArtistCreditIndex {
  static const key = 'artist_credit_index_v1';
  static const maxWorks = 500;
  static const maxCredits = 80;
  static const maxBytes = 4000000;
  static Future<void> _writes = Future.value();

  static Set<String> keys(MediaEntry entry) => {
    for (final id in catalogIdentifiers(entry)) '${entry.kind.name}:$id',
  };

  static Map<String, List<ArtistCredit>> decode(String? raw) {
    if (raw == null || raw.length > maxBytes) return {};
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return {};
      final result = <String, List<ArtistCredit>>{};
      for (final pair in data.entries.take(maxWorks)) {
        if (pair.key.length > 120 || pair.value is! List) continue;
        final credits = <ArtistCredit>[];
        for (final row in (pair.value as List).take(maxCredits)) {
          if (row is! Map ||
              row['id'] is! String ||
              row['name'] is! String ||
              row['role'] is! String) {
            continue;
          }
          final id = row['id'] as String;
          final name = row['name'] as String;
          if (!RegExp(
                r'^(tmdb:person|tvmaze:person|mal:person|anilist:staff):[1-9][0-9]{0,11}$',
              ).hasMatch(id) ||
              name.isEmpty ||
              name.length > 250) {
            continue;
          }
          final role = ArtistRole.values
              .where((r) => r.name == row['role'])
              .firstOrNull;
          if (role == null) continue;
          credits.add(
            ArtistCredit(
              id: id,
              name: name,
              role: role,
              photo: ArtistCatalog.photo(row['photo']),
            ),
          );
        }
        if (credits.isNotEmpty) result[pair.key] = credits;
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  static Future<Map<String, List<ArtistCredit>>> read(
    SharedPreferences prefs,
  ) async {
    await _writes;
    return decode(prefs.getString(key));
  }

  static List<ArtistCredit> forWork(
    Map<String, List<ArtistCredit>> index,
    MediaEntry entry,
  ) => {
    for (final key in keys(entry))
      for (final credit in index[key] ?? const <ArtistCredit>[])
        (credit.id, credit.role): credit,
  }.values.toList();

  static Future<void> remember(
    SharedPreferences prefs,
    Iterable<(MediaEntry, List<ArtistCredit>)> works,
  ) {
    // Capture only public metadata, not mutable library entries or personal data.
    final incoming = <String, List<ArtistCredit>>{};
    for (final (entry, credits) in works) {
      final safe = credits
          .where(
            (c) =>
                c.name.isNotEmpty &&
                c.name.length <= 250 &&
                RegExp(
                  r'^(tmdb:person|tvmaze:person|mal:person|anilist:staff):[1-9][0-9]{0,11}$',
                ).hasMatch(c.id),
          )
          .toList();
      if (safe.isEmpty) continue;
      for (final key in keys(entry)) {
        incoming[key] = {
          for (final c in [...?incoming[key], ...safe]) (c.id, c.role): c,
        }.values.take(maxCredits).toList();
      }
    }
    if (incoming.isEmpty) return Future.value();
    final operation = _writes.then((_) async {
      final previous = prefs.getString(key);
      final index = decode(previous);
      for (final pair in incoming.entries) {
        final old = index[pair.key] ?? [];
        final next = {
          for (final c in [...old, ...pair.value]) (c.id, c.role): c,
        }.values.take(maxCredits).toList();
        if (old.length == next.length &&
            old.indexed.every((item) {
              final c = item.$2, n = next[item.$1];
              return c.id == n.id &&
                  c.role == n.role &&
                  c.name == n.name &&
                  c.photo == n.photo;
            })) {
          continue;
        }
        index.remove(pair.key);
        index[pair.key] = next;
      }
      while (index.length > maxWorks) {
        index.remove(index.keys.first);
      }
      String serialize() => jsonEncode({
        for (final row in index.entries)
          row.key: [
            for (final c in row.value)
              {
                'id': c.id,
                'name': c.name,
                'role': c.role.name,
                'photo': c.photo,
              },
          ],
      });
      var raw = serialize();
      while (raw.length > maxBytes && index.isNotEmpty) {
        // Evict in chunks instead of repeatedly serializing one work at a time.
        for (final id in index.keys.take(20).toList()) {
          index.remove(id);
        }
        raw = serialize();
      }
      if (raw != previous) await prefs.setString(key, raw);
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return _writes;
  }
}

class ArtistStatistic {
  const ArtistStatistic(this.artist, this.count);
  final ArtistCredit artist;
  final int count;
}

class ArtistStatistics {
  const ArtistStatistics(this.total, this.covered, this.rows);
  final int total, covered;
  final List<ArtistStatistic> rows;

  /// Count current completed works with recorded activity in the requested
  /// period, not an inferred date of completion. All-time includes undated
  /// completed entries. Canonical aliases are deduplicated, never titles.
  factory ArtistStatistics.build(
    Iterable<MediaEntry> library,
    Map<String, List<ArtistCredit>> index, {
    int? year,
    int? month,
    MediaKind? kind,
    ArtistRole? role,
  }) {
    final eligible = library.where(
      (e) =>
          e.kind != MediaKind.game &&
          (kind == null || e.kind == kind) &&
          e.status == MediaStatus.completed &&
          (year == null ||
              e.history.any((h) {
                final at = h.at.toLocal();
                return at.year == year && (month == null || at.month == month);
              })),
    );
    final unique = uniqueCatalogWorks(eligible);
    final counts = <String, int>{};
    final artists = <String, ArtistCredit>{};
    var covered = 0;
    for (final work in unique) {
      final credits = ArtistCreditIndex.forWork(index, work);
      if (credits.isNotEmpty) covered++;
      final perArtist = <String, ArtistCredit>{};
      for (final c in credits) {
        if (role == null || c.role == role) perArtist[c.id] = c;
      }
      for (final c in perArtist.values) {
        artists[c.id] = c;
        counts.update(c.id, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final rows = [
      for (final id in counts.keys) ArtistStatistic(artists[id]!, counts[id]!),
    ];
    rows.sort((a, b) {
      final count = b.count.compareTo(a.count);
      if (count != 0) return count;
      final name = a.artist.name.toLowerCase().compareTo(
        b.artist.name.toLowerCase(),
      );
      return name != 0 ? name : a.artist.id.compareTo(b.artist.id);
    });
    return ArtistStatistics(unique.length, covered, List.unmodifiable(rows));
  }
}

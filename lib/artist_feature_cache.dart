import 'library.dart';

/// Bounded memory cache of public work-to-artist IDs only, populated by
/// credits already requested by the user. No recommendation API requests.
class ArtistFeatureCache {
  static final _credits = <String, Set<String>>{};
  static int revision = 0;
  static const maxWorks = 500;

  static Set<String> _keys(MediaEntry entry) => {
    for (final id in catalogIdentifiers(entry)) '${entry.kind.name}:$id',
  };

  static Set<String> read(MediaEntry entry) => {
    for (final key in _keys(entry)) ...?_credits[key],
  };

  static void remember(MediaEntry entry, Iterable<String> ids) {
    final valid = ids
        .where(
          (id) => RegExp(
            r'^(tmdb:person|tvmaze:person|mal:person|anilist:staff):[1-9][0-9]{0,11}$',
          ).hasMatch(id),
        )
        .take(40)
        .toSet();
    if (valid.isEmpty) return;
    var changed = false;
    for (final key in _keys(entry)) {
      final previous = _credits.remove(key) ?? <String>{};
      final next = {...previous, ...valid}.take(40).toSet();
      if (next.length != previous.length) changed = true;
      _credits[key] = next;
    }
    while (_credits.length > maxWorks) {
      _credits.remove(_credits.keys.first);
      changed = true;
    }
    if (changed) revision++;
  }
}

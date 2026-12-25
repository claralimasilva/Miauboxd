import 'game_prices.dart';
import 'igdb.dart' show normalizeGameTitle;
import 'library.dart';

final _psPlayedId = RegExp(r'^played:((?:CUSA|PPSA)[0-9]{5})(?:_00)?$');
final _psProduct = RegExp(
  r'^/(?:[a-z]{2}-[a-z]{2}/)?product/'
  r'([A-Z]{2}[0-9]{4}-((?:CUSA|PPSA)[0-9]{5})_00-[A-Z0-9]{16})/?$',
);

Set<String> _psTitleIds(MediaEntry entry) => {
  for (final key in [
    if (entry.id.startsWith('psn:')) entry.id.substring(4),
    ...entry.playStation.keys,
  ])
    if (_psPlayedId.firstMatch(key)?.group(1) case final String id) id,
};

String? _steamGameId(MediaEntry entry) {
  final ids = catalogIdentifiers(entry).where((id) => id.startsWith('steam:'));
  return ids.length == 1 ? ids.single : null;
}

String? _rawgGameId(MediaEntry entry) {
  final ids = catalogIdentifiers(entry).where((id) => id.startsWith('rawg:'));
  return ids.length == 1 ? ids.single : null;
}

// The shared catalog matcher allows an intersecting provider alias set.
// Automatic Discover navigation must be more conservative: several distinct
// IDs for one provider may describe different editions or an old bad link.
bool _unambiguousGameIdentity(MediaEntry entry) {
  final ids = catalogIdentifiers(entry);
  return const [
    'rawg:',
    'igdb:',
    'steam:',
  ].every((provider) => ids.where((id) => id.startsWith(provider)).length <= 1);
}

bool _eligibleForStoreMatch(MediaEntry work, MediaEntry saved) =>
    saved.kind == MediaKind.game &&
    !saved.isSoftware &&
    _unambiguousGameIdentity(work) &&
    _unambiguousGameIdentity(saved) &&
    normalizeGameTitle(work.title).isNotEmpty &&
    normalizeGameTitle(saved.title) == normalizeGameTitle(work.title) &&
    (saved.releaseYear.isEmpty ||
        work.releaseYear.isEmpty ||
        saved.releaseYear == work.releaseYear) &&
    !conflictingCatalogIdentity(work, saved);

/// Fetch product links only on selection, when a local platform record could
/// benefit. Titles narrow the lookup but cannot establish identity.
String? discoverGameStoreLookup(MediaEntry work, Iterable<MediaEntry> library) {
  if (work.kind != MediaKind.game ||
      work.isSoftware ||
      !_unambiguousGameIdentity(work)) {
    return null;
  }
  final rawg = _rawgGameId(work);
  if (rawg == null || library.any((entry) => entry.id == work.id)) return null;
  return library.any(
        (entry) =>
            _eligibleForStoreMatch(work, entry) &&
            (_steamGameId(entry) != null || _psTitleIds(entry).isNotEmpty) &&
            !sameCatalogWork(work, entry),
      )
      ? rawg
      : null;
}

/// Return the original records for navigation. Store products can establish
/// identity only when the catalog supplies a single product for that store.
List<MediaEntry> discoverGameRecords(
  MediaEntry work,
  Iterable<MediaEntry> library, {
  Iterable<String> storeLinks = const [],
}) {
  if (work.kind != MediaKind.game || work.isSoftware) return const [];
  final games = library.where((entry) => entry.kind == MediaKind.game);
  final exact = games.where((entry) => entry.id == work.id).firstOrNull;
  if (exact != null) return [exact];
  if (!_unambiguousGameIdentity(work)) return const [];

  final steamIds = <int>{};
  final psProducts = <String, String>{};
  for (final link in storeLinks) {
    final appId = steamAppIdFromStoreUrl(link);
    if (appId != null) steamIds.add(appId);

    final uri = Uri.tryParse(link);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'store.playstation.com' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443) {
      continue;
    }
    final match = _psProduct.firstMatch(uri.path);
    if (match != null) psProducts[match[1]!] = match[2]!;
  }

  final steam = steamIds.length == 1 ? steamIds.single : null;
  final ps = psProducts.length == 1 ? psProducts.values.single : null;
  return [
    for (final entry in games)
      if (!entry.isSoftware &&
          _unambiguousGameIdentity(entry) &&
          (sameCatalogWork(work, entry) ||
              ((steam != null || ps != null) &&
                  _eligibleForStoreMatch(work, entry) &&
                  ((steam != null && _steamGameId(entry) == 'steam:$steam') ||
                      (ps != null && _psTitleIds(entry).contains(ps))))))
        entry,
  ];
}

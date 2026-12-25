import 'library.dart';

enum DiscoverComicSubtype {
  manga('Mangás'),
  manhwa('Manhwas'),
  manhua('Manhuas'),
  webtoon('Webtoons'),
  hq('HQs');

  const DiscoverComicSubtype(this.label);
  final String label;
}

/// Uses catalog format labels only. A title, synopsis or missing format
/// cannot establish that an edition is a comic.
Set<DiscoverComicSubtype> discoverComicSubtypes(MediaEntry entry) {
  if (entry.kind != MediaKind.book) return const {};
  final labels = [
    ...entry.platforms,
    ...entry.genres,
  ].map((value) => value.trim().toLowerCase()).toSet();
  if (labels.any(const {'light novel', 'novel', 'romance leve'}.contains)) {
    return const {};
  }
  final formats = <DiscoverComicSubtype>{
    if (labels.any(const {'mangá', 'manga', 'mangas', 'mangás'}.contains))
      DiscoverComicSubtype.manga,
    if (labels.any(const {'manhwa', 'manhwas'}.contains))
      DiscoverComicSubtype.manhwa,
    if (labels.any(const {'manhua', 'manhuas'}.contains))
      DiscoverComicSubtype.manhua,
    if (labels.any(const {'webtoon', 'webtoons'}.contains))
      DiscoverComicSubtype.webtoon,
  };
  if (formats.isNotEmpty) return formats;
  if (labels.any(
    const {
      'comics',
      'comic books, strips, etc',
      'comic books, strips, etc.',
      'comics & graphic novels',
      'graphic novels',
      'histórias em quadrinhos',
      'hq',
      'hqs',
      'quadrinhos',
    }.contains,
  )) {
    return const {DiscoverComicSubtype.hq};
  }
  return const {};
}

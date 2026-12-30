import 'book_catalog.dart';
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

const _notComic = (isComic: false, subtypes: <DiscoverComicSubtype>{});
const _unspecifiedComic = (isComic: true, subtypes: <DiscoverComicSubtype>{});
const _textFormats = {'light novel', 'novel', 'romance leve'};
const _hqFormats = {
  'graphic novel',
  'graphic novels',
  'comic books, strips, etc',
  'comic books, strips, etc.',
  'comics & graphic novels',
  'comics and graphic novels',
  'quadrinhos e graphic novels',
  'bandes dessinées et romans graphiques',
  'bandes dessinees et romans graphiques',
  'histórias em quadrinhos',
  'historias em quadrinhos',
  'hq',
  'hqs',
  'bandes dessinées',
  'bande dessinée',
  'bandes dessinees',
  'bande dessinee',
  'romans graphiques',
  'roman graphique',
};
const _genericComicFormats = {'quadrinhos', 'one-shot', 'doujinshi', 'oel'};
final _whitespace = RegExp(r'\s+');
final _subjectParts = RegExp(r'\s*(?:/|--|—|–)\s*');
final _categoryParts = RegExp(r'\s*/\s*');

Set<DiscoverComicSubtype> _specificFormats(Set<String> labels) => {
  if (labels.any(const {'mangá', 'manga', 'mangas', 'mangás'}.contains))
    DiscoverComicSubtype.manga,
  if (labels.any(const {'manhwa', 'manhwas'}.contains))
    DiscoverComicSubtype.manhwa,
  if (labels.any(const {'manhua', 'manhuas'}.contains))
    DiscoverComicSubtype.manhua,
  if (labels.any(const {'webtoon', 'webtoons'}.contains))
    DiscoverComicSubtype.webtoon,
};

Set<String> _normalize(Iterable<String> labels) => labels
    .map((value) => value.trim().toLowerCase().replaceAll(_whitespace, ' '))
    .where((value) => value.isNotEmpty)
    .toSet();

/// Subjects about comics are not themselves proof of a comic format. Keep
/// explicit text formats and criticism or instructional subjects in books
/// unless the manga catalog supplies an unequivocal format.
bool _isTextualSubject(String label) {
  final parts = label.split(_subjectParts);
  return parts.any(
    (part) =>
        _textFormats.contains(part) ||
        const {
          'history and criticism',
          'history & criticism',
          'literary criticism',
          'criticism',
          'study and teaching',
          'história e crítica',
          'historia e critica',
          'crítica literária',
          'critica literaria',
          'crítica',
          'critica',
          'estudo e ensino',
          'how to draw',
          'como desenhar',
          'art techniques',
          'histoire et critique',
          'étude et enseignement',
          'etude et enseignement',
          'techniques de dessin',
          'critique littéraire',
        }.contains(part),
  );
}

/// A comic may have an explicit format but an unknown geographic subtype.
/// Keep it in Quadrinhos / Todos, not in Livros or a guessed subtype.
({bool isComic, Set<DiscoverComicSubtype> subtypes})
discoverComicClassification(
  MediaEntry entry, {
  bool allowSubjectEvidence = true,
}) {
  if (entry.kind != MediaKind.book) return _notComic;
  final platforms = _normalize(entry.platforms);
  if (platforms.any(_textFormats.contains)) return _notComic;

  // The structured format returned by manga providers is stronger evidence
  // than a subject such as History or a genre such as Historical Fiction.
  final explicit = _specificFormats(platforms);
  if (explicit.isNotEmpty) return (isComic: true, subtypes: explicit);
  if (platforms.any(_hqFormats.contains) || platforms.contains('comics')) {
    return (isComic: true, subtypes: const {DiscoverComicSubtype.hq});
  }
  if (platforms.any(_genericComicFormats.contains)) return _unspecifiedComic;

  // Work-level library subjects can mix editions, including adaptations.
  // Popular charts require a provider's structured type instead.
  if (!allowSubjectEvidence) return _notComic;
  final subjects = _normalize(entry.genres);
  if (subjects.any(_isTextualSubject)) return _notComic;

  // A rooted category path such as Comics & Graphic Novels / Manga /
  // General supplies explicit format evidence. A bare topic such as Manga
  // or Webtoon, without a format anchor, can describe a textual book.
  final formats = <String>{};
  var hasFormat = false;
  for (final subject in subjects) {
    final path = subject.split(_categoryParts);
    if (_hqFormats.contains(path.first)) {
      hasFormat = true;
      formats.addAll(path.skip(1));
    }
  }
  if (!hasFormat) return _notComic;
  formats.addAll(subjects);
  final subtypes = _specificFormats(formats);
  return (
    isComic: true,
    subtypes: subtypes.isNotEmpty ? subtypes : const {DiscoverComicSubtype.hq},
  );
}

Set<DiscoverComicSubtype> discoverComicSubtypes(MediaEntry entry) =>
    discoverComicClassification(entry).subtypes;

bool isDiscoverComic(MediaEntry entry) =>
    discoverComicClassification(entry).isComic;

final _comicTitleSeparator = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);

String _comicSearchTitle(String title) {
  var value = title.toLowerCase();
  for (final pair in const {
    'a': '[áàâãä]',
    'e': '[éèêë]',
    'i': '[íìîï]',
    'o': '[óòôõö]',
    'u': '[úùûü]',
    'c': 'ç',
    'n': 'ñ',
  }.entries) {
    value = value.replaceAll(RegExp(pair.value), pair.key);
  }
  return value.replaceAll(_comicTitleSeparator, ' ').trim();
}

bool _comicSingleEdit(String a, String b) {
  if (a.length < 5 ||
      b.length < 5 ||
      (a.length - b.length).abs() > 1 ||
      !RegExp(r'^[a-z0-9]+$').hasMatch(a) ||
      !RegExp(r'^[a-z0-9]+$').hasMatch(b)) {
    return false;
  }
  if (a.length > b.length) return _comicSingleEdit(b, a);
  var i = 0;
  while (i < a.length && a[i] == b[i]) {
    i++;
  }
  if (i == a.length) return a.length != b.length;
  return a.substring(i + (a.length == b.length ? 1 : 0)) ==
      b.substring(i + 1);
}

/// Keep provider order within each tier. Previously browsed comics may enter
/// the results on an exact title match without another catalog request.
List<MediaEntry> rankComicSearchResults(
  String query,
  List<MediaEntry> results, {
  Iterable<MediaEntry> browsed = const [],
  bool requireRelevance = false,
}) {
  final term = _comicSearchTitle(query);
  if (term.isEmpty) return results;

  final isbn = BookCatalog.normalizedIsbn(query);
  final wanted = term.split(' ').toSet();

  int score(MediaEntry entry) {
    if (isbn.isNotEmpty) {
      return BookCatalog.normalizedIsbn(entry.bookIsbn) == isbn ? 2 : 0;
    }
    var partial = false;
    for (final title in [entry.title, ...entry.comicCatalogTitles]) {
      final name = _comicSearchTitle(title);
      if (name == term) return 2;
      if (name.contains(term) || _comicSingleEdit(term, name)) partial = true;
      final words = _comicSearchTitle('$title ${entry.bookAuthor}').split(' ');
      if (wanted.every(words.contains)) partial = true;
    }
    return partial ? 1 : 0;
  }

  final browsedMatches = browsed.where(
    (entry) => entry.comicCatalogTitles.isNotEmpty && score(entry) == 2,
  );
  final ranked = [<MediaEntry>[], <MediaEntry>[], <MediaEntry>[]];
  for (final entry in uniqueCatalogWorks([...results, ...browsedMatches])) {
    ranked[score(entry)].add(entry);
  }
  return [...ranked[2], ...ranked[1], if (!requireRelevance) ...ranked[0]];
}

import 'dart:convert';

import 'library.dart';
import 'discover_comics.dart';

/// Public invitation URLs contain only a validated social handle, never account
/// IDs, session tokens or credentials.
final _handlePattern = RegExp(r'^[a-z0-9_]{3,24}$');

String? normalizeProfileHandle(String value) {
  final handle = value.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '');
  return _handlePattern.hasMatch(handle) ? handle : null;
}

Uri profileShareUrl(String username) {
  final handle = normalizeProfileHandle(username);
  if (handle == null) throw ArgumentError('Username inválido');
  return Uri.https('miau-conta.vercel.app', '/miauboxd/abrir', {'u': handle});
}

String profileInvitation(String username) {
  final handle = normalizeProfileHandle(username);
  if (handle == null) throw ArgumentError('Username inválido');
  return 'Me adicione no Miauboxd @$handle: ${profileShareUrl(handle)}';
}

String profileShareMessage(String username) =>
    'Veja o perfil @$username no Miauboxd: ${profileShareUrl(username)}';

/// A native Miauyomi handoff carries an explicitly selected public manga ID.
bool isMangaWorkLinkId(String id) =>
    RegExp(r'^(mal|anilist|kitsu):manga:[1-9][0-9]{0,8}$').hasMatch(id);

final _mangaApostrophes = RegExp(r'[\u2018\u2019\u02bc]');
final _mangaWhitespace = RegExp(r'\s+');

/// Folds typographic apostrophes and collapses whitespace while preserving
/// other punctuation and accents so distinct editions stay separate.
String normalizeMangaTitleForMatch(String value) => value
    .replaceAll(_mangaApostrophes, "'")
    .trim()
    .replaceAll(_mangaWhitespace, ' ')
    .toLowerCase();

/// A title-only handoff is a navigation hint, not an identity/link grant.
/// Compare exact local titles (including known catalog aliases), preserving
/// punctuation and accents so different editions are not silently merged.
List<MediaEntry> exactMangaHandoffTitleMatches(
  MediaEntry requested,
  Iterable<MediaEntry> library,
) {
  if (requested.kind != MediaKind.book || requested.id != 'miauyomi:lookup') {
    return const [];
  }
  final title = normalizeMangaTitleForMatch(requested.title);
  if (title.isEmpty) return const [];
  return library
      .where(
        (entry) =>
            isDiscoverComic(entry) &&
            [
              entry.title,
              ...entry.comicCatalogTitles,
            ].any((value) => normalizeMangaTitleForMatch(value) == title),
      )
      .toList();
}

/// A missing or incompatible source response must never create a remote
/// match. Only a confirmed catalog identity and comic format can be added.
Future<({List<MediaEntry> existing, MediaEntry? candidate})>
resolveMangaWorkLink(
  MediaEntry requested,
  List<MediaEntry> library,
  Future<MediaEntry> Function(MediaEntry) fetch,
) async {
  final empty = (existing: <MediaEntry>[], candidate: null as MediaEntry?);
  if (requested.kind == MediaKind.book && requested.id == 'miauyomi:lookup') {
    return (
      existing: exactMangaHandoffTitleMatches(requested, library),
      candidate: null,
    );
  }
  if (requested.kind != MediaKind.book || !isMangaWorkLinkId(requested.id)) {
    return empty;
  }
  List<MediaEntry> matches(MediaEntry entry) =>
      library.where((item) => sameCatalogWork(item, entry)).toList();
  final direct = matches(requested);
  if (direct.isNotEmpty) return (existing: direct, candidate: null);
  final verified = await fetch(requested);
  if (verified.sourceUrl.isEmpty ||
      !sameCatalogWork(requested, verified) ||
      !isDiscoverComic(verified)) {
    return empty;
  }
  final aliases = matches(verified);
  return aliases.isEmpty
      ? (existing: <MediaEntry>[], candidate: verified)
      : (existing: aliases, candidate: null);
}

/// Only public catalog identities travel in a work link, never personal status,
/// rating, review, progress, credentials or local library IDs.
bool validWorkLinkId(MediaKind kind, String id) {
  final pattern = switch (kind) {
    MediaKind.series =>
      r'^(tmdb:tv:[0-9]{1,12}|imdb:tt[0-9]{1,12}|tvmaze:[0-9]{1,12})$',
    MediaKind.film => r'^(tmdb:movie:[0-9]{1,12}|imdb:tt[0-9]{1,12})$',
    MediaKind.anime => r'^(mal|anilist):[0-9]{1,12}$',
    MediaKind.game => r'^rawg:[0-9]{1,12}$',
    MediaKind.book => r'^isbn:97[89][0-9]{10}$',
  };
  return RegExp(pattern).hasMatch(id);
}

Uri? workShareUrl(MediaEntry entry) {
  final ids = catalogIdentifiers(
    entry,
  ).where((id) => validWorkLinkId(entry.kind, id)).toList()..sort();
  if (ids.isEmpty) return null;
  final id = ids.contains(entry.id) ? entry.id : ids.first;
  final title = String.fromCharCodes(entry.title.trim().runes.take(160));
  if (title.isEmpty) return null;
  return Uri.https('miau-conta.vercel.app', '/miauboxd/abrir', {
    'w': id,
    'k': entry.kind.name,
    't': title,
  });
}

/// Untrusted, Android-only draft metadata. Never a catalog identity.
const miauyomiDraftId = 'miauyomi:draft';

String? _draftText(Object? value, int max, {bool multiline = false}) {
  if (value is! String) return null;
  final invalid = multiline
      ? RegExp(r'[\x00-\x08\x0b-\x1f\x7f-\x9f\u2028\u2029\ufffd]')
      : RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029\ufffd]');
  if (invalid.hasMatch(value) ||
      value.runes.any((r) => r >= 0xd800 && r <= 0xdfff) ||
      value.runes.length > max) {
    return null;
  }
  // All fields are rendered as plain text. Strip HTML tags defensively;
  // the sender should already have converted its synopsis to plain text.
  return value.replaceAll(RegExp(r'<[^>]*>'), '').trim();
}

MediaEntry? parseMiauyomiDraftLink(String raw) {
  if (raw.length > 16384 || utf8.encode(raw).length > 16384) return null;
  try {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'miauboxd' ||
        uri.host != 'work' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.path.isNotEmpty ||
        uri.hasFragment) {
      return null;
    }
    final params = uri.queryParametersAll;
    const keys = ['w', 'k', 't', 'v', 'm'];
    if (params.length != keys.length ||
        keys.any((key) => params[key]?.length != 1) ||
        params['w']!.single != miauyomiDraftId ||
        params['k']!.single != 'book' ||
        params['v']!.single != '1') {
      return null;
    }
    final title = _draftText(params['t']!.single, 160);
    if (title == null || title.isEmpty) return null;
    final data = jsonDecode(params['m']!.single);
    if (data is! Map<String, dynamic> ||
        data.keys.any(
          (key) => !const {
            'author',
            'artist',
            'synopsis',
            'genres',
            'cover',
          }.contains(key),
        )) {
      return null;
    }
    final author = _draftText(data['author'] ?? '', 160);
    final artist = _draftText(data['artist'] ?? '', 160);
    final synopsis = _draftText(data['synopsis'] ?? '', 2400, multiline: true);
    if (author == null || artist == null || synopsis == null) return null;
    final rawGenres = data['genres'] ?? const [];
    if (rawGenres is! List || rawGenres.length > 12) return null;
    final genres = <String>{};
    for (final item in rawGenres) {
      final genre = _draftText(item, 60);
      if (genre == null || genre.isEmpty) return null;
      genres.add(genre);
    }
    // A custom draft has no verified provider identity. Do not fetch any
    // supplied cover URL, even HTTPS. The existing editor can choose a cover.
    if (data.containsKey('cover') && data['cover'] is! String) return null;
    return MediaEntry(
      id: miauyomiDraftId,
      kind: MediaKind.book,
      title: title,
      bookAuthor: author,
      synopsis: synopsis,
      genres: genres.toList(),
      platforms: const ['Quadrinhos'],
      bookImportDetails: {'draftArtist': artist},
    );
  } on FormatException {
    return null;
  }
}

MediaEntry? parseSharedWorkLink(String raw) {
  if (raw.length > 2400) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.hasFragment || uri.userInfo.isNotEmpty) return null;
  final https =
      uri.scheme == 'https' &&
      uri.host == 'miau-conta.vercel.app' &&
      uri.port == 443 &&
      uri.path == '/miauboxd/abrir';
  final custom =
      uri.scheme == 'miauboxd' &&
      uri.host == 'work' &&
      !uri.hasPort &&
      uri.path.isEmpty;
  if (!https && !custom && !isMiauboxdWebLink(uri)) return null;
  final params = uri.queryParametersAll;
  if (params.length != 3 ||
      ['w', 'k', 't'].any((key) => params[key]?.length != 1)) {
    return null;
  }
  final kind = MediaKind.values
      .where((kind) => kind.name == params['k']!.single)
      .firstOrNull;
  final id = params['w']!.single;
  final title = params['t']!.single.trim();
  if (kind == null ||
      (!validWorkLinkId(kind, id) &&
          !(custom &&
              kind == MediaKind.book &&
              (isMangaWorkLinkId(id) || id == 'miauyomi:lookup'))) ||
      title.isEmpty ||
      title.runes.length > 160 ||
      title.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    return null;
  }
  return MediaEntry(
    id: id,
    kind: kind,
    title: title,
    source: switch (id.split(':').first) {
      'tmdb' => 'TMDB',
      'imdb' => 'OMDb',
      'tvmaze' => 'TVmaze',
      'mal' => 'MyAnimeList',
      'anilist' => 'AniList',
      'kitsu' => 'Kitsu',
      'miauyomi' => 'Miauyomi',
      _ => 'RAWG',
    },
    externalIds: [id],
  );
}

const miauboxdWebOrigin = 'https://miauboxd.vercel.app/';

bool isMiauboxdWebLink(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == 'miauboxd.vercel.app' &&
    uri.port == 443 &&
    uri.path == '/' &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment;

String? parseWebProfileLink(Uri uri) {
  if (!isMiauboxdWebLink(uri)) return null;
  final params = uri.queryParametersAll;
  if (params.length != 1 || params['u']?.length != 1) return null;
  return normalizeProfileHandle(params['u']!.single);
}

/// Accept only the known public destination, not arbitrary URLs or auth data.
bool isValidWebShareLink(Uri uri) =>
    isMiauboxdWebLink(uri) &&
    (parseWebProfileLink(uri) != null ||
        parseSharedWorkLink(uri.toString()) != null);

import 'app_failure.dart';

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'library.dart';
import 'book_catalog.dart';
import 'discover_comics.dart';
import 'catalog_synopsis.dart';
import 'gutenberg_catalog.dart';
import 'mal_catalog_api.dart';
import 'manga_catalog.dart';
import 'shared_catalog.dart';
import 'api_cache.dart';
import 'cache_rules.dart' show isValidImdbId;
import 'search_intent_model.dart' show SearchIntentModel;

typedef JsonMap = Map<String, dynamic>;

class CatalogException implements Exception {
  const CatalogException(this.message);
  final String message;
}

String cleanText(Object? value) {
  if (value == null || value == 'N/A') return '';
  return value.toString().replaceAll(RegExp(r'<[^>]*>'), '').trim();
}

String preferredTitle(Object? localized, Object? original) {
  final title = cleanText(localized);
  return title.isNotEmpty ? title : cleanText(original);
}

String score(Object? value, String source, int maximum) =>
    value is num && value > 0 ? '$source $value/$maximum' : '';

// Ignore wording that rarely distinguishes titles in Portuguese and English.
const _titleConnectors = {
  'a',
  'as',
  'o',
  'os',
  'um',
  'uma',
  'uns',
  'umas',
  'e',
  'de',
  'da',
  'das',
  'do',
  'dos',
  'em',
  'na',
  'nas',
  'no',
  'nos',
  'ao',
  'aos',
  'por',
  'pra',
  'para',
  'com',
  'the',
  'of',
  'and',
  'in',
  'on',
  'to',
  'for',
  'an',
};

List<String> _titleWords(String value) =>
    SearchIntentModel.normalize(value)
        .split(' ')
        .where((word) => word.isNotEmpty && !_titleConnectors.contains(word))
        .toList();

bool _oneTitleEdit(String first, String second) {
  if (first.length < 5 ||
      second.length < 5 ||
      (first.length - second.length).abs() > 1) {
    return false;
  }
  final a = first.length <= second.length ? first : second;
  final b = first.length <= second.length ? second : first;
  var i = 0;
  var j = 0;
  while (i < a.length && a[i] == b[j]) {
    i++;
    j++;
  }
  if (i == a.length) return a.length != b.length;
  if (a.length == b.length) i++;
  j++;
  return a.substring(i) == b.substring(j);
}

List<MediaEntry> _rankLooseTitles(List<String> wanted, List<MediaEntry> rows) {
  final matches = <(int, int, MediaEntry)>[];
  for (final (index, row) in rows.indexed) {
    final title = _titleWords(row.title);
    final remaining = title.toList();
    final missing = <String>[];
    for (final word in wanted) {
      if (!remaining.remove(word)) missing.add(word);
    }
    if (missing.length > 1 ||
        (missing.isNotEmpty &&
            !remaining.any((word) => _oneTitleEdit(missing.single, word)))) {
      continue;
    }
    final score =
        (missing.isEmpty ? 12 : 0) +
        (title.join(' ') == wanted.join(' ') ? 10 : 0) -
        ((title.length - wanted.length).abs().clamp(0, 8).toInt());
    matches.add((score, index, row));
  }
  matches.sort((a, b) {
    final score = b.$1.compareTo(a.$1);
    return score != 0 ? score : a.$2.compareTo(b.$2);
  });
  return matches.map((row) => row.$3).toList();
}

/// A verified TMDB identity for the same media category. Never search a title
/// to guess a relationship, and reject conflicting identifiers.
(String, String)? similarTmdbIdentity(MediaEntry entry) {
  final type = switch (entry.kind) {
    MediaKind.film => 'movie',
    MediaKind.series => 'tv',
    _ => null,
  };
  if (type == null) return null;
  final ids = catalogIdentifiers(entry)
      .where((id) => id.startsWith('tmdb:'))
      .toSet();
  if (ids.length != 1 || !ids.single.startsWith('tmdb:$type:')) return null;
  final match = RegExp(r'^tmdb:(?:movie|tv):([1-9][0-9]{0,11})$')
      .firstMatch(ids.single);
  return match == null ? null : (type, match.group(1)!);
}

/// Metadata suggestions are distinct from TMDB's provider-defined relation.
bool supportsSimilarWorks(MediaEntry entry) {
  if (similarTmdbIdentity(entry) != null) return true;
  if (entry.kind == MediaKind.game) return !entry.isSoftware;
  return entry.kind == MediaKind.book &&
      !entry.isFanfic &&
      ![entry.id, ...entry.externalIds].any(isMangaCatalogId);
}

/// Exact public IDs; does not change the library's identity rules.
({String? openWork, String? googleVolume, String? isbn})? publicBookIdentity(
  MediaEntry entry,
) {
  if (entry.kind != MediaKind.book || !supportsSimilarWorks(entry)) return null;
  final raw = [entry.id, ...entry.externalIds];
  final works = {
    for (final id in raw)
      if (RegExp(r'^openlibrary:/works/OL[0-9]{1,12}W$').hasMatch(id))
        id.substring('openlibrary:'.length),
  };
  final google = {
    for (final id in raw)
      if (RegExp(r'^google:[A-Za-z0-9_-]{1,40}$').hasMatch(id))
        id.substring('google:'.length),
  };
  final isbns = {
    for (final id in catalogIdentifiers(entry))
      if (id.startsWith('isbn:')) id.substring(5),
  };
  if (works.length > 1 ||
      google.length > 1 ||
      isbns.length > 1 ||
      (works.isEmpty && google.isEmpty && isbns.isEmpty)) {
    return null;
  }
  return (
    openWork: works.firstOrNull,
    googleVolume: google.firstOrNull,
    isbn: isbns.firstOrNull,
  );
}

String _similarLabel(String value) =>
    value.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

List<String> sharedSimilarGenres(MediaEntry source, MediaEntry candidate) {
  final known = source.genres
      .map(_similarLabel)
      .where((v) => v.isNotEmpty)
      .toSet();
  final seen = <String>{};
  return [
    for (final genre in candidate.genres)
      if (known.contains(_similarLabel(genre)) &&
          seen.add(_similarLabel(genre)))
        genre.trim(),
  ];
}

/// A name overlap is evidence, not proof that two person identities are equal.
bool sharedSimilarAuthor(MediaEntry source, MediaEntry candidate) =>
    source.kind == MediaKind.book &&
    candidate.kind == MediaKind.book &&
    _similarLabel(source.bookAuthor).isNotEmpty &&
    _similarLabel(source.bookAuthor) == _similarLabel(candidate.bookAuthor);

const _genericBookSubjects = {
  'fiction',
  'ficção',
  'literature',
  'literatura',
  'books',
  'livros',
  'nonfiction',
  'non-fiction',
  'general',
  'geral',
  'accessible book',
  'protected daisy',
  'in library',
};
const _genericGameGenres = {'action', 'ação', 'adventure', 'aventura'};

List<String> similarBookSubjects(MediaEntry entry) => entry.genres
    .where(
      (value) =>
          _similarLabel(value).isNotEmpty &&
          !_genericBookSubjects.contains(_similarLabel(value)),
    )
    .toList();

int _metadataSimilarityScore(MediaEntry current, MediaEntry candidate) {
  final common = sharedSimilarGenres(current, candidate);
  if (current.kind == MediaKind.book) {
    final useful = common
        .where((name) => !_genericBookSubjects.contains(_similarLabel(name)))
        .length;
    return useful * 2 + (sharedSimilarAuthor(current, candidate) ? 3 : 0);
  }
  final useful = common
      .where((name) => !_genericGameGenres.contains(_similarLabel(name)))
      .length;
  return useful == 0 ? 0 : common.length + useful;
}

Set<String> _similarBookWorkIds(MediaEntry entry) => {
  for (final id in [entry.id, ...entry.externalIds])
    if (RegExp(r'^openlibrary:/works/OL[0-9]{1,12}W$').hasMatch(id)) id,
};

bool _metadataRelatedIdentity(MediaEntry candidate) =>
    candidate.kind == MediaKind.book
    ? _similarBookWorkIds(candidate).length == 1
    : catalogIdentifiers(candidate)
              .where((id) => RegExp(r'^rawg:[1-9][0-9]{0,11}$').hasMatch(id))
              .length ==
          1;

List<MediaEntry> _metadataSimilarCandidates(
  MediaEntry current,
  Iterable<MediaEntry> candidates,
) {
  final currentWorkIds = _similarBookWorkIds(current);
  final ranked = <(int, int, MediaEntry)>[];
  for (final (index, item) in candidates.indexed) {
    if (item.kind != current.kind ||
        !supportsSimilarWorks(item) ||
        item.title.trim().isEmpty ||
        !_metadataRelatedIdentity(item) ||
        sameCatalogWork(current, item) ||
        _sameSimilarTitle(current, item) ||
        currentWorkIds.intersection(_similarBookWorkIds(item)).isNotEmpty) {
      continue;
    }
    final score = _metadataSimilarityScore(current, item);
    if (score > 0) ranked.add((score, index, item));
  }
  ranked.sort((a, b) {
    final score = b.$1.compareTo(a.$1);
    return score == 0 ? a.$2.compareTo(b.$2) : score;
  });
  final result = <MediaEntry>[];
  for (final row in ranked) {
    final item = row.$3;
    if (result.any(
      (old) =>
          sameCatalogWork(old, item) ||
          _sameSimilarTitle(old, item) ||
          _similarBookWorkIds(old)
              .intersection(_similarBookWorkIds(item))
              .isNotEmpty,
    )) {
      continue;
    }
    result.add(item);
    if (result.length == 12) break;
  }
  return result;
}

bool _sameSimilarTitle(MediaEntry first, MediaEntry second) =>
    _similarLabel(first.title) == _similarLabel(second.title);

/// Preserve provider order and exact identities. Repeated results and the
/// current work (including a saved alias) are never suggested to itself.
List<MediaEntry> similarWorkCandidates(
  MediaEntry current,
  Iterable<MediaEntry> candidates,
) {
  final seen = <(String, String)>{};
  final identity = similarTmdbIdentity(current);
  if (identity == null) {
    return supportsSimilarWorks(current)
        ? _metadataSimilarCandidates(current, candidates)
        : const [];
  }
  final result = <MediaEntry>[];
  for (final candidate in candidates) {
    final candidateId = similarTmdbIdentity(candidate);
    if (candidate.kind != current.kind ||
        candidate.title.trim().isEmpty ||
        candidateId == null ||
        candidateId == identity ||
        sameCatalogWork(current, candidate) ||
        !seen.add(candidateId)) {
      continue;
    }
    result.add(candidate);
    if (result.length == 12) break;
  }
  return result;
}

class Catalog {
  Catalog(this.client, {BookCatalog? books, MangaCatalog? manga})
    : _bookCatalog = books ?? BookCatalog(client, specializedSources: true),
      _mangaCatalog = manga ?? MangaCatalog(client);
  final http.Client client;
  final BookCatalog _bookCatalog;
  final MangaCatalog _mangaCatalog;

  static Future<T> _books<T>(Future<T> Function() lookup) async {
    try {
      return await lookup();
    } on http.ClientException {
      throw CatalogException(AppFailure.message(FailureKind.connection));
    }
  }

  Future<dynamic> get(Uri uri) async {
    try {
      final shared = sharedCatalogRequest(uri);
      var response = shared != null && client is! ApiCacheClient
          ? await requestSharedCatalog(shared)
          : await client
                .get(uri)
                .timeout(
                  shared != null ||
                          (client is ApiCacheClient && sharedCatalogEnabled)
                      ? const Duration(seconds: 60)
                      : const Duration(seconds: 15),
                );
      if (client is! ApiCacheClient &&
          shared == null &&
          catalogQuotaExceeded(response)) {
        final alternative = personalCatalogFallback(uri);
        final request = alternative == null
            ? null
            : sharedCatalogRequest(alternative);
        if (request != null) {
          try {
            final result = await requestSharedCatalog(request);
            if (result.statusCode == 200 && !catalogQuotaExceeded(result)) {
              response = result;
            }
          } catch (_) {
            // Preserve the original quota error if the shared service fails.
          }
        }
      }
      if (shared != null) {
        final message = sharedCatalogError(response);
        if (message != null) throw CatalogException(message);
      }
      if (response.statusCode == 429) {
        throw CatalogException(AppFailure.message(FailureKind.rateLimited));
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw CatalogException(AppFailure.message(FailureKind.credentials));
      }
      if (response.statusCode != 200 &&
          ApiCacheClient.isNotFound(response, shared: shared != null)) {
        throw const CatalogException('Item não encontrado neste catálogo.');
      }
      if (response.statusCode != 200) {
        throw CatalogException(
          AppFailure.message(AppFailure.fromStatus(response.statusCode)),
        );
      }
      return jsonDecode(catalogJsonBody(response));
    } on TimeoutException {
      throw CatalogException(AppFailure.message(FailureKind.timeout));
    } on http.ClientException {
      throw CatalogException(AppFailure.message(FailureKind.connection));
    } on FormatException {
      throw CatalogException(AppFailure.message(FailureKind.invalidData));
    }
  }

  static List<MediaEntry> _bookEntries(List<BookEdition> books) => books
      .map(
        (book) => MediaEntry(
          id: book.id,
          title: book.title,
          kind: MediaKind.book,
          bookAuthor: book.author,
          bookPublisher: book.publisher,
          bookIsbn: book.isbn,
          bookLanguage: book.language,
          genres: book.subjects,
          synopsis: cleanCatalogSynopsis(book.description),
          total: book.pageCount ?? 0,
          poster: book.coverUrl,
          source: book.provider,
          sourceUrl: book.sourceUrl.isNotEmpty
              ? book.sourceUrl
              : book.isbn.isNotEmpty
              ? 'https://openlibrary.org/isbn/${book.isbn}'
              : book.id.startsWith('openlibrary:/works/')
              ? 'https://openlibrary.org${book.id.substring('openlibrary:'.length)}'
              : '',
          releaseYear: book.displayWorkYear,
          bookEditionYear: book.hasDistinctEditionYear ? book.editionYear : '',
        ),
      )
      .toList();

  Future<List<MediaEntry>> discoverComics(String query, {int page = 1}) async {
    final term = query.trim();
    if (term.isEmpty) return _mangaCatalog.popular(page: page);
    final isbn = BookCatalog.normalizedIsbn(term);
    if (page < 1 || page > 5 || term.length < 2 || term.length > 160) {
      return const [];
    }
    if (isbn.isNotEmpty && page != 1) return const [];
    final managed = client is ApiCacheClient ? client as ApiCacheClient : null;
    void ensureActive() {
      if (managed?.cancelled ?? false) {
        throw CatalogException(AppFailure.message(FailureKind.connection));
      }
    }

    ensureActive();
    Future<List<MediaEntry>?> attempt(
      Future<List<MediaEntry>> Function() search,
    ) async {
      try {
        return await search();
      } on Exception {
        ensureActive();
        return null;
      }
    }

    List<MediaEntry> hqs(List<BookEdition> books) =>
        _bookEntries(books)
            .where(
              (entry) =>
                  discoverComicSubtypes(entry).contains(DiscoverComicSubtype.hq),
            )
            .toList();

    Future<List<MediaEntry>?> bibliography() async {
      final primary = await attempt(
        () async => hqs(
          await _books(() => _bookCatalog.searchComicMetadata(term)),
        ),
      );
      ensureActive();
      if (primary != null && primary.isNotEmpty) return primary;
      final apple = await attempt(
        () async => hqs(
          await _books(() => _bookCatalog.searchAppleComicMetadata(term)),
        ),
      );
      return apple ?? primary;
    }

    final results = await Future.wait<List<MediaEntry>?>([
      if (isbn.isEmpty)
        attempt(
          () => _mangaCatalog.search(term, page: page, requireAvailable: true),
        ),
      if (page == 1) bibliography(),
    ]);
    ensureActive();
    if (results.every((result) => result == null)) {
      throw const CatalogException(
        'Catálogos de quadrinhos indisponíveis no momento.',
      );
    }
    // ISBN is an edition identity; no fuzzy manga lookup or title merging.
    return uniqueCatalogWorks(
      results.whereType<List<MediaEntry>>().expand((result) => result),
    );
  }

  Future<List<MediaEntry>> _discoverBooks(BookDiscovery chart, int page) async {
    try {
      return _bookEntries(
        await _books(() => _bookCatalog.discover(chart, page: page)),
      );
    } on BookDiscoveryUnavailable {
      throw const CatalogException(
        'Catálogo de livros indisponível no momento.',
      );
    }
  }

  Future<({List<MediaEntry> entries, bool hasNext})> discoverComicBrowsePage({
    required int page,
    List<String> origins = const [],
  }) => _mangaCatalog.browsePage(page: page, origins: origins);

  Future<({List<String> urls, bool complete})> rawgGameStores(
    String catalogId,
    String rawg,
  ) async {
    final key = catalogAccessKey(rawg);
    if (!RegExp(r'^rawg:[1-9][0-9]*$').hasMatch(catalogId) || key.isEmpty) {
      return (urls: const <String>[], complete: false);
    }
    final id = catalogId.substring(5);
    final data = await get(
      Uri.https('api.rawg.io', '/api/games/$id/stores', {
        'key': key,
        'page_size': '20',
      }),
    ) as JsonMap;
    final rows = data['results'];
    final urls = <String>[];
    if (rows is! List) return (urls: urls, complete: false);
    for (final row in rows) {
      if (row is! JsonMap || row['url'] is! String) continue;
      final url = cleanText(row['url']);
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !const {'http', 'https'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        continue;
      }
      // Other stores are allowed: completeness is independent of whether
      // a valid product URL can establish a Steam or PlayStation identity.
      urls.add(url);
    }
    final count = data['count'];
    return (
      urls: urls,
      complete:
          data.containsKey('next') &&
          data['next'] == null &&
          urls.length == rows.length &&
          (!data.containsKey('count') ||
              (count is int && count == rows.length)),
    );
  }

  Future<List<MediaEntry>> trending(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
  }) async {
    tmdb = catalogAccessKey(tmdb);
    rawg = catalogAccessKey(rawg);
    if (kind == MediaKind.book) {
      return _discoverBooks(BookDiscovery.trending, page);
    }
    if (kind == MediaKind.anime) return animeCatalog('', page, trending: true);
    if (kind == MediaKind.game) {
      // RAWG has no weekly trending chart: use popular games released recently.
      if (rawg.isEmpty) {
        throw const CatalogException('Configure a chave RAWG nos Ajustes.');
      }
      final now = DateTime.now();
      String date(DateTime value) => value.toIso8601String().split('T').first;
      final data = await get(
        Uri.https('api.rawg.io', '/api/games', {
          'key': rawg,
          'page': '$page',
          'page_size': '15',
          'ordering': '-added',
          'dates':
              '${date(now.subtract(const Duration(days: 90)))},${date(now)}',
        }),
      ) as JsonMap;
      return (data['results'] as List)
          .whereType<JsonMap>()
          .map(
            (row) => MediaEntry(
              id: 'rawg:${row['id']}',
              title: cleanText(row['name']),
              kind: kind,
              poster: cleanText(row['background_image']),
              source: 'RAWG',
              sourceUrl: 'https://rawg.io/games/${row['slug']}',
              externalRating: score(row['metacritic'], 'Metacritic', 100),
            ),
          )
          .toList();
    }
    if (tmdb.isEmpty) {
      throw const CatalogException('Configure a chave TMDB nos Ajustes.');
    }
    final type = kind == MediaKind.film ? 'movie' : 'tv';
    final data = await get(
      Uri.https('api.themoviedb.org', '/3/trending/$type/week', {
        'api_key': tmdb,
        'language': 'pt-BR',
        'page': '$page',
      }),
    ) as JsonMap;
    return (data['results'] as List)
        .whereType<JsonMap>()
        .where((row) => row['adult'] != true)
        .map(
          (row) => MediaEntry(
            id: 'tmdb:$type:${row['id']}',
            title: preferredTitle(
              row['title'] ?? row['name'],
              row['original_title'] ?? row['original_name'],
            ),
            kind: kind,
            synopsis: cleanText(row['overview']),
            poster: cleanText(row['poster_path']).isEmpty
                ? ''
                : 'https://image.tmdb.org/t/p/w342${row['poster_path']}',
            source: 'TMDB',
            sourceUrl: 'https://www.themoviedb.org/$type/${row['id']}',
            genres: tmdbDiscoveryGenres(kind, row['genre_ids']),
            externalRating: score(row['vote_average'], 'TMDB', 10),
          ),
        )
        .toList();
  }

  /// Recent first premieres, or verified subsequent season premieres.
  Future<List<MediaEntry>> seriesPremieres({
    String tmdb = '',
    int page = 1,
    bool returning = false,
    DateTime? today,
  }) async {
    tmdb = catalogAccessKey(tmdb);
    if (tmdb.isEmpty) {
      throw const CatalogException('Configure a chave TMDB nos Ajustes.');
    }
    final now = today ?? DateTime.now();
    final end = DateTime(now.year, now.month, now.day);
    final start = end.subtract(const Duration(days: 90));
    String date(DateTime value) => value.toIso8601String().split('T').first;
    final data = await get(
      Uri.https('api.themoviedb.org', '/3/discover/tv', {
        'api_key': tmdb,
        'language': 'pt-BR',
        'page': '$page',
        'include_adult': 'false',
        'sort_by': 'popularity.desc',
        if (returning) ...{
          'air_date.gte': date(start),
          'air_date.lte': date(end),
          'first_air_date.lte': date(start.subtract(const Duration(days: 1))),
        } else ...{
          'first_air_date.gte': date(start),
          'first_air_date.lte': date(end),
        },
      }),
    ) as JsonMap;
    final rows = (data['results'] as List? ?? [])
        .whereType<JsonMap>()
        .where((row) => row['adult'] != true && row['id'] is int)
        .toList();
    final verified = <JsonMap>[];
    bool recentDate(Object? value) {
      final parsed = DateTime.tryParse(cleanText(value));
      return parsed != null && !parsed.isBefore(start) && !parsed.isAfter(end);
    }

    if (returning) {
      // TMDB discover filters episode air dates, not season premiere dates.
      // Inspect at most one result page, with bounded concurrency.
      for (var i = 0; i < rows.length; i += 4) {
        final batch = await Future.wait(
          rows.skip(i).take(4).map((row) async {
            final details = await get(
              Uri.https('api.themoviedb.org', "/3/tv/${row['id']}", {
                'api_key': tmdb,
                'language': 'pt-BR',
              }),
            ) as JsonMap;
            final recentSeason = (details['seasons'] as List? ?? [])
                .whereType<JsonMap>()
                .any(
                  (season) =>
                      (season['season_number'] as num? ?? 0) > 1 &&
                      recentDate(season['air_date']),
                );
            return recentSeason ? row : null;
          }),
        );
        verified.addAll(batch.whereType<JsonMap>());
      }
    } else {
      verified.addAll(rows.where((row) => recentDate(row['first_air_date'])));
    }
    return verified.map((row) {
      final id = row['id'];
      final poster = cleanText(row['poster_path']);
      return MediaEntry(
        id: 'tmdb:tv:$id',
        title: preferredTitle(row['name'], row['original_name']),
        kind: MediaKind.series,
        synopsis: cleanText(row['overview']),
        poster: poster.isEmpty ? '' : 'https://image.tmdb.org/t/p/w342$poster',
        source: 'TMDB',
        sourceUrl: 'https://www.themoviedb.org/tv/$id',
        genres: tmdbDiscoveryGenres(MediaKind.series, row['genre_ids']),
        externalRating: score(row['vote_average'], 'TMDB', 10),
        releaseYear: cleanText(row['first_air_date']).split('-').first,
      );
    }).toList();
  }

  /// One bounded page from the existing TMDB provider. Its similar endpoint
  /// uses genre/keyword evidence, not a guaranteed personal recommendation.
  Future<List<MediaEntry>> similarWorks(
    MediaEntry entry, {
    String tmdb = '',
    String rawg = '',
    void Function(MediaEntry)? onComparisonSource,
  }) async {
    if (entry.kind == MediaKind.book && supportsSimilarWorks(entry)) {
      final identity = publicBookIdentity(entry);
      if (identity == null) return const [];
      var comparison = entry;
      if (similarBookSubjects(entry).isEmpty &&
          entry.bookAuthor.trim().isEmpty) {
        final id = identity.openWork != null
            ? 'openlibrary:${identity.openWork}'
            : identity.googleVolume != null
            ? 'google:${identity.googleVolume}'
            : 'isbn:${identity.isbn}';
        final detail = await _books(
          () => identity.openWork == null && identity.googleVolume == null
              ? _bookCatalog.exactIsbnSimilarityDetails(identity.isbn!)
              : _bookCatalog.details(id, ''),
        );
        if (detail != null &&
            (identity.openWork != null ||
                identity.isbn == null ||
                detail.isbn == identity.isbn)) {
          // Enrich only transient comparison metadata, not the saved book.
          comparison = MediaEntry.fromJson({
            ...entry.toJson(),
            if (entry.bookAuthor.trim().isEmpty) 'bookAuthor': detail.author,
            'genres': {...entry.genres, ...detail.subjects}.toList(),
            'externalIds': {
              ...entry.externalIds,
              if (detail.workKey.isNotEmpty) 'openlibrary:${detail.workKey}',
            }.toList(),
          });
        }
      }
      onComparisonSource?.call(comparison);
      final books = await _books(
        () => _bookCatalog.similarMetadata(
          subjects: similarBookSubjects(comparison),
          author: comparison.bookAuthor,
        ),
      );
      return similarWorkCandidates(comparison, _bookEntries(books));
    }
    if (entry.kind == MediaKind.game && supportsSimilarWorks(entry)) {
      if (entry.genres.isEmpty) return const [];
      // Reuse the already-authorized/cached RAWG popular page instead of
      // broadening the hosted proxy's allowlist or inventing a genre filter.
      return similarWorkCandidates(
        entry,
        await popular(MediaKind.game, rawg: rawg),
      );
    }
    final identity = similarTmdbIdentity(entry);
    if (identity == null) return const [];
    tmdb = catalogAccessKey(tmdb);
    if (tmdb.isEmpty) {
      throw const CatalogException('Configure a chave TMDB nos Ajustes.');
    }
    final (type, id) = identity;
    final data = await get(
      Uri.https('api.themoviedb.org', '/3/$type/$id/similar', {
        'api_key': tmdb,
        'language': 'pt-BR',
        'page': '1',
      }),
    );
    if (data is! JsonMap || data['results'] is! List) {
      throw CatalogException(AppFailure.message(FailureKind.invalidData));
    }
    final candidates = <MediaEntry>[];
    for (final row in (data['results'] as List).whereType<JsonMap>()) {
      final number = row['id'];
      if (number is! int ||
          number <= 0 ||
          number > 999999999999 ||
          row['adult'] == true ||
          (row['media_type'] != null && row['media_type'] != type)) {
        continue;
      }
      final title = type == 'movie'
          ? preferredTitle(row['title'], row['original_title'])
          : preferredTitle(row['name'], row['original_name']);
      if (title.isEmpty) continue;
      final poster = cleanText(row['poster_path']);
      candidates.add(
        MediaEntry(
          id: 'tmdb:$type:$number',
          title: title,
          kind: entry.kind,
          synopsis: cleanText(row['overview']),
          poster:
              RegExp(r'^/[A-Za-z0-9_-]+\.(?:jpg|jpeg|png|webp)$')
                  .hasMatch(poster)
              ? 'https://image.tmdb.org/t/p/w342$poster'
              : '',
          source: 'TMDB',
          sourceUrl: 'https://www.themoviedb.org/$type/$number',
          externalRating: score(row['vote_average'], 'TMDB', 10),
          genres: tmdbDiscoveryGenres(entry.kind, row['genre_ids']),
          releaseYear: cleanText(
            type == 'movie' ? row['release_date'] : row['first_air_date'],
          ).split('-').first,
        ),
      );
    }
    return similarWorkCandidates(entry, candidates);
  }

  Future<List<MediaEntry>> popular(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
    bool recent = false,
    String query = '',
    String language = 'pt-BR',
  }) async {
    tmdb = catalogAccessKey(tmdb);
    rawg = catalogAccessKey(rawg);
    if (kind == MediaKind.film || kind == MediaKind.series) {
      if (tmdb.isEmpty) {
        throw const CatalogException('Configure a chave TMDB nos Ajustes.');
      }
      final type = kind == MediaKind.film ? 'movie' : 'tv';
      final endpoint = query.isNotEmpty
          ? '/3/search/$type'
          : '/3/$type/${recent ? (kind == MediaKind.film ? 'now_playing' : 'on_the_air') : 'popular'}';
      final data = await get(
        Uri.https('api.themoviedb.org', endpoint, {
          'api_key': tmdb,
          'language': language,
          'page': '$page',
          if (query.isNotEmpty) 'query': query,
          'include_adult': 'false',
        }),
      ) as JsonMap;
      return (data['results'] as List)
          .cast<JsonMap>()
          .where((row) => row['adult'] != true)
          .map((row) {
            final id = row['id'];
            final poster = cleanText(row['poster_path']);
            return MediaEntry(
              id: 'tmdb:$type:$id',
              title: preferredTitle(
                row['title'] ?? row['name'],
                row['original_title'] ?? row['original_name'],
              ),
              kind: kind,
              synopsis: cleanText(row['overview']),
              poster: poster.isEmpty
                  ? ''
                  : 'https://image.tmdb.org/t/p/w342$poster',
              source: 'TMDB',
              sourceUrl: 'https://www.themoviedb.org/$type/$id',
              externalRating: score(row['vote_average'], 'TMDB', 10),
              genres: tmdbDiscoveryGenres(kind, row['genre_ids']),
              releaseYear: cleanText(
                row['release_date'] ?? row['first_air_date'],
              ).split('-').first,
            );
          })
          .toList();
    }
    if (kind == MediaKind.book) {
      if (query.trim().isNotEmpty) return search(kind, query, page: page);
      return _discoverBooks(
        recent ? BookDiscovery.recent : BookDiscovery.popular,
        page,
      );
    }
    if (kind == MediaKind.anime) {
      if (query.isNotEmpty) return search(kind, query, page: page);
      return animeCatalog('', page, recent: recent);
    }

    if (rawg.isEmpty) {
      throw const CatalogException('Configure a chave RAWG nos Ajustes.');
    }
    if (query.isNotEmpty) return search(kind, query, rawg: rawg, page: page);
    final now = DateTime.now();
    String date(DateTime d) => d.toIso8601String().split('T').first;
    final data = await get(
      Uri.https('api.rawg.io', '/api/games', {
        'key': rawg,
        'page': '$page',
        'page_size': '15',
        'ordering': recent ? '-released' : '-added',
        if (recent)
          'dates':
              '${date(now.subtract(const Duration(days: 90)))},${date(now)}',
      }),
    ) as JsonMap;
    return (data['results'] as List)
        .cast<JsonMap>()
        .map(
          (row) => MediaEntry(
            id: "rawg:${row['id']}",
            title: cleanText(row['name']),
            kind: kind,
            poster: cleanText(row['background_image']),
            source: 'RAWG',
            sourceUrl: "https://rawg.io/games/${row['slug']}",
            externalRating: score(row['metacritic'], 'Metacritic', 100),
            genres: (row['genres'] as List? ?? [])
                .whereType<JsonMap>()
                .map((genre) => cleanText(genre['name']))
                .where((name) => name.isNotEmpty)
                .toList(),
            releaseYear: cleanText(row['released']).split('-').first,
          ),
        )
        .toList();
  }

  Future<List<MediaEntry>> search(
    MediaKind kind,
    String query, {
    String omdb = '',
    String rawg = '',
    String tmdb = '',
    int page = 1,
  }) async {
    tmdb = catalogAccessKey(tmdb);
    rawg = catalogAccessKey(rawg);
    omdb = catalogAccessKey(omdb);
    final q = query.trim();
    if (q.isEmpty) return [];
    if (tmdb.isNotEmpty &&
        (kind == MediaKind.film || kind == MediaKind.series)) {
      try {
        final localized = await popular(kind, tmdb: tmdb, query: q, page: page);
        if (localized.isNotEmpty) return localized;
        final international = await popular(
          kind,
          tmdb: tmdb,
          query: q,
          page: page,
          language: 'en-US',
        );
        if (international.isNotEmpty) return international;
        // Only broaden a first-page miss. Use one extra query at most, and
        // filter its results locally instead of showing unrelated works.
        final words = _titleWords(q);
        if (page == 1 && q.length <= 120 && words.length >= 3) {
          final anchor = words.where((word) => word.length >= 4).firstOrNull;
          if (anchor != null && anchor != q.toLowerCase()) {
            final broad = await popular(kind, tmdb: tmdb, query: anchor);
            final nearby = _rankLooseTitles(words, broad);
            if (nearby.isNotEmpty) return nearby;
          }
        }
      } catch (_) {
        // Preserve the existing providers when TMDB is unavailable.
      }
    }
    if (page == 1 &&
        tmdb.isNotEmpty &&
        (kind == MediaKind.film || kind == MediaKind.series)) {
      final aliases = await findByPortugueseAlias(kind, q, tmdb);
      if (aliases.isNotEmpty) return aliases;
    }
    switch (kind) {
      case MediaKind.book:
        if (page != 1) return [];
        final managed = switch (client) {
          final ApiCacheClient client => client,
          _ => null,
        };
        void ensureActive() {
          if (managed?.cancelled ?? false) {
            throw CatalogException(AppFailure.message(FailureKind.connection));
          }
        }

        ensureActive();
        await GutenbergLocalCatalog.restore();
        ensureActive();
        final local =
            GutenbergLocalCatalog.installed?.search(q) ?? const <MediaEntry>[];
        Object? bookError;
        var editions = const <BookEdition>[];
        try {
          editions = await _books(() => _bookCatalog.search(q));
        } catch (error) {
          bookError = error;
        }
        ensureActive();
        final books = uniqueCatalogWorks([...local, ..._bookEntries(editions)]);
        // The usual book search is authoritative if it yields a useful match.
        // Do not send unrelated manga requests on disk-cache hits or ISBN lookups.
        if (local.isNotEmpty ||
            editions.any((book) => BookCatalog.matchesSearchQuery(book, q)) ||
            (managed?.cacheOnly ?? false)) {
          if (books.isEmpty && bookError != null) throw bookError;
          return books;
        }
        var manga = const <MediaEntry>[];
        try {
          manga = await _mangaCatalog.search(q);
        } catch (_) {
          ensureActive();
        }
        ensureActive();
        final combined = uniqueCatalogWorks([...manga, ...books]);
        if (combined.isEmpty && bookError != null) throw bookError;
        return combined;
      case MediaKind.film:
        if (omdb.isEmpty) {
          throw const CatalogException('Configure a chave OMDb nos Ajustes.');
        }
        final data = await get(
          Uri.https('www.omdbapi.com', '/', {
            'apikey': omdb,
            's': q,
            'type': 'movie',
            'page': '$page',
          }),
        ) as JsonMap;
        if (data['Response'] == 'False') {
          if (data['Error'] == 'Movie not found!') return [];
          throw const CatalogException(
            'Consulta OMDb recusada. Confira a chave.',
          );
        }
        return (data['Search'] as List).cast<JsonMap>().map((row) {
          final id = row['imdbID'];
          return MediaEntry(
            id: 'imdb:$id',
            title: cleanText(row['Title']),
            kind: kind,
            poster: cleanText(row['Poster']),
            source: 'OMDb / IMDb',
            sourceUrl: 'https://www.imdb.com/title/$id/',
          );
        }).toList();
      case MediaKind.series:
        if (page > 1) return [];
        final data = await get(
          Uri.https('api.tvmaze.com', '/search/shows', {'q': q}),
        ) as List;
        return data.cast<JsonMap>().map((row) {
          final show = row['show'] as JsonMap;
          final id = show['id'];
          final imdb = (show['externals'] as JsonMap?)?['imdb'];
          return MediaEntry(
            id: 'tvmaze:$id',
            externalIds: [
              if (imdb is String && RegExp(r'^tt[0-9]+$').hasMatch(imdb))
                'imdb:$imdb',
            ],
            releaseYear: cleanText(show['premiered']).split('-').first,
            title: cleanText(show['name']),
            kind: kind,
            synopsis: cleanText(show['summary']),
            poster: cleanText((show['image'] as JsonMap?)?['medium']),
            source: 'TVmaze (CC BY-SA)',
            sourceUrl: cleanText(show['url']),
            externalRating: score(
              (show['rating'] as JsonMap?)?['average'],
              'TVmaze',
              10,
            ),
          );
        }).toList();
      case MediaKind.anime:
        return animeCatalog(q, page);
      case MediaKind.game:
        if (rawg.isEmpty) {
          throw const CatalogException('Configure a chave RAWG nos Ajustes.');
        }
        final data = await get(
          Uri.https('api.rawg.io', '/api/games', {
            'key': rawg,
            'search': q,
            'page': '$page',
            'page_size': '15',
          }),
        ) as JsonMap;
        return (data['results'] as List).cast<JsonMap>().map((row) {
          final id = row['id'];
          return MediaEntry(
            id: 'rawg:$id',
            title: cleanText(row['name']),
            kind: kind,
            poster: cleanText(row['background_image']),
            source: 'RAWG',
            sourceUrl: 'https://rawg.io/games/${row['slug']}',
            externalRating: score(row['metacritic'], 'Metacritic', 100),
            releaseYear: cleanText(row['released']).split('-').first,
            platforms: (row['platforms'] as List? ?? [])
                .whereType<JsonMap>()
                .map(
                  (value) =>
                      cleanText((value['platform'] as JsonMap?)?['name']),
                )
                .where((name) => name.isNotEmpty)
                .toList(),
          );
        }).toList();
    }
  }

  Future<List<MediaEntry>> findByPortugueseAlias(
    MediaKind kind,
    String query,
    String tmdb,
  ) async {
    try {
      final matches = await get(
        Uri.https('www.wikidata.org', '/w/api.php', {
          'action': 'wbsearchentities',
          'search': query,
          'language': 'pt',
          'uselang': 'pt',
          'type': 'item',
          'limit': '5',
          'format': 'json',
        }),
      ) as JsonMap;
      final normalized = query.trim().toLowerCase();
      final ids = <String>[];
      for (final match in (matches['search'] as List).cast<JsonMap>()) {
        final alias = match['match'] as JsonMap?;
        final label = cleanText(alias?['text'] ?? match['label']);
        final id = cleanText(match['id']);
        if (label.toLowerCase() == normalized &&
            RegExp(r'^Q[0-9]+$').hasMatch(id)) {
          ids.add(id);
        }
      }
      if (ids.isEmpty) return [];
      final entities = await get(
        Uri.https('www.wikidata.org', '/w/api.php', {
          'action': 'wbgetentities',
          'ids': ids.join('|'),
          'props': 'claims',
          'format': 'json',
        }),
      ) as JsonMap;
      final entries = <String, MediaEntry>{};
      final type = kind == MediaKind.film ? 'movie' : 'tv';
      for (final entity in (entities['entities'] as JsonMap).values) {
        final claims = (entity as JsonMap)['claims'] as JsonMap?;
        for (final claim in (claims?['P345'] as List? ?? []).cast<JsonMap>()) {
          final snak = claim['mainsnak'] as JsonMap?;
          final value = cleanText((snak?['datavalue'] as JsonMap?)?['value']);
          if (!RegExp(r'^tt[0-9]+$').hasMatch(value)) continue;
          final data = await get(
            Uri.https('api.themoviedb.org', '/3/find/$value', {
              'api_key': tmdb,
              'external_source': 'imdb_id',
              'language': 'pt-BR',
            }),
          ) as JsonMap;
          for (final row
              in (data['${type}_results'] as List? ?? []).cast<JsonMap>()) {
            if (row['adult'] == true) continue;
            final id = row['id'];
            final title = preferredTitle(
              row['title'] ?? row['name'],
              row['original_title'] ?? row['original_name'],
            );
            if (id is! int || title.isEmpty) continue;
            final poster = cleanText(row['poster_path']);
            final entry = MediaEntry(
              id: 'tmdb:$type:$id',
              title: title,
              kind: kind,
              synopsis: cleanText(row['overview']),
              poster: poster.isEmpty
                  ? ''
                  : 'https://image.tmdb.org/t/p/w342$poster',
              source: 'TMDB',
              sourceUrl: 'https://www.themoviedb.org/$type/$id',
              externalRating: score(row['vote_average'], 'TMDB', 10),
            );
            entries[entry.id] = entry;
          }
        }
      }
      return entries.values.toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<MediaEntry>> animeCatalog(
    String q,
    int page, {
    bool recent = false,
    bool trending = false,
  }) async {
    try {
      return await animeAniList(q, page, recent: recent, trending: trending);
    } catch (_) {
      final path = q.isNotEmpty
          ? '/anime'
          : recent
          ? '/seasons/now'
          : '/top/anime';
      final data = await get(
        tenraiUri(path, {
          'page': '$page',
          'limit': '15',
          'sfw': 'true',
          if (q.isNotEmpty) 'q': q,
          if (q.isEmpty && !recent)
            'filter': trending ? 'airing' : 'bypopularity',
        }),
      ) as JsonMap;
      return (data['data'] as List).cast<JsonMap>().map((row) {
        return MediaEntry(
          id: "mal:${row['mal_id']}",
          title: cleanText(row['title']),
          kind: MediaKind.anime,
          synopsis: cleanText(row['synopsis']),
          total: row['episodes'] as int? ?? 0,
          poster: cleanText(
            ((row['images'] as JsonMap?)?['jpg'] as JsonMap?)?['image_url'],
          ),
          source: tenraiApiSource,
          sourceUrl: cleanText(row['url']),
          externalRating: score(row['score'], 'MAL', 10),
          platforms: [if (row['type'] is String) row['type'] as String],
          releaseYear: row['year']?.toString() ?? '',
          genres: (row['genres'] as List? ?? [])
              .whereType<JsonMap>()
              .map((genre) => cleanText(genre['name']))
              .where((name) => name.isNotEmpty)
              .toList(),
        );
      }).toList();
    }
  }

  Future<List<MediaEntry>> animeAniList(
    String q,
    int page, {
    bool recent = false,
    bool trending = false,
  }) async {
    final now = DateTime.now();
    final season = ['WINTER', 'SPRING', 'SUMMER', 'FALL'][(now.month - 1) ~/ 3];
    final variables = <String, dynamic>{
      'page': page,
      if (q.isNotEmpty) 'search': q,
      if (recent) 'season': season,
      if (recent) 'year': now.year,
    };
    final arguments = q.isNotEmpty
        ? r'search:$search,'
        : recent
        ? r'season:$season,seasonYear:$year,sort:POPULARITY_DESC,'
        : trending
        ? 'sort:TRENDING_DESC,'
        : 'sort:POPULARITY_DESC,';
    final declarations = q.isNotEmpty
        ? r',$search:String'
        : recent
        ? r',$season:MediaSeason,$year:Int'
        : '';
    final response = await client
        .post(
          Uri.https('graphql.anilist.co', '/'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'query':
                'query(\$page:Int$declarations){Page(page:\$page,perPage:15){media(${arguments}type:ANIME,isAdult:false){id idMal title{romaji english} description episodes genres format seasonYear averageScore siteUrl coverImage{large}}}}',
            'variables': variables,
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const CatalogException('Catálogo de animes indisponível.');
    }
    final data = jsonDecode(catalogJsonBody(response)) as JsonMap;
    if (data['data'] == null) {
      throw const CatalogException('Catálogo de animes indisponível.');
    }
    final rows = data['data']['Page']['media'] as List;
    return rows.cast<JsonMap>().map((row) {
      final title = row['title'] as JsonMap;
      return MediaEntry(
        id: row['idMal'] != null
            ? "mal:${row['idMal']}"
            : "anilist:${row['id']}",
        title: cleanText(title['english'] ?? title['romaji']),
        kind: MediaKind.anime,
        synopsis: cleanText(row['description']),
        total: row['episodes'] as int? ?? 0,
        poster: cleanText((row['coverImage'] as JsonMap?)?['large']),
        source: 'AniList',
        sourceUrl: cleanText(row['siteUrl']),
        externalRating: score(row['averageScore'], 'AniList', 100),
        genres: (row['genres'] as List? ?? []).whereType<String>().toList(),
        releaseYear: row['seasonYear']?.toString() ?? '',
        platforms: [if (row['format'] is String) row['format'] as String],
        externalIds: ['anilist:${row['id']}'],
      );
    }).toList();
  }

  // Film runtimes are positive minutes; never turn missing metadata into zero.
  static int? parseRuntime(Object? value) {
    final minutes = value is num
        ? value.toInt()
        : int.tryParse(cleanText(value).split(' ').first);
    return minutes != null && minutes > 0 ? minutes : null;
  }

  Future<int?> filmRuntime(
    MediaEntry entry, {
    String tmdb = '',
    String omdb = '',
  }) async {
    tmdb = catalogAccessKey(tmdb);
    omdb = catalogAccessKey(omdb);
    final identifiers = [entry.id, ...entry.externalIds];
    final imdb = identifiers.where((id) => id.startsWith('imdb:')).firstOrNull;
    final movie = identifiers
        .where((id) => id.startsWith('tmdb:movie:'))
        .firstOrNull;
    if (tmdb.isNotEmpty) {
      try {
        String? id = movie?.split(':').last;
        if (id == null && imdb != null) {
          final found = await get(
            Uri.https('api.themoviedb.org', '/3/find/${imdb.split(':').last}', {
              'api_key': tmdb,
              'external_source': 'imdb_id',
              'language': 'pt-BR',
            }),
          ) as JsonMap;
          final movies = (found['movie_results'] as List? ?? []);
          if (movies.length == 1) {
            id = (movies.single as JsonMap)['id']?.toString();
          }
        }
        if (id != null) {
          final row = await get(
            Uri.https('api.themoviedb.org', '/3/movie/$id', {
              'api_key': tmdb,
              'language': 'en-US',
              'append_to_response': 'external_ids',
            }),
          ) as JsonMap;
          final runtime = parseRuntime(row['runtime']);
          if (runtime != null) return runtime;
          final linked = row['imdb_id'];
          if (omdb.isNotEmpty && linked is String && isValidImdbId(linked)) {
            final other = await get(
              Uri.https('www.omdbapi.com', '/', {
                'apikey': omdb,
                'i': linked.trim(),
                'plot': 'short',
              }),
            ) as JsonMap;
            final fallback = parseRuntime(other['Runtime']);
            if (fallback != null) return fallback;
          }
        }
      } catch (_) {
        // An unavailable provider must not block the other provider.
      }
    }
    final imdbCode = imdb?.split(':').last.trim();
    if (omdb.isNotEmpty && isValidImdbId(imdbCode)) {
      try {
        final row = await get(
          Uri.https('www.omdbapi.com', '/', {
            'apikey': omdb,
            'i': imdbCode!,
            'plot': 'short',
          }),
        ) as JsonMap;
        return parseRuntime(row['Runtime']);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  Future<MediaEntry> details(
    MediaEntry entry, {
    String omdb = '',
    String rawg = '',
    String tmdb = '',
  }) async {
    if (entry.kind == MediaKind.book) {
      if (gutenbergEditionPage(entry.id) != null) {
        final cover = gutenbergCoverForEdition(entry.id);
        if (!validCatalogPoster(entry.poster) &&
            cover != null &&
            cover.isNotEmpty) {
          return fillMissingWorkMetadata(
            entry,
            MediaEntry.fromJson({...entry.toJson(), 'poster': cover}),
          );
        }
        return entry;
      }
      if (isMangaCatalogId(entry.id)) {
        return _mangaCatalog.details(entry);
      }
      if (!missingWorkMetadata(entry) && entry.total > 0) return entry;
      final ids = {
        ...catalogIdentifiers(entry),
        entry.id,
        ...entry.externalIds,
      };
      final id =
          ids.where((i) => i.startsWith('isbn:')).firstOrNull ??
          ids.where((i) => i.startsWith('openlibrary:')).firstOrNull ??
          ids.where((i) => i.startsWith('google:')).firstOrNull ??
          entry.id;
      final details = await _books(
        () => _bookCatalog.details(id, entry.bookIsbn),
      );
      if (details == null) return entry;
      final enriched = fillMissingWorkMetadata(
        entry,
        MediaEntry.fromJson({
          ...entry.toJson(),
          'poster': details.coverUrl,
          'synopsis': cleanText(details.description),
          'externalIds': [
            ...entry.externalIds,
            if (details.workKey.isNotEmpty) 'openlibrary:${details.workKey}',
          ],
        }),
      );
      final pages = details.pageCount;
      final newTotal =
          entry.total <= 0 && pages != null && pages > 0 && pages <= 1000000
          ? pages
          : null;
      if (details.workKey.isEmpty && newTotal == null) return enriched;
      return MediaEntry.fromJson({
        ...enriched.toJson(),
        if (newTotal != null) ...{
          'total': newTotal,
          'progress': entry.bookProgressPercent != null
              ? (newTotal * entry.bookProgressPercent! + 99) ~/ 100
              : entry.progress.clamp(0, newTotal).toInt(),
        },
        'externalIds': {
          ...enriched.externalIds,
          if (details.workKey.isNotEmpty) 'openlibrary:${details.workKey}',
        }.toList(),
      });
    }
    tmdb = catalogAccessKey(tmdb);
    rawg = catalogAccessKey(rawg);
    omdb = catalogAccessKey(omdb);
    final id = entry.id.split(':').last;
    var title = entry.title;
    var synopsis = entry.synopsis;
    var poster = entry.poster;
    void fillPoster(Object? value) {
      if (!validCatalogPoster(poster) && validCatalogPoster(cleanText(value))) {
        poster = cleanText(value);
      }
    }

    void tmdbPoster(Object? value) {
      final path = cleanText(value);
      if (path.startsWith('/') && !path.startsWith('//')) {
        fillPoster('https://image.tmdb.org/t/p/w342$path');
      }
    }

    var rating = entry.externalRating;
    var source = entry.source;
    var total = entry.total;
    var year = entry.releaseYear;
    var runtime = entry.runtimeMinutes;
    var genres = entry.genres;
    var platforms = entry.platforms;
    final externalIds = {...entry.externalIds};
    List<String> names(Object? rows) => rows is List
        ? rows
              .whereType<JsonMap>()
              .map((row) => cleanText(row['name']))
              .where((name) => name.isNotEmpty)
              .toList()
        : [];
    if (entry.id.startsWith('tmdb:') && tmdb.isNotEmpty) {
      final type = entry.kind == MediaKind.film ? 'movie' : 'tv';
      final row = await get(
        Uri.https('api.themoviedb.org', '/3/$type/$id', {
          'api_key': tmdb,
          'language': 'pt-BR',
          'append_to_response': 'external_ids',
        }),
      ) as JsonMap;
      tmdbPoster(row['poster_path']);
      title = preferredTitle(row['title'] ?? row['name'], title);
      total = row['number_of_episodes'] as int? ?? total;
      year = preferredTitle(
        cleanText(row['release_date'] ?? row['first_air_date'])
            .split('-')
            .first,
        year,
      );
      runtime = parseRuntime(row['runtime']) ?? runtime;
      genres = names(row['genres']);
      final imdb =
          (row['external_ids'] as JsonMap?)?['imdb_id'] ?? row['imdb_id'];
      if (imdb is String && isValidImdbId(imdb)) {
        externalIds.add('imdb:${imdb.trim()}');
      }
      if (omdb.isNotEmpty && imdb is String && isValidImdbId(imdb)) {
        try {
          final other = await get(
            Uri.https('www.omdbapi.com', '/', {
              'apikey': omdb,
              'i': imdb.trim(),
              'plot': 'full',
            }),
          ) as JsonMap;
          final external = score(
            num.tryParse(cleanText(other['imdbRating'])),
            'IMDb',
            10,
          );
          if (external.isNotEmpty) rating = external;
          fillPoster(other['Poster']);
          if (synopsis.isEmpty) synopsis = cleanText(other['Plot']);
          final fallbackRuntime = int.tryParse(
            cleanText(other['Runtime']).split(' ').first,
          );
          if ((runtime == null || runtime <= 0) &&
              fallbackRuntime != null &&
              fallbackRuntime > 0) {
            runtime = fallbackRuntime;
          }
        } catch (_) {
          // TMDB remains usable independently.
        }
      }
      final localized = cleanText(row['overview']);
      if (localized.isNotEmpty) synopsis = localized;
      if (synopsis.isEmpty || genres.isEmpty || !validCatalogPoster(poster)) {
        try {
          final fallback = await get(
            Uri.https('api.themoviedb.org', '/3/$type/$id', {
              'api_key': tmdb,
              'language': 'en-US',
            }),
          ) as JsonMap;
          tmdbPoster(fallback['poster_path']);
          if (synopsis.isEmpty) synopsis = cleanText(fallback['overview']);
          if (genres.isEmpty) genres = names(fallback['genres']);
        } catch (_) {
          /* Preserve known metadata. */
        }
      }
    } else if (entry.id.startsWith('imdb:') && isValidImdbId(id)) {
      try {
        if (omdb.isEmpty) {
          throw const CatalogException('Configure a chave OMDb nos Ajustes.');
        }
        final row = await get(
          Uri.https('www.omdbapi.com', '/', {
            'apikey': omdb,
            'i': id.trim(),
            'plot': 'full',
          }),
        ) as JsonMap;
        if (row['Response'] == 'False') {
          throw const CatalogException('Detalhes não disponíveis na OMDb.');
        }
        fillPoster(row['Poster']);
        synopsis = cleanText(row['Plot']);
        year = preferredTitle(row['Year'], year);
        runtime = parseRuntime(row['Runtime']) ?? runtime;
        genres = cleanText(row['Genre'])
            .split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList();
        rating = score(num.tryParse(cleanText(row['imdbRating'])), 'IMDb', 10);
      } catch (_) {
        if (entry.kind != MediaKind.film) rethrow;
        // A film can still obtain its duration through its TMDB mapping.
      }
    } else if (entry.id.startsWith('rawg:')) {
      final row = await get(
        Uri.https('api.rawg.io', '/api/games/$id', {'key': rawg}),
      ) as JsonMap;
      fillPoster(row['background_image']);
      synopsis = cleanText(row['description_raw']);
      year = preferredTitle(cleanText(row['released']).split('-').first, year);
      genres = names(row['genres']);
      platforms = names(
        (row['platforms'] as List? ?? [])
            .whereType<JsonMap>()
            .map((value) => value['platform'])
            .toList(),
      );
      rating = score(row['metacritic'], 'Metacritic', 100);
    } else if (entry.id.startsWith('mal:')) {
      try {
        final payload = await get(tenraiUri('/anime/$id')) as JsonMap;
        final row = payload['data'] as JsonMap;
        final images = row['images'] as JsonMap?;
        fillPoster((images?['jpg'] as JsonMap?)?['large_image_url']);
        fillPoster((images?['jpg'] as JsonMap?)?['image_url']);
        synopsis = preferredTitle(row['synopsis'], synopsis);
        total = row['episodes'] as int? ?? total;
        year = preferredTitle(row['year']?.toString(), year);
        final updatedGenres = names(row['genres']);
        if (updatedGenres.isNotEmpty) genres = updatedGenres;
        final updatedRating = score(row['score'], 'MAL', 10);
        if (updatedRating.isNotEmpty) rating = updatedRating;
      } catch (_) {
        // Existing anime metadata remains available when Tenrai fails.
      }
      // Mark accepted metadata, even if a later field in the response failed.
      if (poster != entry.poster ||
          synopsis != entry.synopsis ||
          total != entry.total ||
          year != entry.releaseYear ||
          genres != entry.genres ||
          rating != entry.externalRating) {
        source = withTenraiAttribution(source);
      }
    } else if (entry.id.startsWith('tvmaze:')) {
      final episodes =
          await get(Uri.https('api.tvmaze.com', '/shows/$id/episodes')) as List;
      total = episodes.length;
      try {
        final show =
            await get(Uri.https('api.tvmaze.com', '/shows/$id')) as JsonMap;
        final image = show['image'] as JsonMap?;
        fillPoster(image?['original']);
        fillPoster(image?['medium']);
        if (synopsis.isEmpty) synopsis = cleanText(show['summary']);
        final imdb = (show['externals'] as JsonMap?)?['imdb'];
        year = preferredTitle(
          cleanText(show['premiered']).split('-').first,
          year,
        );
        runtime =
            (show['averageRuntime'] ?? show['runtime']) as int? ?? runtime;
        genres = (show['genres'] as List? ?? []).whereType<String>().toList();
        if (imdb is String && isValidImdbId(imdb)) {
          externalIds.add('imdb:${imdb.trim()}');
        }
        if (omdb.isNotEmpty && imdb is String && isValidImdbId(imdb)) {
          final row = await get(
            Uri.https('www.omdbapi.com', '/', {
              'apikey': omdb,
              'i': imdb.trim(),
              'plot': 'full',
            }),
          ) as JsonMap;
          final imdbRating = score(
            num.tryParse(cleanText(row['imdbRating'])),
            'IMDb',
            10,
          );
          if (imdbRating.isNotEmpty) rating = imdbRating;
        }
      } catch (_) {
        // Preserve available TVmaze metadata.
      }
    }
    if (entry.kind == MediaKind.anime &&
        (synopsis.isEmpty ||
            !validCatalogPoster(poster) ||
            genres.isEmpty ||
            platforms.isEmpty ||
            total == 0)) {
      try {
        final mal = entry.id.startsWith('mal:');
        final number = int.tryParse(id);
        if (number != null) {
          final response = await client
              .post(
                Uri.https('graphql.anilist.co', '/'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'query':
                      'query(\$id:Int){Media(${mal ? 'idMal' : 'id'}:\$id,type:ANIME){id idMal description episodes genres format seasonYear coverImage{large}}}',
                  'variables': {'id': number},
                }),
              )
              .timeout(const Duration(seconds: 15));
          if (response.statusCode == 200) {
            final data = jsonDecode(catalogJsonBody(response)) as JsonMap;
            final row = (data['data'] as JsonMap?)?['Media'] as JsonMap?;
            if (row != null) {
              fillPoster((row['coverImage'] as JsonMap?)?['large']);
              if (synopsis.isEmpty) synopsis = cleanText(row['description']);
              if (total == 0) total = row['episodes'] as int? ?? 0;
              if (genres.isEmpty) {
                genres = (row['genres'] as List? ?? [])
                    .whereType<String>()
                    .toList();
              }
              if (platforms.isEmpty && row['format'] is String) {
                platforms = [row['format'] as String];
              }
              if (year.isEmpty) year = row['seasonYear']?.toString() ?? '';
              if (row['id'] is int) externalIds.add('anilist:${row['id']}');
              if (row['idMal'] is int) externalIds.add('mal:${row['idMal']}');
            }
          }
        }
      } catch (_) {
        /* Keep known anime metadata. */
      }
    }
    if (entry.kind == MediaKind.film && (runtime == null || runtime <= 0)) {
      runtime = await filmRuntime(
        MediaEntry(
          id: entry.id,
          title: title,
          kind: entry.kind,
          externalIds: externalIds.toList(),
        ),
        tmdb: tmdb,
        omdb: omdb,
      );
    }
    return MediaEntry(
      id: entry.id,
      title: title,
      kind: entry.kind,
      synopsis: synopsis,
      total: total,
      poster: poster,
      externalRating: rating,
      source: source,
      sourceUrl: entry.sourceUrl,
      releaseYear: year,
      externalIds: externalIds.toList(),
      runtimeMinutes: runtime,
      genres: genres,
      platforms: platforms,
    );
  }
}

List<String> tmdbDiscoveryGenres(MediaKind kind, Object? raw) {
  const common = {
    16: 'Animação',
    35: 'Comédia',
    80: 'Crime',
    99: 'Documentário',
    18: 'Drama',
    10751: 'Família',
    9648: 'Mistério',
    37: 'Faroeste',
  };
  final names = {
    ...common,
    if (kind == MediaKind.film) ...{
      28: 'Ação',
      12: 'Aventura',
      14: 'Fantasia',
      27: 'Terror',
      10749: 'Romance',
      878: 'Ficção científica',
      53: 'Suspense',
      36: 'História',
      10402: 'Música',
      10752: 'Guerra',
    } else ...{
      10759: 'Ação e aventura',
      10765: 'Ficção científica e fantasia',
      10768: 'Guerra e política',
      10762: 'Infantil',
      10763: 'Notícias',
      10764: 'Reality',
      10766: 'Novela',
      10767: 'Talk show',
    },
  };
  return raw is List
      ? raw
            .whereType<int>()
            .where(names.containsKey)
            .map((id) => names[id]!)
            .toList()
      : [];
}

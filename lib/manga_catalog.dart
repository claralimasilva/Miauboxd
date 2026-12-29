import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_cache.dart';
import 'catalog_synopsis.dart';
import 'library.dart';
import 'mal_catalog_api.dart';

typedef _JsonMap = Map<String, dynamic>;

bool isMangaCatalogId(String id) =>
    id.startsWith('mal:manga:') ||
    id.startsWith('anilist:manga:') ||
    id.startsWith('kitsu:manga:');

/// Classifies a reading work into explicit format/origin labels without
/// inferring `Webtoon` solely from `countryOfOrigin` (e.g. KR/CN).
List<String> classifyMangaPlatforms({
  String? format,
  String? countryOfOrigin,
  Iterable<String> tags = const [],
  String? malType,
  String? kitsuSubtype,
  int? chapters,
  int? volumes,
}) {
  final labels = <String>[];
  void add(String label) {
    if (label.isNotEmpty && !labels.contains(label)) labels.add(label);
  }

  final normFormat = (format ?? '').trim().toUpperCase();
  final normCountry = (countryOfOrigin ?? '').trim().toUpperCase();
  final normMal = (malType ?? '').trim().toLowerCase();
  final normKitsu = (kitsuSubtype ?? '').trim().toLowerCase();
  final normTags = tags.map((tag) => tag.trim().toLowerCase()).toSet();

  if (normFormat == 'NOVEL' ||
      normMal == 'light novel' ||
      normMal == 'novel' ||
      normKitsu == 'novel') {
    add(normMal == 'novel' ? 'Novel' : 'Light Novel');
  } else if (normFormat == 'ONE_SHOT' ||
      normMal == 'one-shot' ||
      normKitsu == 'oneshot') {
    add('One-shot');
  } else if (normMal == 'manhwa' || normKitsu == 'manhwa') {
    add('Manhwa');
  } else if (normMal == 'manhua' || normKitsu == 'manhua') {
    add('Manhua');
  } else if (normMal == 'doujinshi' || normKitsu == 'doujin') {
    add('Doujinshi');
  } else if (normMal == 'oel' || normKitsu == 'oel') {
    add('OEL');
  } else if (normFormat == 'MANGA' && normCountry == 'KR') {
    add('Manhwa');
  } else if (normFormat == 'MANGA' &&
      (normCountry == 'CN' || normCountry == 'TW')) {
    add('Manhua');
  } else if (normMal == 'manga' ||
      normKitsu == 'manga' ||
      (normFormat == 'MANGA' && normCountry == 'JP')) {
    add('Mangá');
  } else if (normFormat == 'MANGA') {
    // The format is confirmed, but the geographic subtype is unknown.
    add('Quadrinhos');
  }

  // Only tag as Webtoon when explicitly marked by provider tags or subtype.
  final hasExplicitWebtoon =
      normKitsu == 'webtoon' ||
      normMal == 'webtoon' ||
      normTags.any(
        (tag) =>
            tag == 'webtoon' ||
            tag == 'full color webtoon' ||
            tag == 'long strip' ||
            tag == 'vertical scroll',
      );
  if (hasExplicitWebtoon) add('Webtoon');
  if (labels.contains('One-shot')) {
    if (normCountry == 'JP') {
      add('Mangá');
    } else if (normCountry == 'KR') {
      add('Manhwa');
    } else if (normCountry == 'CN' || normCountry == 'TW') {
      add('Manhua');
    }
  }

  if (chapters != null && chapters > 0) add('$chapters cap.');
  if (volumes != null && volumes > 0) add('$volumes vol.');
  return labels;
}

/// Searches and enriches manga, manhwa, manhua, webtoon, and light novel
/// reading entries via AniList (`Media(type: MANGA)`), Tenrai (`/v1/manga`),
/// and Kitsu (`/api/edge/manga`) using manga-scoped IDs disjoint from anime.
class MangaCatalog {
  MangaCatalog(
    this._client, {
    this.timeout = const Duration(seconds: 12),
    this.ttl = const Duration(minutes: 15),
  });

  final http.Client _client;
  final Duration timeout;
  final Duration ttl;
  final _cache = <String, (DateTime, List<MediaEntry>)>{};

  static final _isbnQuery = RegExp(
    r'^(?:isbn[:\s]*)?(?:97[89])?[\d\s-]{9,16}[\dXx]$',
  );

  static String _normalizeSearchQuery(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    // Strip trailing Portuguese/English series-book suffixes matching BookCatalog.
    final stripped = trimmed.replaceFirst(
      RegExp(
        r'\s*(?:[-:–—]\s*)?(?:livro|book|vol(?:ume)?\.?|parte|part|tomo)\s*#?\d+\b.*$',
        caseSensitive: false,
      ),
      '',
    );
    final candidate = stripped.trim();
    return candidate.length >= 2 ? candidate : trimmed;
  }

  static String _clean(Object? value) => cleanCatalogSynopsis(value);

  static String _preferredTitle(Object? primary, Object? fallback) {
    final first = _clean(primary);
    return first.isNotEmpty ? first : _clean(fallback);
  }

  static List<String> _officialComicTitles(
    List<String> formats,
    Iterable<Object?> values,
  ) {
    if (formats.isEmpty ||
        formats.contains('Light Novel') ||
        formats.contains('Novel')) {
      return const [];
    }
    return values
        .map(_clean)
        .where((title) => title.isNotEmpty)
        .toSet()
        .toList();
  }

  static Iterable<Object?> _titleList(Object? value) =>
      value is List ? value : const [];

  static String _score(Object? value, String source, int scale) {
    if (value is! num || value <= 0) return '';
    return scale == 100
        ? '${value.round()}/100 $source'
        : '${value.toStringAsFixed(1)}/$scale $source';
  }

  static int? _posInt(Object? value) {
    final parsed = value is int ? value : int.tryParse('${value ?? ''}');
    return parsed != null && parsed > 0 ? parsed : null;
  }

  static String _year(Object? value) =>
      RegExp(r'\b(1[89][0-9]{2}|20[0-9]{2})\b')
          .firstMatch('${value ?? ''}')
          ?.group(1) ??
      '';

  Future<List<MediaEntry>> search(
    String query, {
    int page = 1,
    bool requireAvailable = false,
  }) async {
    final managed = switch (_client) {
      final ApiCacheClient client => client,
      _ => null,
    };
    void ensureActive() {
      if (managed?.cancelled ?? false) {
        throw http.ClientException('Consulta cancelada');
      }
    }

    ensureActive();
    final raw = query.trim();
    if (raw.length < 2 || raw.length > 160 || page < 1 || page > 5) {
      return const [];
    }
    if (_isbnQuery.hasMatch(raw)) return const [];
    final q = _normalizeSearchQuery(raw);
    final cacheKey = '${q.toLowerCase()}:$page';
    final cached = _cache[cacheKey];
    if (cached != null &&
        !(managed?.revalidateFreshCache ?? false) &&
        DateTime.now().difference(cached.$1) < ttl) {
      return cached.$2;
    }

    List<MediaEntry> anilist = const [];
    var anilistFailed = false;
    try {
      anilist = await _searchAniList(q, page: page);
    } catch (_) {
      ensureActive();
      anilistFailed = true;
    }
    ensureActive();

    List<MediaEntry> tenrai = const [];
    var tenraiFailed = false;
    if (anilistFailed || anilist.length < 3) {
      try {
        tenrai = await _searchTenrai(q, page: page);
      } catch (_) {
        ensureActive();
        tenraiFailed = true;
      }
      ensureActive();
    }

    final combined = uniqueCatalogWorks([...anilist, ...tenrai]);
    List<MediaEntry> result = combined;
    var kitsuFailed = false;
    if (result.isEmpty && (anilistFailed || tenraiFailed || combined.isEmpty)) {
      try {
        result = uniqueCatalogWorks(await _searchKitsu(q, page: page));
      } catch (_) {
        ensureActive();
        kitsuFailed = true;
        result = const [];
      }
      ensureActive();
    }
    if (requireAvailable && anilistFailed && tenraiFailed && kitsuFailed) {
      throw http.ClientException('Catálogos de mangá indisponíveis');
    }
    // Never memoize an empty result if a provider was unavailable.
    if (result.isNotEmpty ||
        (!anilistFailed && !tenraiFailed && !kitsuFailed)) {
      _cache[cacheKey] = (DateTime.now(), result);
      if (_cache.length > 48) _cache.remove(_cache.keys.first);
    }
    return result;
  }

  Future<List<MediaEntry>> popular({int page = 1}) {
    if (page < 1 || page > 5) return Future.value(const []);
    return _searchAniList('', page: page);
  }

  /// One explicitly requested browse page. Unlike text search, browsing
  /// follows the source's actual pagination and never fetches ahead.
  Future<({List<MediaEntry> entries, bool hasNext})> browsePage({
    required int page,
    List<String> origins = const [],
  }) => _aniListPage('', page: page, origins: origins);

  Future<List<MediaEntry>> _searchAniList(String q, {int page = 1}) async =>
      (await _aniListPage(q, page: page)).entries;

  Future<({List<MediaEntry> entries, bool hasNext})> _aniListPage(
    String q, {
    required int page,
    List<String> origins = const [],
  }) async {
    final declarations =
        (q.isEmpty ? '' : r',$search:String') +
        (origins.isEmpty ? '' : r',$origins:[CountryCode]');
    final scope =
        (q.isEmpty
            ? 'sort:POPULARITY_DESC,format_not:NOVEL'
            : r'search:$search') +
        (origins.isEmpty ? '' : r',countryOfOrigin_in:$origins');
    final response = await _client
        .post(
          Uri.https('graphql.anilist.co', '/'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'query':
                'query(\$page:Int$declarations){Page(page:\$page,perPage:10){pageInfo{hasNextPage} media($scope,type:MANGA,isAdult:false){id idMal title{romaji english native} description format countryOfOrigin chapters volumes startDate{year} genres tags{name isMediaSpoiler} averageScore siteUrl coverImage{large} staff(perPage:4,sort:RELEVANCE){edges{role node{name{full}}}}}}}',
            'variables': {
              'page': page,
              if (q.isNotEmpty) 'search': q,
              if (origins.isNotEmpty) 'origins': origins,
            },
          }),
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw const FormatException('AniList manga unavailable');
    }
    final decoded = jsonDecode(catalogJsonBody(response));
    if (decoded is! _JsonMap) {
      throw const FormatException('Invalid AniList page');
    }
    final result = (decoded['data'] as _JsonMap?)?['Page'] as _JsonMap?;
    final rows = result?['media'];
    if (rows is! List) throw const FormatException('Invalid AniList page');
    final info = result?['pageInfo'];
    return (
      entries: rows
          .whereType<_JsonMap>()
          .map(_parseAniListManga)
          .whereType<MediaEntry>()
          .toList(),
      hasNext: info is _JsonMap && info['hasNextPage'] is bool
          ? info['hasNextPage'] as bool
          : rows.isNotEmpty,
    );
  }

  MediaEntry? _parseAniListManga(_JsonMap row) {
    final id = _posInt(row['id']);
    if (id == null) return null;
    final idMal = _posInt(row['idMal']);
    final titleMap = row['title'] is _JsonMap
        ? row['title'] as _JsonMap
        : const <String, dynamic>{};
    final title = _preferredTitle(
      titleMap['english'] ?? titleMap['romaji'],
      titleMap['romaji'] ?? titleMap['native'],
    );
    if (title.isEmpty) return null;

    final rawTags = (row['tags'] as List? ?? const [])
        .whereType<_JsonMap>()
        .where((tag) => tag['isMediaSpoiler'] != true)
        .map((tag) => _clean(tag['name']))
        .where((name) => name.isNotEmpty)
        .toList();

    final authors = <String>[];
    final staffEdges =
        ((row['staff'] as _JsonMap?)?['edges'] as List?) ?? const [];
    for (final edge in staffEdges.whereType<_JsonMap>()) {
      final role = _clean(edge['role']).toLowerCase();
      final name = _clean(
        ((edge['node'] as _JsonMap?)?['name'] as _JsonMap?)?['full'],
      );
      if (name.isEmpty) continue;
      if (role.isEmpty ||
          role.contains('story') ||
          role.contains('art') ||
          role.contains('original') ||
          role.contains('author')) {
        if (!authors.contains(name)) authors.add(name);
      }
    }

    final chapters = _posInt(row['chapters']);
    final volumes = _posInt(row['volumes']);
    final startYear = _year((row['startDate'] as _JsonMap?)?['year']);
    final cover = _clean((row['coverImage'] as _JsonMap?)?['large']);
    final siteUrl = _clean(row['siteUrl']);
    final genres = (row['genres'] as List? ?? const [])
        .whereType<String>()
        .map(_clean)
        .where((genre) => genre.isNotEmpty)
        .toList();
    final platforms = classifyMangaPlatforms(
      format: _clean(row['format']),
      countryOfOrigin: _clean(row['countryOfOrigin']),
      tags: rawTags,
      chapters: chapters,
      volumes: volumes,
    );

    return MediaEntry(
      id: idMal != null ? 'mal:manga:$idMal' : 'anilist:manga:$id',
      externalIds: ['anilist:manga:$id', if (idMal != null) 'mal:manga:$idMal'],
      title: title,
      kind: MediaKind.book,
      bookAuthor: authors.take(2).join(', '),
      synopsis: _clean(row['description']),
      poster: validCatalogPoster(cover) ? cover : '',
      comicCatalogTitles: _officialComicTitles(platforms, [
        title,
        titleMap['romaji'],
        titleMap['english'],
        titleMap['native'],
      ]),
      source: 'AniList',
      sourceUrl: siteUrl.isNotEmpty ? siteUrl : 'https://anilist.co/manga/$id',
      externalRating: _score(row['averageScore'], 'AniList', 100),
      releaseYear: startYear,
      genres: genres,
      platforms: platforms,
    );
  }

  Future<List<MediaEntry>> _searchTenrai(String q, {int page = 1}) async {
    final response = await _client
        .get(
          tenraiUri('/manga', {
            'q': q,
            'page': '$page',
            'limit': '10',
            'sfw': 'true',
          }),
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw const FormatException('Tenrai manga unavailable');
    }
    final decoded = jsonDecode(catalogJsonBody(response));
    if (decoded is! _JsonMap) return const [];
    final rows = decoded['data'];
    if (rows is! List) return const [];
    return rows
        .whereType<_JsonMap>()
        .map(_parseTenraiManga)
        .whereType<MediaEntry>()
        .toList();
  }

  MediaEntry? _parseTenraiManga(_JsonMap row) {
    final malId = _posInt(row['mal_id']);
    if (malId == null) return null;
    final title = _preferredTitle(row['title'], row['title_english']);
    if (title.isEmpty) return null;

    final images = row['images'] is _JsonMap
        ? row['images'] as _JsonMap
        : const <String, dynamic>{};
    final jpg = images['jpg'] is _JsonMap
        ? images['jpg'] as _JsonMap
        : const <String, dynamic>{};
    final cover = _preferredTitle(jpg['large_image_url'], jpg['image_url']);

    final authors = (row['authors'] as List? ?? const [])
        .whereType<_JsonMap>()
        .map((author) => _clean(author['name']))
        .where((name) => name.isNotEmpty)
        .take(2)
        .toList();

    final publishedFrom =
        ((row['published'] as _JsonMap?)?['prop'] as _JsonMap?)?['from']
            as _JsonMap?;
    final year = _year(
      publishedFrom?['year'] ?? (row['published'] as _JsonMap?)?['from'],
    );

    final genres = {
      for (final key in const ['genres', 'themes', 'demographics'])
        ...(row[key] as List? ?? const [])
            .whereType<_JsonMap>()
            .map((genre) => _clean(genre['name']))
            .where((name) => name.isNotEmpty),
    }.toList();

    final platforms = classifyMangaPlatforms(
      malType: _clean(row['type']),
      tags: genres,
      chapters: _posInt(row['chapters']),
      volumes: _posInt(row['volumes']),
    );
    final url = _clean(row['url']);

    return MediaEntry(
      id: 'mal:manga:$malId',
      externalIds: ['mal:manga:$malId'],
      title: title,
      kind: MediaKind.book,
      bookAuthor: authors.join(', '),
      synopsis: _clean(row['synopsis']),
      poster: validCatalogPoster(cover) ? cover : '',
      comicCatalogTitles: _officialComicTitles(platforms, [
        title,
        row['title_english'],
        row['title_japanese'],
        ..._titleList(row['title_synonyms']),
        ..._titleList(row['titles'])
            .whereType<_JsonMap>()
            .map((row) => row['title']),
      ]),
      source: tenraiApiSource,
      sourceUrl: url.isNotEmpty ? url : 'https://myanimelist.net/manga/$malId',
      externalRating: _score(row['score'], 'MAL', 10),
      releaseYear: year,
      genres: genres,
      platforms: platforms,
    );
  }

  Future<List<MediaEntry>> _searchKitsu(String q, {int page = 1}) async {
    final offset = (page - 1) * 8;
    final response = await _client
        .get(
          Uri.https('kitsu.io', '/api/edge/manga', {
            'filter[text]': q,
            'page[limit]': '8',
            if (offset > 0) 'page[offset]': '$offset',
          }),
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw const FormatException('Kitsu manga unavailable');
    }
    final decoded = jsonDecode(catalogJsonBody(response));
    if (decoded is! _JsonMap) return const [];
    final rows = decoded['data'];
    if (rows is! List) return const [];
    return rows
        .whereType<_JsonMap>()
        .map(_parseKitsuManga)
        .whereType<MediaEntry>()
        .toList();
  }

  MediaEntry? _parseKitsuManga(_JsonMap row) {
    final kitsuId = _posInt(row['id']);
    final attrs = row['attributes'] is _JsonMap
        ? row['attributes'] as _JsonMap
        : null;
    if (kitsuId == null || attrs == null || attrs['nsfw'] == true) return null;
    final titles = attrs['titles'] is _JsonMap
        ? attrs['titles'] as _JsonMap
        : const <String, dynamic>{};
    final title = _preferredTitle(
      attrs['canonicalTitle'] ?? titles['en'],
      titles['en_jp'] ?? titles['ja_jp'],
    );
    if (title.isEmpty) return null;
    final posterMap = attrs['posterImage'] is _JsonMap
        ? attrs['posterImage'] as _JsonMap
        : const <String, dynamic>{};
    final cover = _preferredTitle(
      posterMap['large'] ?? posterMap['medium'],
      posterMap['original'],
    );
    final slug = _clean(attrs['slug']);
    final avg = num.tryParse(_clean(attrs['averageRating']));
    final platforms = classifyMangaPlatforms(
      kitsuSubtype: _clean(attrs['subtype']),
      chapters: _posInt(attrs['chapterCount']),
      volumes: _posInt(attrs['volumeCount']),
    );

    return MediaEntry(
      id: 'kitsu:manga:$kitsuId',
      externalIds: ['kitsu:manga:$kitsuId'],
      title: title,
      kind: MediaKind.book,
      synopsis: _clean(attrs['synopsis'] ?? attrs['description']),
      poster: validCatalogPoster(cover) ? cover : '',
      comicCatalogTitles: _officialComicTitles(platforms, [
        title,
        ...titles.values,
        ..._titleList(attrs['abbreviatedTitles']),
      ]),
      source: 'Kitsu',
      sourceUrl: slug.isNotEmpty
          ? 'https://kitsu.app/manga/$slug'
          : 'https://kitsu.app/manga/$kitsuId',
      externalRating: _score(avg, 'Kitsu', 100),
      releaseYear: _year(attrs['startDate']),
      platforms: platforms,
    );
  }

  /// Enriches missing metadata (poster, synopsis, author, year, genres, format)
  /// without altering edition fields (`total` pages, `progress`, ISBN, publisher).
  Future<MediaEntry> details(MediaEntry entry) async {
    if (!isMangaCatalogId(entry.id)) return entry;
    MediaEntry? fetched;
    final parts = entry.id.split(':');
    final number = parts.length == 3 ? _posInt(parts[2]) : null;
    if (number == null) return entry;

    if (entry.id.startsWith('anilist:manga:') ||
        entry.id.startsWith('mal:manga:')) {
      final isMal = entry.id.startsWith('mal:manga:');
      try {
        final response = await _client
            .post(
              Uri.https('graphql.anilist.co', '/'),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode({
                'query':
                    'query(\$id:Int){Media(${isMal ? 'idMal' : 'id'}:\$id,type:MANGA){id idMal title{romaji english native} description format countryOfOrigin chapters volumes startDate{year} genres tags{name isMediaSpoiler} averageScore siteUrl coverImage{large} staff(perPage:4,sort:RELEVANCE){edges{role node{name{full}}}}}}',
                'variables': {'id': number},
              }),
            )
            .timeout(timeout);
        if (response.statusCode == 200) {
          final decoded = jsonDecode(catalogJsonBody(response));
          final media =
              (decoded is _JsonMap ? decoded['data'] : null) as _JsonMap?;
          final row = media?['Media'];
          if (row is _JsonMap) fetched = _parseAniListManga(row);
        }
      } catch (_) {
        // Fall through to Tenrai when MAL ID is known.
      }
      if (fetched == null && isMal) {
        try {
          final response = await _client
              .get(tenraiUri('/manga/$number'))
              .timeout(timeout);
          if (response.statusCode == 200) {
            final decoded = jsonDecode(catalogJsonBody(response));
            final row = decoded is _JsonMap ? decoded['data'] : null;
            if (row is _JsonMap) fetched = _parseTenraiManga(row);
          }
        } catch (_) {
          // Preserve existing metadata.
        }
      }
    } else if (entry.id.startsWith('kitsu:manga:')) {
      try {
        final response = await _client
            .get(Uri.https('kitsu.io', '/api/edge/manga/$number'))
            .timeout(timeout);
        if (response.statusCode == 200) {
          final decoded = jsonDecode(catalogJsonBody(response));
          final row = decoded is _JsonMap ? decoded['data'] : null;
          if (row is _JsonMap) fetched = _parseKitsuManga(row);
        }
      } catch (_) {
        // Preserve existing metadata.
      }
    }

    // Provider metadata is usable only if it confirms the requested identity.
    if (fetched == null || !sameCatalogWork(entry, fetched)) return entry;
    var source = entry.source.isNotEmpty ? entry.source : fetched.source;
    final usedTenrai =
        isTenraiSource(fetched.source) &&
        ((entry.synopsis.trim().isEmpty &&
                fetched.synopsis.trim().isNotEmpty) ||
            (!validCatalogPoster(entry.poster) &&
                validCatalogPoster(fetched.poster)) ||
            (entry.externalRating.trim().isEmpty &&
                fetched.externalRating.trim().isNotEmpty) ||
            (entry.releaseYear.trim().isEmpty &&
                fetched.releaseYear.trim().isNotEmpty) ||
            (entry.bookAuthor.trim().isEmpty &&
                fetched.bookAuthor.trim().isNotEmpty) ||
            (entry.genres.isEmpty && fetched.genres.isNotEmpty) ||
            (entry.platforms.isEmpty && fetched.platforms.isNotEmpty) ||
            (entry.sourceUrl.isEmpty && fetched.sourceUrl.isNotEmpty));
    if (usedTenrai) source = withTenraiAttribution(source);
    final mergedExternalIds = {
      ...entry.externalIds,
      ...fetched.externalIds,
    }.toList();
    return MediaEntry(
      id: entry.id,
      title: entry.title,
      kind: entry.kind,
      synopsis: entry.synopsis.trim().isNotEmpty
          ? entry.synopsis
          : fetched.synopsis,
      status: entry.status,
      total: entry.total,
      progress: entry.progress,
      rating: entry.rating,
      review: entry.review,
      privateReview: entry.privateReview,
      privateEpisodeReviews: entry.privateEpisodeReviews,
      poster: validCatalogPoster(entry.poster)
          ? entry.poster
          : (validCatalogPoster(fetched.poster) ? fetched.poster : ''),
      externalRating: entry.externalRating.trim().isNotEmpty
          ? entry.externalRating
          : fetched.externalRating,
      source: source,
      sourceUrl: entry.sourceUrl.isNotEmpty
          ? entry.sourceUrl
          : fetched.sourceUrl,
      externalIds: mergedExternalIds,
      comicCatalogTitles: {
        ...entry.comicCatalogTitles,
        ...fetched.comicCatalogTitles,
      }.toList(),
      releaseYear: entry.releaseYear.trim().isNotEmpty
          ? entry.releaseYear
          : fetched.releaseYear,
      runtimeMinutes: entry.runtimeMinutes,
      bookAuthor: entry.bookAuthor.trim().isNotEmpty
          ? entry.bookAuthor
          : fetched.bookAuthor,
      bookFanfic: entry.bookFanfic,
      bookCharacters: entry.bookCharacters,
      bookPublisher: entry.bookPublisher,
      bookIsbn: entry.bookIsbn,
      bookLanguage: entry.bookLanguage,
      bookEditionYear: entry.bookEditionYear,
      bookImportDetails: entry.bookImportDetails,
      bookPercent: entry.bookExplicitPercent,
      reminder: entry.reminder,
      genres: entry.genres.isNotEmpty ? entry.genres : fetched.genres,
      platforms: entry.platforms.isNotEmpty
          ? entry.platforms
          : fetched.platforms,
      history: entry.history,
      playtimeSnapshots: entry.playtimeSnapshots,
      watchedEpisodes: entry.watchedEpisodes,
      favoriteEpisodes: entry.favoriteEpisodes,
      favorite: entry.favorite,
      subRatings: entry.subRatings,
      subReviews: entry.subReviews,
      subEmotions: entry.subEmotions,
    );
  }
}

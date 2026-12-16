import 'app_failure.dart';
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'library.dart';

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

class Catalog {
  Catalog(this.client);
  final http.Client client;

  Future<dynamic> get(Uri uri) async {
    try {
      final response = await client
          .get(uri)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 429) {
        throw CatalogException(AppFailure.message(FailureKind.rateLimited));
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw CatalogException(AppFailure.message(FailureKind.credentials));
      }
      if (response.statusCode != 200) {
        throw CatalogException(
          AppFailure.message(AppFailure.fromStatus(response.statusCode)),
        );
      }
      return jsonDecode(response.body);
    } on TimeoutException {
      throw CatalogException(AppFailure.message(FailureKind.timeout));
    } on http.ClientException {
      throw CatalogException(AppFailure.message(FailureKind.connection));
    } on FormatException {
      throw CatalogException(AppFailure.message(FailureKind.invalidData));
    }
  }

  Future<List<MediaEntry>> trending(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
  }) async {
    if (kind == MediaKind.anime) return animeCatalog('', page, trending: true);
    if (kind == MediaKind.game) {
      // RAWG has no weekly trending chart: use popular games released recently.
      if (rawg.isEmpty) {
        throw const CatalogException('Configure a chave RAWG nos Ajustes.');
      }
      final now = DateTime.now();
      String date(DateTime value) => value.toIso8601String().split('T').first;
      final data =
          await get(
                Uri.https('api.rawg.io', '/api/games', {
                  'key': rawg,
                  'page': '$page',
                  'page_size': '15',
                  'ordering': '-added',
                  'dates':
                      '${date(now.subtract(const Duration(days: 90)))},${date(now)}',
                }),
              )
              as JsonMap;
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
    final data =
        await get(
              Uri.https('api.themoviedb.org', '/3/trending/$type/week', {
                'api_key': tmdb,
                'language': 'pt-BR',
                'page': '$page',
              }),
            )
            as JsonMap;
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

  Future<List<MediaEntry>> popular(
    MediaKind kind, {
    String tmdb = '',
    String rawg = '',
    int page = 1,
    bool recent = false,
    String query = '',
    String language = 'pt-BR',
  }) async {
    if (kind == MediaKind.film || kind == MediaKind.series) {
      if (tmdb.isEmpty) {
        throw const CatalogException('Configure a chave TMDB nos Ajustes.');
      }
      final type = kind == MediaKind.film ? 'movie' : 'tv';
      final endpoint = query.isNotEmpty
          ? '/3/search/$type'
          : '/3/$type/${recent ? (kind == MediaKind.film ? 'now_playing' : 'on_the_air') : 'popular'}';
      final data =
          await get(
                Uri.https('api.themoviedb.org', endpoint, {
                  'api_key': tmdb,
                  'language': language,
                  'page': '$page',
                  if (query.isNotEmpty) 'query': query,
                  'include_adult': 'false',
                }),
              )
              as JsonMap;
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
    final data =
        await get(
              Uri.https('api.rawg.io', '/api/games', {
                'key': rawg,
                'page': '$page',
                'page_size': '15',
                'ordering': recent ? '-released' : '-added',
                if (recent)
                  'dates':
                      '${date(now.subtract(const Duration(days: 90)))},${date(now)}',
              }),
            )
            as JsonMap;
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
      case MediaKind.film:
        if (omdb.isEmpty) {
          throw const CatalogException('Configure a chave OMDb nos Ajustes.');
        }
        final data =
            await get(
                  Uri.https('www.omdbapi.com', '/', {
                    'apikey': omdb,
                    's': q,
                    'type': 'movie',
                    'page': '$page',
                  }),
                )
                as JsonMap;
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
        final data =
            await get(Uri.https('api.tvmaze.com', '/search/shows', {'q': q}))
                as List;
        return data.cast<JsonMap>().map((row) {
          final show = row['show'] as JsonMap;
          final id = show['id'];
          final imdb = (show['externals'] as JsonMap?)?['imdb'];
          return MediaEntry(
            id: 'tvmaze:$id',
            externalIds: [
              if (imdb is String && RegExp(r'^tt[0-9]+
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
        final data =
            await get(
                  Uri.https('api.rawg.io', '/api/games', {
                    'key': rawg,
                    'search': q,
                    'page': '$page',
                    'page_size': '15',
                  }),
                )
                as JsonMap;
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
      final matches =
          await get(
                Uri.https('www.wikidata.org', '/w/api.php', {
                  'action': 'wbsearchentities',
                  'search': query,
                  'language': 'pt',
                  'uselang': 'pt',
                  'type': 'item',
                  'limit': '5',
                  'format': 'json',
                }),
              )
              as JsonMap;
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
      final entities =
          await get(
                Uri.https('www.wikidata.org', '/w/api.php', {
                  'action': 'wbgetentities',
                  'ids': ids.join('|'),
                  'props': 'claims',
                  'format': 'json',
                }),
              )
              as JsonMap;
      final entries = <String, MediaEntry>{};
      final type = kind == MediaKind.film ? 'movie' : 'tv';
      for (final entity in (entities['entities'] as JsonMap).values) {
        final claims = (entity as JsonMap)['claims'] as JsonMap?;
        for (final claim in (claims?['P345'] as List? ?? []).cast<JsonMap>()) {
          final snak = claim['mainsnak'] as JsonMap?;
          final value = cleanText((snak?['datavalue'] as JsonMap?)?['value']);
          if (!RegExp(r'^tt[0-9]+$').hasMatch(value)) continue;
          final data =
              await get(
                    Uri.https('api.themoviedb.org', '/3/find/$value', {
                      'api_key': tmdb,
                      'external_source': 'imdb_id',
                      'language': 'pt-BR',
                    }),
                  )
                  as JsonMap;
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
          ? '/v4/anime'
          : recent
          ? '/v4/seasons/now'
          : '/v4/top/anime';
      final data =
          await get(
                Uri.https('api.jikan.moe', path, {
                  'page': '$page',
                  'limit': '15',
                  'sfw': 'true',
                  if (q.isNotEmpty) 'q': q,
                  if (q.isEmpty && !recent)
                    'filter': trending ? 'airing' : 'bypopularity',
                }),
              )
              as JsonMap;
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
          source: 'Jikan / MyAnimeList',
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
    final data = jsonDecode(response.body) as JsonMap;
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
    final identifiers = [entry.id, ...entry.externalIds];
    final imdb = identifiers.where((id) => id.startsWith('imdb:')).firstOrNull;
    final movie = identifiers
        .where((id) => id.startsWith('tmdb:movie:'))
        .firstOrNull;
    if (tmdb.isNotEmpty) {
      try {
        String? id = movie?.split(':').last;
        if (id == null && imdb != null) {
          final found =
              await get(
                    Uri.https(
                      'api.themoviedb.org',
                      '/3/find/${imdb.split(':').last}',
                      {
                        'api_key': tmdb,
                        'external_source': 'imdb_id',
                        'language': 'pt-BR',
                      },
                    ),
                  )
                  as JsonMap;
          final movies = (found['movie_results'] as List? ?? []);
          if (movies.length == 1) {
            id = (movies.single as JsonMap)['id']?.toString();
          }
        }
        if (id != null) {
          final row =
              await get(
                    Uri.https('api.themoviedb.org', '/3/movie/$id', {
                      'api_key': tmdb,
                      'language': 'en-US',
                      'append_to_response': 'external_ids',
                    }),
                  )
                  as JsonMap;
          final runtime = parseRuntime(row['runtime']);
          if (runtime != null) return runtime;
          final linked = row['imdb_id'];
          if (omdb.isNotEmpty && linked is String && linked.startsWith('tt')) {
            final other =
                await get(
                      Uri.https('www.omdbapi.com', '/', {
                        'apikey': omdb,
                        'i': linked,
                        'plot': 'short',
                      }),
                    )
                    as JsonMap;
            final fallback = parseRuntime(other['Runtime']);
            if (fallback != null) return fallback;
          }
        }
      } catch (_) {
        // An unavailable provider must not block the other provider.
      }
    }
    if (omdb.isNotEmpty && imdb != null) {
      try {
        final row =
            await get(
                  Uri.https('www.omdbapi.com', '/', {
                    'apikey': omdb,
                    'i': imdb.split(':').last,
                    'plot': 'short',
                  }),
                )
                as JsonMap;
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
    final id = entry.id.split(':').last;
    var title = entry.title;
    var synopsis = entry.synopsis;
    var rating = entry.externalRating;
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
      final row =
          await get(
                Uri.https('api.themoviedb.org', '/3/$type/$id', {
                  'api_key': tmdb,
                  'language': 'pt-BR',
                  'append_to_response': 'external_ids',
                }),
              )
              as JsonMap;
      title = preferredTitle(row['title'] ?? row['name'], title);
      total = row['number_of_episodes'] as int? ?? total;
      year = preferredTitle(
        cleanText(
          row['release_date'] ?? row['first_air_date'],
        ).split('-').first,
        year,
      );
      runtime = parseRuntime(row['runtime']) ?? runtime;
      genres = names(row['genres']);
      final imdb =
          (row['external_ids'] as JsonMap?)?['imdb_id'] ?? row['imdb_id'];
      if (imdb is String && imdb.startsWith('tt')) {
        externalIds.add('imdb:$imdb');
      }
      if (omdb.isNotEmpty && imdb is String && imdb.startsWith('tt')) {
        try {
          final other =
              await get(
                    Uri.https('www.omdbapi.com', '/', {
                      'apikey': omdb,
                      'i': imdb,
                      'plot': 'full',
                    }),
                  )
                  as JsonMap;
          final external = score(
            num.tryParse(cleanText(other['imdbRating'])),
            'IMDb',
            10,
          );
          if (external.isNotEmpty) rating = external;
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
      if (synopsis.isEmpty || genres.isEmpty) {
        try {
          final fallback =
              await get(
                    Uri.https('api.themoviedb.org', '/3/$type/$id', {
                      'api_key': tmdb,
                      'language': 'en-US',
                    }),
                  )
                  as JsonMap;
          if (synopsis.isEmpty) synopsis = cleanText(fallback['overview']);
          if (genres.isEmpty) genres = names(fallback['genres']);
        } catch (_) {
          /* Preserve known metadata. */
        }
      }
    } else if (entry.id.startsWith('imdb:')) {
      try {
        if (omdb.isEmpty) {
          throw const CatalogException('Configure a chave OMDb nos Ajustes.');
        }
        final row =
            await get(
                  Uri.https('www.omdbapi.com', '/', {
                    'apikey': omdb,
                    'i': id,
                    'plot': 'full',
                  }),
                )
                as JsonMap;
        if (row['Response'] == 'False') {
          throw const CatalogException('Detalhes não disponíveis na OMDb.');
        }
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
      final row =
          await get(Uri.https('api.rawg.io', '/api/games/$id', {'key': rawg}))
              as JsonMap;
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
        final payload =
            await get(Uri.https('api.jikan.moe', '/v4/anime/$id')) as JsonMap;
        final row = payload['data'] as JsonMap;
        synopsis = preferredTitle(row['synopsis'], synopsis);
        total = row['episodes'] as int? ?? total;
        year = preferredTitle(row['year']?.toString(), year);
        final updatedGenres = names(row['genres']);
        if (updatedGenres.isNotEmpty) genres = updatedGenres;
        final updatedRating = score(row['score'], 'MAL', 10);
        if (updatedRating.isNotEmpty) rating = updatedRating;
      } catch (_) {
        // Existing anime metadata remains available when Jikan fails.
      }
    } else if (entry.id.startsWith('tvmaze:')) {
      final episodes =
          await get(Uri.https('api.tvmaze.com', '/shows/$id/episodes')) as List;
      total = episodes.length;
      try {
        final show =
            await get(Uri.https('api.tvmaze.com', '/shows/$id')) as JsonMap;
        final imdb = (show['externals'] as JsonMap?)?['imdb'];
        year = preferredTitle(
          cleanText(show['premiered']).split('-').first,
          year,
        );
        runtime =
            (show['averageRuntime'] ?? show['runtime']) as int? ?? runtime;
        genres = (show['genres'] as List? ?? []).whereType<String>().toList();
        if (imdb is String && imdb.startsWith('tt')) {
          externalIds.add('imdb:$imdb');
        }
        if (omdb.isNotEmpty && imdb is String && imdb.isNotEmpty) {
          final row =
              await get(
                    Uri.https('www.omdbapi.com', '/', {
                      'apikey': omdb,
                      'i': imdb,
                      'plot': 'full',
                    }),
                  )
                  as JsonMap;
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
                      'query(\$id:Int){Media(${mal ? 'idMal' : 'id'}:\$id,type:ANIME){id idMal description episodes genres format seasonYear}}',
                  'variables': {'id': number},
                }),
              )
              .timeout(const Duration(seconds: 15));
          if (response.statusCode == 200) {
            final data = jsonDecode(response.body) as JsonMap;
            final row = (data['data'] as JsonMap?)?['Media'] as JsonMap?;
            if (row != null) {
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
      poster: entry.poster,
      externalRating: rating,
      source: entry.source,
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
).hasMatch(imdb))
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
        final data =
            await get(
                  Uri.https('api.rawg.io', '/api/games', {
                    'key': rawg,
                    'search': q,
                    'page': '$page',
                    'page_size': '15',
                  }),
                )
                as JsonMap;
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
      final matches =
          await get(
                Uri.https('www.wikidata.org', '/w/api.php', {
                  'action': 'wbsearchentities',
                  'search': query,
                  'language': 'pt',
                  'uselang': 'pt',
                  'type': 'item',
                  'limit': '5',
                  'format': 'json',
                }),
              )
              as JsonMap;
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
      final entities =
          await get(
                Uri.https('www.wikidata.org', '/w/api.php', {
                  'action': 'wbgetentities',
                  'ids': ids.join('|'),
                  'props': 'claims',
                  'format': 'json',
                }),
              )
              as JsonMap;
      final entries = <String, MediaEntry>{};
      final type = kind == MediaKind.film ? 'movie' : 'tv';
      for (final entity in (entities['entities'] as JsonMap).values) {
        final claims = (entity as JsonMap)['claims'] as JsonMap?;
        for (final claim in (claims?['P345'] as List? ?? []).cast<JsonMap>()) {
          final snak = claim['mainsnak'] as JsonMap?;
          final value = cleanText((snak?['datavalue'] as JsonMap?)?['value']);
          if (!RegExp(r'^tt[0-9]+$').hasMatch(value)) continue;
          final data =
              await get(
                    Uri.https('api.themoviedb.org', '/3/find/$value', {
                      'api_key': tmdb,
                      'external_source': 'imdb_id',
                      'language': 'pt-BR',
                    }),
                  )
                  as JsonMap;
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
          ? '/v4/anime'
          : recent
          ? '/v4/seasons/now'
          : '/v4/top/anime';
      final data =
          await get(
                Uri.https('api.jikan.moe', path, {
                  'page': '$page',
                  'limit': '15',
                  'sfw': 'true',
                  if (q.isNotEmpty) 'q': q,
                  if (q.isEmpty && !recent)
                    'filter': trending ? 'airing' : 'bypopularity',
                }),
              )
              as JsonMap;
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
          source: 'Jikan / MyAnimeList',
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
    final data = jsonDecode(response.body) as JsonMap;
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
    final identifiers = [entry.id, ...entry.externalIds];
    final imdb = identifiers.where((id) => id.startsWith('imdb:')).firstOrNull;
    final movie = identifiers
        .where((id) => id.startsWith('tmdb:movie:'))
        .firstOrNull;
    if (tmdb.isNotEmpty) {
      try {
        String? id = movie?.split(':').last;
        if (id == null && imdb != null) {
          final found =
              await get(
                    Uri.https(
                      'api.themoviedb.org',
                      '/3/find/${imdb.split(':').last}',
                      {
                        'api_key': tmdb,
                        'external_source': 'imdb_id',
                        'language': 'pt-BR',
                      },
                    ),
                  )
                  as JsonMap;
          final movies = (found['movie_results'] as List? ?? []);
          if (movies.length == 1) {
            id = (movies.single as JsonMap)['id']?.toString();
          }
        }
        if (id != null) {
          final row =
              await get(
                    Uri.https('api.themoviedb.org', '/3/movie/$id', {
                      'api_key': tmdb,
                      'language': 'en-US',
                      'append_to_response': 'external_ids',
                    }),
                  )
                  as JsonMap;
          final runtime = parseRuntime(row['runtime']);
          if (runtime != null) return runtime;
          final linked = row['imdb_id'];
          if (omdb.isNotEmpty && linked is String && linked.startsWith('tt')) {
            final other =
                await get(
                      Uri.https('www.omdbapi.com', '/', {
                        'apikey': omdb,
                        'i': linked,
                        'plot': 'short',
                      }),
                    )
                    as JsonMap;
            final fallback = parseRuntime(other['Runtime']);
            if (fallback != null) return fallback;
          }
        }
      } catch (_) {
        // An unavailable provider must not block the other provider.
      }
    }
    if (omdb.isNotEmpty && imdb != null) {
      try {
        final row =
            await get(
                  Uri.https('www.omdbapi.com', '/', {
                    'apikey': omdb,
                    'i': imdb.split(':').last,
                    'plot': 'short',
                  }),
                )
                as JsonMap;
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
    final id = entry.id.split(':').last;
    var title = entry.title;
    var synopsis = entry.synopsis;
    var rating = entry.externalRating;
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
      final row =
          await get(
                Uri.https('api.themoviedb.org', '/3/$type/$id', {
                  'api_key': tmdb,
                  'language': 'pt-BR',
                  'append_to_response': 'external_ids',
                }),
              )
              as JsonMap;
      title = preferredTitle(row['title'] ?? row['name'], title);
      total = row['number_of_episodes'] as int? ?? total;
      year = preferredTitle(
        cleanText(
          row['release_date'] ?? row['first_air_date'],
        ).split('-').first,
        year,
      );
      runtime = parseRuntime(row['runtime']) ?? runtime;
      genres = names(row['genres']);
      final imdb =
          (row['external_ids'] as JsonMap?)?['imdb_id'] ?? row['imdb_id'];
      if (imdb is String && imdb.startsWith('tt')) {
        externalIds.add('imdb:$imdb');
      }
      if (omdb.isNotEmpty && imdb is String && imdb.startsWith('tt')) {
        try {
          final other =
              await get(
                    Uri.https('www.omdbapi.com', '/', {
                      'apikey': omdb,
                      'i': imdb,
                      'plot': 'full',
                    }),
                  )
                  as JsonMap;
          final external = score(
            num.tryParse(cleanText(other['imdbRating'])),
            'IMDb',
            10,
          );
          if (external.isNotEmpty) rating = external;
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
      if (synopsis.isEmpty || genres.isEmpty) {
        try {
          final fallback =
              await get(
                    Uri.https('api.themoviedb.org', '/3/$type/$id', {
                      'api_key': tmdb,
                      'language': 'en-US',
                    }),
                  )
                  as JsonMap;
          if (synopsis.isEmpty) synopsis = cleanText(fallback['overview']);
          if (genres.isEmpty) genres = names(fallback['genres']);
        } catch (_) {
          /* Preserve known metadata. */
        }
      }
    } else if (entry.id.startsWith('imdb:')) {
      try {
        if (omdb.isEmpty) {
          throw const CatalogException('Configure a chave OMDb nos Ajustes.');
        }
        final row =
            await get(
                  Uri.https('www.omdbapi.com', '/', {
                    'apikey': omdb,
                    'i': id,
                    'plot': 'full',
                  }),
                )
                as JsonMap;
        if (row['Response'] == 'False') {
          throw const CatalogException('Detalhes não disponíveis na OMDb.');
        }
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
      final row =
          await get(Uri.https('api.rawg.io', '/api/games/$id', {'key': rawg}))
              as JsonMap;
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
        final payload =
            await get(Uri.https('api.jikan.moe', '/v4/anime/$id')) as JsonMap;
        final row = payload['data'] as JsonMap;
        synopsis = preferredTitle(row['synopsis'], synopsis);
        total = row['episodes'] as int? ?? total;
        year = preferredTitle(row['year']?.toString(), year);
        final updatedGenres = names(row['genres']);
        if (updatedGenres.isNotEmpty) genres = updatedGenres;
        final updatedRating = score(row['score'], 'MAL', 10);
        if (updatedRating.isNotEmpty) rating = updatedRating;
      } catch (_) {
        // Existing anime metadata remains available when Jikan fails.
      }
    } else if (entry.id.startsWith('tvmaze:')) {
      final episodes =
          await get(Uri.https('api.tvmaze.com', '/shows/$id/episodes')) as List;
      total = episodes.length;
      try {
        final show =
            await get(Uri.https('api.tvmaze.com', '/shows/$id')) as JsonMap;
        final imdb = (show['externals'] as JsonMap?)?['imdb'];
        year = preferredTitle(
          cleanText(show['premiered']).split('-').first,
          year,
        );
        runtime =
            (show['averageRuntime'] ?? show['runtime']) as int? ?? runtime;
        genres = (show['genres'] as List? ?? []).whereType<String>().toList();
        if (imdb is String && imdb.startsWith('tt')) {
          externalIds.add('imdb:$imdb');
        }
        if (omdb.isNotEmpty && imdb is String && imdb.isNotEmpty) {
          final row =
              await get(
                    Uri.https('www.omdbapi.com', '/', {
                      'apikey': omdb,
                      'i': imdb,
                      'plot': 'full',
                    }),
                  )
                  as JsonMap;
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
                      'query(\$id:Int){Media(${mal ? 'idMal' : 'id'}:\$id,type:ANIME){id idMal description episodes genres format seasonYear}}',
                  'variables': {'id': number},
                }),
              )
              .timeout(const Duration(seconds: 15));
          if (response.statusCode == 200) {
            final data = jsonDecode(response.body) as JsonMap;
            final row = (data['data'] as JsonMap?)?['Media'] as JsonMap?;
            if (row != null) {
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
      poster: entry.poster,
      externalRating: rating,
      source: entry.source,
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

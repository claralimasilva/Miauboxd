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
    final response = await client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode == 429) {
      throw const CatalogException('Limite de consultas. Tente mais tarde.');
    }
    if (response.statusCode != 200) {
      throw const CatalogException('Catálogo temporariamente indisponível.');
    }
    return jsonDecode(response.body);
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
            );
          })
          .toList();
    }
    if (kind == MediaKind.anime) {
      if (query.isNotEmpty) return search(kind, query, page: page);
      try {
        final data =
            await get(
                  Uri.https(
                    'api.jikan.moe',
                    recent ? '/v4/seasons/now' : '/v4/top/anime',
                    {
                      'page': '$page',
                      'limit': '15',
                      'sfw': 'true',
                      if (!recent) 'filter': 'bypopularity',
                    },
                  ),
                )
                as JsonMap;
        final entries = (data['data'] as List)
            .cast<JsonMap>()
            .map(
              (row) => MediaEntry(
                id: "mal:${row['mal_id']}",
                title: cleanText(row['title']),
                kind: kind,
                synopsis: cleanText(row['synopsis']),
                total: row['episodes'] as int? ?? 0,
                poster: cleanText(
                  ((row['images'] as JsonMap?)?['jpg']
                      as JsonMap?)?['image_url'],
                ),
                source: 'Jikan / MyAnimeList',
                sourceUrl: cleanText(row['url']),
                externalRating: score(row['score'], 'MAL', 10),
              ),
            )
            .toList();
        if (entries.isNotEmpty) return entries;
      } catch (_) {
        // Use the independent AniList provider if Jikan is unavailable.
      }
      return animeFallback('', page, recent: recent);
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
    if (page == 1 && tmdb.isNotEmpty &&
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
          return MediaEntry(
            id: 'tvmaze:$id',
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
        // AniList offers a keyless alternative if the Jikan endpoint is unavailable.
        try {
          final data =
              await get(
                    Uri.https('api.jikan.moe', '/v4/anime', {
                      'q': q,
                      'page': '$page',
                      'limit': '15',
                    }),
                  )
                  as JsonMap;
          final entries = (data['data'] as List).cast<JsonMap>().map((row) {
            final id = row['mal_id'];
            return MediaEntry(
              id: 'mal:$id',
              title: cleanText(row['title']),
              kind: kind,
              synopsis: cleanText(row['synopsis']),
              total: row['episodes'] as int? ?? 0,
              poster: cleanText(
                ((row['images'] as JsonMap?)?['jpg'] as JsonMap?)?['image_url'],
              ),
              source: 'Jikan / MyAnimeList',
              sourceUrl: cleanText(row['url']),
              externalRating: score(row['score'], 'MAL', 10),
            );
          }).toList();
          if (entries.isNotEmpty) return entries;
        } catch (_) {
          // The alternative provider has its own rate limits.
        }
        return animeFallback(q, page);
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
      final matches = await get(Uri.https('www.wikidata.org', '/w/api.php', {
        'action': 'wbsearchentities',
        'search': query,
        'language': 'pt',
        'uselang': 'pt',
        'type': 'item',
        'limit': '5',
        'format': 'json',
      })) as JsonMap;
      final normalized = query.trim().toLowerCase();
      final ids = <String>[];
      for (final match in (matches['search'] as List).cast<JsonMap>()) {
        final alias = match['match'] as JsonMap?;
        final label = cleanText(alias?['text'] ?? match['label']);
        final id = cleanText(match['id']);
        if (label.toLowerCase() == normalized &&
            RegExp(r'^Q[0-9]+
    String q,
    int page, {
    bool recent = false,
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
                'query(\$page:Int$declarations){Page(page:\$page,perPage:15){media(${arguments}type:ANIME,isAdult:false){id idMal title{romaji english} description episodes averageScore siteUrl coverImage{large}}}}',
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
      );
    }).toList();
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
      final imdb = (row['external_ids'] as JsonMap?)?['imdb_id'] ?? row['imdb_id'];
      if (omdb.isNotEmpty && imdb is String && imdb.startsWith('tt')) {
        try {
          final other = await get(Uri.https('www.omdbapi.com', '/', {
            'apikey': omdb,
            'i': imdb,
            'plot': 'full',
          })) as JsonMap;
          final external = score(num.tryParse(cleanText(other['imdbRating'])), 'IMDb', 10);
          if (external.isNotEmpty) rating = external;
          if (synopsis.isEmpty) synopsis = cleanText(other['Plot']);
        } catch (_) {
          // TMDB remains usable independently.
        }
      }
      final localized = cleanText(row['overview']);
      if (localized.isNotEmpty) synopsis = localized;
    } else if (entry.id.startsWith('imdb:')) {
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
      rating = score(num.tryParse(cleanText(row['imdbRating'])), 'IMDb', 10);
    } else if (entry.id.startsWith('rawg:')) {
      final row =
          await get(Uri.https('api.rawg.io', '/api/games/$id', {'key': rawg}))
              as JsonMap;
      synopsis = cleanText(row['description_raw']);
      rating = score(row['metacritic'], 'Metacritic', 100);
    } else if (entry.id.startsWith('tvmaze:')) {
      final episodes =
          await get(Uri.https('api.tvmaze.com', '/shows/$id/episodes')) as List;
      total = episodes.length;
      if (omdb.isNotEmpty) {
        try {
          final show =
              await get(Uri.https('api.tvmaze.com', '/shows/$id')) as JsonMap;
          final imdb = (show['externals'] as JsonMap?)?['imdb'];
          if (imdb is String && imdb.isNotEmpty) {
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
          // TVmaze metadata remains available if OMDb is unavailable.
        }
      }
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
    );
  }
}
).hasMatch(id)) {
          ids.add(id);
        }
      }
      if (ids.isEmpty) return [];
      final entities = await get(Uri.https('www.wikidata.org', '/w/api.php', {
        'action': 'wbgetentities',
        'ids': ids.join('|'),
        'props': 'claims',
        'format': 'json',
      })) as JsonMap;
      final entries = <String, MediaEntry>{};
      final type = kind == MediaKind.film ? 'movie' : 'tv';
      for (final entity in (entities['entities'] as JsonMap).values) {
        final claims = (entity as JsonMap)['claims'] as JsonMap?;
        for (final claim in (claims?['P345'] as List? ?? []).cast<JsonMap>()) {
          final snak = claim['mainsnak'] as JsonMap?;
          final value = cleanText((snak?['datavalue'] as JsonMap?)?['value']);
          if (!RegExp(r'^tt[0-9]+
    String q,
    int page, {
    bool recent = false,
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
                'query(\$page:Int$declarations){Page(page:\$page,perPage:15){media(${arguments}type:ANIME,isAdult:false){id idMal title{romaji english} description episodes averageScore siteUrl coverImage{large}}}}',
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
      );
    }).toList();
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
      final imdb = (row['external_ids'] as JsonMap?)?['imdb_id'] ?? row['imdb_id'];
      if (omdb.isNotEmpty && imdb is String && imdb.startsWith('tt')) {
        try {
          final other = await get(Uri.https('www.omdbapi.com', '/', {
            'apikey': omdb,
            'i': imdb,
            'plot': 'full',
          })) as JsonMap;
          final external = score(num.tryParse(cleanText(other['imdbRating'])), 'IMDb', 10);
          if (external.isNotEmpty) rating = external;
          if (synopsis.isEmpty) synopsis = cleanText(other['Plot']);
        } catch (_) {
          // TMDB remains usable independently.
        }
      }
      final localized = cleanText(row['overview']);
      if (localized.isNotEmpty) synopsis = localized;
    } else if (entry.id.startsWith('imdb:')) {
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
      rating = score(num.tryParse(cleanText(row['imdbRating'])), 'IMDb', 10);
    } else if (entry.id.startsWith('rawg:')) {
      final row =
          await get(Uri.https('api.rawg.io', '/api/games/$id', {'key': rawg}))
              as JsonMap;
      synopsis = cleanText(row['description_raw']);
      rating = score(row['metacritic'], 'Metacritic', 100);
    } else if (entry.id.startsWith('tvmaze:')) {
      final episodes =
          await get(Uri.https('api.tvmaze.com', '/shows/$id/episodes')) as List;
      total = episodes.length;
      if (omdb.isNotEmpty) {
        try {
          final show =
              await get(Uri.https('api.tvmaze.com', '/shows/$id')) as JsonMap;
          final imdb = (show['externals'] as JsonMap?)?['imdb'];
          if (imdb is String && imdb.isNotEmpty) {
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
          // TVmaze metadata remains available if OMDb is unavailable.
        }
      }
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
    );
  }
}
).hasMatch(value)) continue;
          final data = await get(Uri.https('api.themoviedb.org', '/3/find/$value', {
            'api_key': tmdb,
            'external_source': 'imdb_id',
            'language': 'pt-BR',
          })) as JsonMap;
          for (final row in (data['${type}_results'] as List? ?? []).cast<JsonMap>()) {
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
              poster: poster.isEmpty ? '' : 'https://image.tmdb.org/t/p/w342$poster',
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

  Future<List<MediaEntry>> animeFallback(
    String q,
    int page, {
    bool recent = false,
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
                'query(\$page:Int$declarations){Page(page:\$page,perPage:15){media(${arguments}type:ANIME,isAdult:false){id idMal title{romaji english} description episodes averageScore siteUrl coverImage{large}}}}',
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
      );
    }).toList();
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
      final imdb = (row['external_ids'] as JsonMap?)?['imdb_id'] ?? row['imdb_id'];
      if (omdb.isNotEmpty && imdb is String && imdb.startsWith('tt')) {
        try {
          final other = await get(Uri.https('www.omdbapi.com', '/', {
            'apikey': omdb,
            'i': imdb,
            'plot': 'full',
          })) as JsonMap;
          final external = score(num.tryParse(cleanText(other['imdbRating'])), 'IMDb', 10);
          if (external.isNotEmpty) rating = external;
          if (synopsis.isEmpty) synopsis = cleanText(other['Plot']);
        } catch (_) {
          // TMDB remains usable independently.
        }
      }
      final localized = cleanText(row['overview']);
      if (localized.isNotEmpty) synopsis = localized;
    } else if (entry.id.startsWith('imdb:')) {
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
      rating = score(num.tryParse(cleanText(row['imdbRating'])), 'IMDb', 10);
    } else if (entry.id.startsWith('rawg:')) {
      final row =
          await get(Uri.https('api.rawg.io', '/api/games/$id', {'key': rawg}))
              as JsonMap;
      synopsis = cleanText(row['description_raw']);
      rating = score(row['metacritic'], 'Metacritic', 100);
    } else if (entry.id.startsWith('tvmaze:')) {
      final episodes =
          await get(Uri.https('api.tvmaze.com', '/shows/$id/episodes')) as List;
      total = episodes.length;
      if (omdb.isNotEmpty) {
        try {
          final show =
              await get(Uri.https('api.tvmaze.com', '/shows/$id')) as JsonMap;
          final imdb = (show['externals'] as JsonMap?)?['imdb'];
          if (imdb is String && imdb.isNotEmpty) {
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
          // TVmaze metadata remains available if OMDb is unavailable.
        }
      }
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
    );
  }
}

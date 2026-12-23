import 'dart:convert';

import 'package:http/http.dart' as http;

import 'cache_rules.dart' show isValidImdbId;
import 'catalog.dart';
import 'library.dart';
import 'shared_catalog.dart';
import 'social_library.dart';

/// Public metadata only: use the exact shared ID, never a title match.
class SharedCatalogResolver {
  SharedCatalogResolver(this.client) : catalog = Catalog(client);
  final http.Client client;
  final Catalog catalog;

  static Map<String, dynamic> _map(Object? value) =>
      value is Map<String, dynamic> ? value : <String, dynamic>{};

  static String _photo(Object? value) {
    final text = cleanText(value);
    final uri = Uri.tryParse(text);
    return uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? text
        : '';
  }

  static String _tmdbPoster(Object? value) {
    final path = cleanText(value);
    return RegExp(r'^/[a-zA-Z0-9_-]+\.(jpg|jpeg|png|webp)$').hasMatch(path)
        ? 'https://image.tmdb.org/t/p/w342$path'
        : '';
  }

  Future<MediaEntry?> resolve(
    SharedWork work, {
    String tmdb = '',
    String omdb = '',
    String rawg = '',
  }) async {
    final id = work.catalogId;
    final normalized = catalogIdentifiers(
      MediaEntry(id: id, title: work.title, kind: work.kind),
    );
    if (!normalized.contains(id)) return null;
    final number = id.split(':').last;
    tmdb = catalogAccessKey(tmdb);
    omdb = catalogAccessKey(omdb);
    rawg = catalogAccessKey(rawg);
    MediaEntry entry(
      String source,
      String url,
      String poster, {
      String title = '',
      String synopsis = '',
      int total = 0,
    }) => MediaEntry(
      id: id,
      title: title.isEmpty ? work.title : title,
      kind: work.kind,
      poster: poster,
      source: source,
      sourceUrl: url,
      synopsis: synopsis,
      total: total,
    );

    if (work.kind == MediaKind.game && id.startsWith('steam:')) {
      // Same official CDN artwork used by Steam imports in the library.
      return entry(
        'Steam',
        'https://store.steampowered.com/app/$number/',
        'https://cdn.cloudflare.steamstatic.com/steam/apps/$number/library_600x900.jpg',
      );
    }
    final type = work.kind == MediaKind.film ? 'movie' : 'tv';
    if ((work.kind == MediaKind.film || work.kind == MediaKind.series) &&
        id.startsWith('tmdb:$type:') &&
        tmdb.isNotEmpty) {
      final row = _map(
        await catalog.get(
          Uri.https('api.themoviedb.org', '/3/$type/$number', {
            'api_key': tmdb,
            'language': 'pt-BR',
          }),
        ),
      );
      if (row['id']?.toString() != number || row['adult'] == true) return null;
      return entry(
        'TMDB',
        'https://www.themoviedb.org/$type/$number',
        _tmdbPoster(row['poster_path']),
        title: preferredTitle(row['title'] ?? row['name'], work.title),
        synopsis: cleanText(row['overview']),
        total: row['number_of_episodes'] is int
            ? row['number_of_episodes'] as int
            : 0,
      );
    }
    if ((work.kind == MediaKind.film || work.kind == MediaKind.series) &&
        id.startsWith('imdb:') &&
        isValidImdbId(number) &&
        omdb.isNotEmpty) {
      final row = _map(
        await catalog.get(
          Uri.https('www.omdbapi.com', '/', {
            'apikey': omdb,
            'i': number,
            'plot': 'short',
          }),
        ),
      );
      if (row['imdbID'] != number ||
          row['Type'] != (work.kind == MediaKind.film ? 'movie' : 'series')) {
        return null;
      }
      return entry(
        'OMDb',
        'https://www.imdb.com/title/$number/',
        _photo(row['Poster']),
        title: cleanText(row['Title']),
        synopsis: cleanText(row['Plot']),
      );
    }
    if (work.kind == MediaKind.series && id.startsWith('tvmaze:')) {
      final row = _map(
        await catalog.get(Uri.https('api.tvmaze.com', '/shows/$number')),
      );
      if (row['id']?.toString() != number) return null;
      return entry(
        'TVMaze',
        'https://www.tvmaze.com/shows/$number',
        _photo(_map(row['image'])['medium']),
        title: cleanText(row['name']),
        synopsis: cleanText(row['summary']),
      );
    }
    if (work.kind == MediaKind.game &&
        id.startsWith('rawg:') &&
        rawg.isNotEmpty) {
      final row = _map(
        await catalog.get(
          Uri.https('api.rawg.io', '/api/games/$number', {'key': rawg}),
        ),
      );
      if (row['id']?.toString() != number) return null;
      return entry(
        'RAWG',
        'https://rawg.io/games/$number',
        _photo(row['background_image']),
        title: cleanText(row['name']),
        synopsis: cleanText(row['description_raw']),
      );
    }
    if (work.kind == MediaKind.anime &&
        (id.startsWith('mal:') || id.startsWith('anilist:'))) {
      final mal = id.startsWith('mal:');
      try {
        final response = await client
            .post(
              Uri.https('graphql.anilist.co', '/'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'query':
                    'query(\$id:Int){Media(${mal ? 'idMal' : 'id'}:\$id,type:ANIME){id idMal isAdult title{romaji english} coverImage{medium large} description episodes}}',
                'variables': {'id': int.parse(number)},
              }),
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode == 200) {
          final data = _map(jsonDecode(response.body));
          final row = _map(_map(data['data'])['Media']);
          if (row['isAdult'] == true) return null;
          if (data['errors'] == null &&
              row[mal ? 'idMal' : 'id']?.toString() == number) {
            final names = _map(row['title']);
            final image = _map(row['coverImage']);
            return entry(
              'AniList',
              'https://anilist.co/anime/${row['id']}',
              _photo(image['large'] ?? image['medium']),
              title: preferredTitle(names['english'], names['romaji']),
              synopsis: cleanText(row['description']),
              total: row['episodes'] is int ? row['episodes'] as int : 0,
            );
          }
        }
      } catch (_) {
        if (!mal) rethrow;
      }
      if (!mal) return null;
      final row = _map(
        _map(
          await catalog.get(Uri.https('api.jikan.moe', '/v4/anime/$number')),
        )['data'],
      );
      if (row['mal_id']?.toString() != number) return null;
      return entry(
        'MAL',
        'https://myanimelist.net/anime/$number',
        _photo(_map(_map(row['images'])['jpg'])['image_url']),
        title: cleanText(row['title']),
        synopsis: cleanText(row['synopsis']),
        total: row['episodes'] is int ? row['episodes'] as int : 0,
      );
    }
    return null;
  }
}

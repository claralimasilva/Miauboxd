import 'dart:convert';

import 'package:http/http.dart' as http;

import 'artist_catalog.dart';
import 'catalog.dart';
import 'library.dart';
import 'shared_catalog.dart';

class ArtistWork {
  ArtistWork(this.entry, this.roles, this.characters);
  final MediaEntry entry;
  final Set<ArtistRole> roles;
  final Set<String> characters;
}

class ArtistFilmographyPage {
  const ArtistFilmographyPage(this.works, {this.hasNext = false});
  final List<ArtistWork> works;
  final bool hasNext;
}

List<ArtistWork> mergeArtistWorks(Iterable<ArtistWork> works) {
  final byId = <String, ArtistWork>{};
  for (final work in works) {
    final previous = byId[work.entry.id];
    byId[work.entry.id] = ArtistWork(
      previous?.entry ?? work.entry,
      {...?previous?.roles, ...work.roles},
      {...?previous?.characters, ...work.characters},
    );
  }
  final result = byId.values.toList();
  result.sort((a, b) {
    final year = b.entry.releaseYear.compareTo(a.entry.releaseYear);
    return year != 0
        ? year
        : a.entry.title.toLowerCase().compareTo(b.entry.title.toLowerCase());
  });
  return result;
}

class ArtistFilmography {
  ArtistFilmography(this.client) : catalog = Catalog(client);
  final http.Client client;
  final Catalog catalog;

  static JsonMap _map(Object? value) => ArtistCatalog.map(value);
  static Iterable<JsonMap> _rows(Object? value) => ArtistCatalog.rows(value);
  static String _year(Object? date) {
    final match = RegExp(r'^\d{4}').firstMatch(cleanText(date));
    return match?.group(0) ?? '';
  }

  ArtistWork _work(MediaEntry entry, ArtistRole role, String character) =>
      ArtistWork(entry, {role}, {if (character.isNotEmpty) character});

  Future<ArtistFilmographyPage> load(
    ArtistCredit artist, {
    String tmdb = '',
    int page = 1,
  }) async {
    final parts = artist.id.split(':');
    if (parts.length != 3 || page < 1) return const ArtistFilmographyPage([]);
    final id = ArtistCatalog.providerId(parts.last);
    if (id == null) return const ArtistFilmographyPage([]);
    if (parts[0] == 'anilist' && parts[1] == 'staff') return _anilist(id, page);
    if (page != 1) return const ArtistFilmographyPage([]);
    if (parts[0] == 'tmdb' && parts[1] == 'person') {
      tmdb = catalogAccessKey(tmdb);
      if (tmdb.isEmpty) {
        throw const CatalogException('Configure a chave TMDB nos Ajustes.');
      }
      return _tmdb(id, tmdb);
    }
    if (parts[0] == 'tvmaze' && parts[1] == 'person') return _tvmaze(id);
    if (parts[0] == 'mal' && parts[1] == 'person') return _mal(id);
    return const ArtistFilmographyPage([]);
  }

  Future<ArtistFilmographyPage> _tmdb(int id, String key) async {
    final data = _map(
      await catalog.get(
        Uri.https('api.themoviedb.org', '/3/person/$id/combined_credits', {
          'api_key': key,
          'language': 'pt-BR',
        }),
      ),
    );
    final works = <ArtistWork>[];
    for (final (group, role) in [
      ('cast', ArtistRole.actor),
      ('crew', ArtistRole.director),
    ]) {
      for (final row in _rows(data[group])) {
        if (row['adult'] == true ||
            (role == ArtistRole.director && row['job'] != 'Director')) {
          continue;
        }
        final type = row['media_type'];
        final workId = ArtistCatalog.providerId(row['id']);
        final title = preferredTitle(
          row['title'] ?? row['name'],
          row['original_title'] ?? row['original_name'],
        );
        if (workId == null ||
            title.isEmpty ||
            (type != 'movie' && type != 'tv')) {
          continue;
        }
        final path = cleanText(row['poster_path']);
        works.add(
          _work(
            MediaEntry(
              id: 'tmdb:$type:$workId',
              title: title,
              kind: type == 'movie' ? MediaKind.film : MediaKind.series,
              poster:
                  RegExp(
                    r'^/[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp)$',
                  ).hasMatch(path)
                  ? 'https://image.tmdb.org/t/p/w342$path'
                  : '',
              synopsis: cleanText(row['overview']),
              releaseYear: _year(row['release_date'] ?? row['first_air_date']),
              source: 'TMDB',
              sourceUrl: 'https://www.themoviedb.org/$type/$workId',
            ),
            role,
            role == ArtistRole.actor ? cleanText(row['character']) : '',
          ),
        );
      }
    }
    return ArtistFilmographyPage(mergeArtistWorks(works));
  }

  Future<ArtistFilmographyPage> _anilist(int id, int page) async {
    const fields =
        'id idMal type isAdult title{romaji english} coverImage{medium} seasonYear';
    final response = await client
        .post(
          Uri.https('graphql.anilist.co', '/'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'query':
                'query(\$id:Int,\$page:Int){Staff(id:\$id){'
                'characterMedia(page:\$page,perPage:25){pageInfo{hasNextPage} edges{node{$fields} characters{name{full}}}}'
                'staffMedia(page:\$page,perPage:25){pageInfo{hasNextPage} edges{staffRole node{$fields}}}}}',
            'variables': {'id': id, 'page': page},
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw const CatalogException('Filmografia indisponível.');
    }
    final data = _map(jsonDecode(response.body));
    if (data['errors'] != null) {
      throw const CatalogException('Filmografia indisponível.');
    }
    final staff = _map(_map(data['data'])['Staff']);
    final works = <ArtistWork>[];
    var more = false;
    for (final (group, role) in [
      ('characterMedia', ArtistRole.voiceActor),
      ('staffMedia', ArtistRole.director),
    ]) {
      final connection = _map(staff[group]);
      more = more || _map(connection['pageInfo'])['hasNextPage'] == true;
      for (final edge in _rows(connection['edges'])) {
        if (role == ArtistRole.director &&
            cleanText(edge['staffRole']).toLowerCase() != 'director') {
          continue;
        }
        final media = _map(edge['node']);
        if (media['type'] != 'ANIME' || media['isAdult'] == true) continue;
        final workId = ArtistCatalog.providerId(media['id']);
        final mal = ArtistCatalog.providerId(media['idMal']);
        final names = _map(media['title']);
        final title = preferredTitle(names['english'], names['romaji']);
        if (workId == null || title.isEmpty) continue;
        final characters = _rows(edge['characters'])
            .map((c) => cleanText(_map(c['name'])['full']))
            .where((name) => name.isNotEmpty)
            .toSet();
        works.add(
          ArtistWork(
            MediaEntry(
              id: mal == null ? 'anilist:$workId' : 'mal:$mal',
              externalIds: ['anilist:$workId'],
              title: title,
              kind: MediaKind.anime,
              poster: ArtistCatalog.photo(_map(media['coverImage'])['medium']),
              releaseYear: _year(media['seasonYear']),
              source: 'AniList',
              sourceUrl: 'https://anilist.co/anime/$workId',
            ),
            {role},
            characters,
          ),
        );
      }
    }
    return ArtistFilmographyPage(mergeArtistWorks(works), hasNext: more);
  }

  Future<ArtistFilmographyPage> _tvmaze(int id) async {
    final data = await catalog.get(
      Uri.https('api.tvmaze.com', '/people/$id/castcredits', {
        'embed[]': 'show',
      }),
    );
    final works = <ArtistWork>[];
    for (final row in _rows(data)) {
      final show = _map(_map(row['_embedded'])['show']);
      final workId = ArtistCatalog.providerId(show['id']);
      final title = cleanText(show['name']);
      if (workId == null || title.isEmpty) continue;
      works.add(
        _work(
          MediaEntry(
            id: 'tvmaze:$workId',
            title: title,
            kind: MediaKind.series,
            poster: ArtistCatalog.photo(_map(show['image'])['medium']),
            releaseYear: _year(show['premiered']),
            source: 'TVMaze',
            sourceUrl: 'https://www.tvmaze.com/shows/$workId',
            synopsis: cleanText(show['summary']),
          ),
          ArtistRole.actor,
          '',
        ),
      );
    }
    return ArtistFilmographyPage(mergeArtistWorks(works));
  }

  Future<ArtistFilmographyPage> _mal(int id) async {
    final data = _map(
      _map(
        await catalog.get(Uri.https('api.jikan.moe', '/v4/people/$id/full')),
      )['data'],
    );
    final works = <ArtistWork>[];
    for (final (group, role) in [
      ('voices', ArtistRole.voiceActor),
      ('anime', ArtistRole.director),
    ]) {
      for (final row in _rows(data[group])) {
        if (role == ArtistRole.director &&
            cleanText(row['position']).toLowerCase() != 'director') {
          continue;
        }
        final anime = _map(row['anime']);
        final workId = ArtistCatalog.providerId(anime['mal_id']);
        final title = cleanText(anime['title']);
        if (workId == null || title.isEmpty) continue;
        works.add(
          _work(
            MediaEntry(
              id: 'mal:$workId',
              title: title,
              kind: MediaKind.anime,
              poster: ArtistCatalog.photo(
                _map(_map(anime['images'])['jpg'])['image_url'],
              ),
              source: 'MAL',
              sourceUrl: 'https://myanimelist.net/anime/$workId',
            ),
            role,
            cleanText(_map(row['character'])['name']),
          ),
        );
      }
    }
    return ArtistFilmographyPage(mergeArtistWorks(works));
  }
}

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'catalog.dart';
import 'library.dart';
import 'shared_catalog.dart';

enum ArtistRole { actor, voiceActor, director }

/// Provider-specific identity: never merge people just because names match.
class ArtistCredit {
  const ArtistCredit({
    required this.id,
    required this.name,
    required this.role,
    this.photo = '',
    this.character = '',
    this.language = '',
  });

  final String id, name, photo, character, language;
  final ArtistRole role;
}

class ArtistCatalog {
  ArtistCatalog(this.client) : catalog = Catalog(client);

  final http.Client client;
  final Catalog catalog;

  static const maxCredits = 160;

  static JsonMap map(Object? value) =>
      value is Map<String, dynamic> ? value : <String, dynamic>{};

  static Iterable<JsonMap> rows(Object? value) =>
      value is List ? value.whereType<JsonMap>() : const <JsonMap>[];

  static String photo(Object? value) {
    final text = cleanText(value);
    final uri = Uri.tryParse(text);
    return uri != null &&
            uri.scheme == 'https' &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? text
        : '';
  }

  static String tmdbPhoto(Object? value) {
    final path = cleanText(value);
    return RegExp(r'^/[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp)$').hasMatch(path)
        ? 'https://image.tmdb.org/t/p/w185$path'
        : '';
  }

  static int? providerId(Object? value) {
    final id = int.tryParse(cleanText(value));
    return id != null && id > 0 && id <= 999999999999 ? id : null;
  }

  static int? exactId(MediaEntry entry, String prefix) {
    for (final id in [entry.id, ...entry.externalIds]) {
      if (id.startsWith(prefix)) {
        final number = providerId(id.substring(prefix.length));
        if (number != null) return number;
      }
    }
    return null;
  }

  static List<ArtistCredit> unique(Iterable<ArtistCredit> credits) {
    final seen = <(String, ArtistRole, String, String)>{};
    return credits
        .where(
          (credit) => seen.add((
            credit.id,
            credit.role,
            credit.character,
            credit.language,
          )),
        )
        .take(maxCredits)
        .toList();
  }

  /// Call only when a work's credits section is opened. ApiCacheClient
  /// supplies offline cache, request queuing and the shared TMDB fallback.
  Future<List<ArtistCredit>> credits(
    MediaEntry entry, {
    String tmdb = '',
  }) async {
    if (entry.kind == MediaKind.game) return const [];
    if (entry.kind == MediaKind.anime) return _anime(entry);
    tmdb = catalogAccessKey(tmdb);
    final type = entry.kind == MediaKind.film ? 'movie' : 'tv';
    if (tmdb.isEmpty) return _tvmaze(entry);
    var id = exactId(entry, 'tmdb:$type:');
    if (id == null) {
      final imdb = [
        entry.id,
        ...entry.externalIds,
      ].where((id) => RegExp(r'^imdb:tt[0-9]{1,12}$').hasMatch(id)).firstOrNull;
      if (imdb != null) {
        final data = map(
          await catalog.get(
            Uri.https('api.themoviedb.org', '/3/find/${imdb.substring(5)}', {
              'api_key': tmdb,
              'external_source': 'imdb_id',
            }),
          ),
        );
        final matches = rows(data['${type}_results']).toList();
        if (matches.length == 1) id = providerId(matches.single['id']);
      }
    }
    if (id == null) return _tvmaze(entry);
    final data = map(
      await catalog.get(
        Uri.https('api.themoviedb.org', '/3/$type/$id/credits', {
          'api_key': tmdb,
          'language': 'pt-BR',
        }),
      ),
    );
    final result = <ArtistCredit>[];
    for (final (group, role) in [
      ('cast', ArtistRole.actor),
      ('crew', ArtistRole.director),
    ]) {
      for (final row in rows(data[group])) {
        if (role == ArtistRole.director && row['job'] != 'Director') continue;
        final person = providerId(row['id']);
        final name = cleanText(row['name']);
        if (person == null || name.isEmpty || row['adult'] == true) continue;
        result.add(
          ArtistCredit(
            id: 'tmdb:person:$person',
            name: name,
            role: role,
            photo: tmdbPhoto(row['profile_path']),
            character: role == ArtistRole.actor
                ? cleanText(row['character'])
                : '',
          ),
        );
      }
    }
    return unique(result);
  }

  Future<List<ArtistCredit>> _tvmaze(MediaEntry entry) async {
    if (entry.kind != MediaKind.series) return const [];
    final id = exactId(entry, 'tvmaze:');
    if (id == null) return const [];
    final data = await catalog.get(
      Uri.https('api.tvmaze.com', '/shows/$id/cast'),
    );
    final result = <ArtistCredit>[];
    for (final row in rows(data)) {
      final person = map(row['person']);
      final personId = providerId(person['id']);
      final name = cleanText(person['name']);
      if (personId == null || name.isEmpty) continue;
      result.add(
        ArtistCredit(
          id: 'tvmaze:person:$personId',
          name: name,
          role: ArtistRole.actor,
          photo: photo(map(person['image'])['medium']),
          character: cleanText(map(row['character'])['name']),
        ),
      );
    }
    return unique(result);
  }

  Future<List<ArtistCredit>> _anime(MediaEntry entry) async {
    final ani = exactId(entry, 'anilist:');
    final mal = exactId(entry, 'mal:');
    if (ani == null && mal == null) return const [];
    final field = ani != null ? 'id' : 'idMal';
    final result = <ArtistCredit>[];
    try {
      final response = await client
          .post(
            Uri.https('graphql.anilist.co', '/'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'query':
                  'query(\$id:Int){Media($field:\$id,type:ANIME){'
                  'characters(page:1,perPage:25,sort:[ROLE,RELEVANCE]){edges{'
                  'node{name{full}} voiceActors{ id name{full} image{medium} languageV2 }}}'
                  'staff(page:1,perPage:50){edges{role node{id name{full} image{medium}}}}}}',
              'variables': {'id': ani ?? mal},
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw const CatalogException('Elenco indisponível');
      }
      final data = map(jsonDecode(response.body));
      if (data['errors'] != null) {
        throw const CatalogException('Elenco indisponível');
      }
      final media = map(map(data['data'])['Media']);
      for (final edge in rows(map(media['characters'])['edges'])) {
        final character = cleanText(map(map(edge['node'])['name'])['full']);
        for (final actor in rows(edge['voiceActors'])) {
          final id = providerId(actor['id']);
          final name = cleanText(map(actor['name'])['full']);
          if (id == null || name.isEmpty) continue;
          result.add(
            ArtistCredit(
              id: 'anilist:staff:$id',
              name: name,
              role: ArtistRole.voiceActor,
              photo: photo(map(actor['image'])['medium']),
              character: character,
              language: cleanText(actor['languageV2']),
            ),
          );
        }
      }
      for (final edge in rows(map(media['staff'])['edges'])) {
        if (cleanText(edge['role']).toLowerCase() != 'director') continue;
        final person = map(edge['node']);
        final id = providerId(person['id']);
        final name = cleanText(map(person['name'])['full']);
        if (id == null || name.isEmpty) continue;
        result.add(
          ArtistCredit(
            id: 'anilist:staff:$id',
            name: name,
            role: ArtistRole.director,
            photo: photo(map(person['image'])['medium']),
          ),
        );
      }
      if (result.isNotEmpty || mal == null) return unique(result);
    } catch (_) {
      if (mal == null) rethrow;
    }
    // MAL identity is explicit; never match an anime by title alone.
    final data = map(
      await catalog.get(
        Uri.https('api.jikan.moe', '/v4/anime/$mal/characters'),
      ),
    );
    for (final row in rows(data['data'])) {
      final character = cleanText(map(row['character'])['name']);
      for (final actor in rows(row['voice_actors'])) {
        final person = map(actor['person']);
        final id = providerId(person['mal_id']);
        final name = cleanText(person['name']);
        if (id == null || name.isEmpty) continue;
        result.add(
          ArtistCredit(
            id: 'mal:person:$id',
            name: name,
            role: ArtistRole.voiceActor,
            photo: photo(map(map(person['images'])['jpg'])['image_url']),
            character: character,
            language: cleanText(actor['language']),
          ),
        );
      }
    }
    return unique(result);
  }
}

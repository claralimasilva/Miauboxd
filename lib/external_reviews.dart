import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

import 'catalog.dart';
import 'igdb.dart';
import 'library.dart';
import 'shared_catalog.dart';

class ExternalRating {
  const ExternalRating(
    this.source,
    this.value,
    this.maximum, {
    this.critics = false,
    this.count,
    this.percentage = false,
    this.platform,
    this.url,
  });
  final String source;
  final double value;
  final int maximum;
  final bool critics, percentage;
  final int? count;
  final String? platform, url;
  String get label => percentage
      ? '${value.toStringAsFixed(0)}% positivas'
      : '${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1).replaceAll('.', ',')}/$maximum';
}

class ExternalReviewLink {
  const ExternalReviewLink(
    this.source,
    this.title,
    this.url, {
    this.language,
    this.rating,
    this.individual = false,
    this.critics = false,
  });
  final String source, title, url;
  final String? language, rating;
  final bool individual, critics;
}

class ExternalReviewData {
  const ExternalReviewData(this.ratings, this.links, this.failed);
  final List<ExternalRating> ratings;
  final List<ExternalReviewLink> links;
  final bool failed;

  // Generic links to review pages alone do not prove any review exists.
  bool get hasContent =>
      ratings.isNotEmpty || links.any((link) => link.individual);
}

double? externalScore(Object? raw, int max) {
  final n = raw is num
      ? raw.toDouble()
      : double.tryParse(raw?.toString() ?? '');
  return n != null && n.isFinite && n > 0 && n <= max ? n : null;
}

String? externalSourceUrl(Object? raw, Set<String> hosts) {
  if (raw is! String) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      !hosts.contains(uri.host)) {
    return null;
  }
  return uri.toString();
}

/// Keep source scales and provenance. Never interpret audience ratings as critics.
List<ExternalRating> omdbReviewRatings(Map row) {
  final result = <ExternalRating>[];
  final meta = externalScore(row['Metascore'], 100);
  if (meta != null) {
    result.add(ExternalRating('Metacritic via OMDb', meta, 100, critics: true));
  }
  for (final item in (row['Ratings'] as List? ?? []).whereType<Map>()) {
    final value = item['Value'];
    if (value is! String) continue;
    if (item['Source'] == 'Rotten Tomatoes' && value.endsWith('%')) {
      final score = externalScore(value.substring(0, value.length - 1), 100);
      if (score != null) {
        result.add(
          ExternalRating(
            'Rotten Tomatoes via OMDb',
            score,
            100,
            critics: true,
            percentage: true,
          ),
        );
      }
    }
  }
  final imdb = externalScore(row['imdbRating'], 10);
  if (imdb != null) {
    result.add(
      ExternalRating(
        'IMDb via OMDb',
        imdb,
        10,
        count: int.tryParse(
          (row['imdbVotes'] ?? '').toString().replaceAll(',', ''),
        ),
      ),
    );
  }
  return result;
}

List<ExternalRating> igdbReviewRatings(Map row) {
  final url = externalSourceUrl(row['url'], {'www.igdb.com', 'igdb.com'});
  final critic = externalScore(row['aggregated_rating'], 100);
  final audience = externalScore(row['rating'], 100);
  return [
    if (critic != null)
      ExternalRating(
        'IGDB · crítica externa',
        critic,
        100,
        critics: true,
        count: (row['aggregated_rating_count'] as num?)?.toInt(),
        url: url,
      ),
    if (audience != null)
      ExternalRating(
        'IGDB · jogadores',
        audience,
        100,
        count: (row['rating_count'] as num?)?.toInt(),
        url: url,
      ),
  ];
}

class ExternalReviews {
  ExternalReviews(this.client, {this.storage = const FlutterSecureStorage()});
  final http.Client client;
  final FlutterSecureStorage storage;
  static final _cache = <String, (DateTime, ExternalReviewData)>{};
  static final _pending = <String, Future<ExternalReviewData>>{};

  Future<ExternalReviewData> read(MediaEntry work, {int episode = 0}) async {
    // A whole-work score is never a score for a particular episode.
    if (episode != 0 || work.isSoftware || catalogIdentifiers(work).isEmpty) {
      return const ExternalReviewData([], [], false);
    }
    final ids = catalogIdentifiers(work).toList()..sort();
    final key = '${work.kind.index}:${ids.join(',')}';
    final cached = _cache[key];
    if (cached != null &&
        DateTime.now().difference(cached.$1) <
            Duration(minutes: cached.$2.failed ? 2 : 15)) {
      return cached.$2;
    }
    final pending = _pending[key];
    if (pending != null) return pending;
    final task = _read(work, ids);
    _pending[key] = task;
    try {
      final result = await task;
      _cache[key] = (DateTime.now(), result);
      if (_cache.length > 40) _cache.remove(_cache.keys.first);
      return result;
    } finally {
      _pending.remove(key);
    }
  }

  Future<ExternalReviewData> _read(MediaEntry work, List<String> ids) async {
    final ratings = <ExternalRating>[];
    final links = <ExternalReviewLink>[];
    final catalog = Catalog(client);
    bool failed = false;
    String? id(String prefix) {
      final matches = ids.where((value) => value.startsWith(prefix)).toList();
      return matches.length == 1
          ? matches.single.substring(prefix.length)
          : null;
    }

    Future<void> attempt(Future<void> Function() run) async {
      try {
        await run();
      } catch (_) {
        failed = true;
      }
    }

    Future<String> key(String name) async =>
        catalogAccessKey(await storage.read(key: name) ?? '');
    void add(
      String source,
      Object? raw,
      int max, {
      int? count,
      bool critics = false,
      String? url,
      String? platform,
    }) {
      final value = externalScore(raw, max);
      if (value != null) {
        ratings.add(
          ExternalRating(
            source,
            value,
            max,
            count: count,
            critics: critics,
            url: url,
            platform: platform,
          ),
        );
      }
    }

    if (work.kind == MediaKind.film || work.kind == MediaKind.series) {
      final type = work.kind == MediaKind.film ? 'movie' : 'tv';
      final tmdb = id('tmdb:$type:');
      var imdb = id('imdb:');
      if (tmdb != null) {
        final url = 'https://www.themoviedb.org/$type/$tmdb/reviews';
        links.add(ExternalReviewLink('TMDB', 'Resenhas da comunidade', url));
        await attempt(() async {
          final access = await key('tmdb');
          if (access.isEmpty) return;
          final row =
              await catalog.get(
                    Uri.https('api.themoviedb.org', '/3/$type/$tmdb', {
                      'api_key': access,
                      'language': 'pt-BR',
                      'append_to_response': 'external_ids',
                    }),
                  )
                  as Map;
          add(
            'TMDB',
            row['vote_average'],
            10,
            count: (row['vote_count'] as num?)?.toInt(),
            url: url,
          );
          final candidate = (row['external_ids'] as Map?)?['imdb_id'];
          if (imdb == null &&
              candidate is String &&
              RegExp(r'^tt[0-9]+$').hasMatch(candidate)) {
            imdb = candidate;
          }
        });
        await attempt(() async {
          final access = await key('tmdb');
          if (access.isEmpty) return;
          final row =
              await catalog.get(
                    Uri.https('api.themoviedb.org', '/3/$type/$tmdb/reviews', {
                      'api_key': access,
                      'language': 'pt-BR',
                      'page': '1',
                    }),
                  )
                  as Map;
          for (final review
              in (row['results'] as List? ?? []).whereType<Map>().take(5)) {
            final url = externalSourceUrl(review['url'], {
              'www.themoviedb.org',
              'themoviedb.org',
            });
            if (url == null) continue;
            final author = review['author'];
            final score = externalScore(
              (review['author_details'] as Map?)?['rating'],
              10,
            );
            links.add(
              ExternalReviewLink(
                'TMDB',
                author is String && author.isNotEmpty
                    ? author
                    : 'Resenha de usuário',
                url,
                language: 'pt-BR (consulta)',
                individual: true,
                rating: score == null ? null : '$score/10',
              ),
            );
          }
        });
      }
      final imdbId = imdb;
      if (imdbId != null) {
        links.add(
          ExternalReviewLink(
            'IMDb',
            'Avaliações de usuários',
            'https://www.imdb.com/title/$imdbId/reviews/',
          ),
        );
        await attempt(() async {
          final access = await key('omdb');
          if (access.isEmpty) return;
          final row =
              await catalog.get(
                    Uri.https('www.omdbapi.com', '/', {
                      'apikey': access,
                      'i': imdbId,
                    }),
                  )
                  as Map;
          if (row['Response'] == 'False') return;
          ratings.addAll(omdbReviewRatings(row));
        });
      }
    } else if (work.kind == MediaKind.game) {
      final rawg = id('rawg:');
      final igdb = int.tryParse(id('igdb:') ?? '');
      final steam = id('steam:');
      if (steam != null) {
        links.add(
          ExternalReviewLink(
            'Steam',
            'Avaliações dos jogadores',
            'https://steamcommunity.com/app/$steam/reviews/',
          ),
        );
      }
      if (rawg != null) {
        await attempt(() async {
          final access = await key('rawg');
          if (access.isEmpty) return;
          final row =
              await catalog.get(
                    Uri.https('api.rawg.io', '/api/games/$rawg', {
                      'key': access,
                    }),
                  )
                  as Map;
          final slug = row['slug'];
          final url = slug is String && RegExp(r'^[a-z0-9-]+$').hasMatch(slug)
              ? 'https://rawg.io/games/$slug'
              : 'https://rawg.io/';
          final platformRatings = (row['metacritic_platforms'] as List? ?? [])
              .whereType<Map>();
          for (final item in platformRatings.take(10)) {
            final name = (item['platform'] as Map?)?['name'];
            if (name is! String || name.isEmpty) continue;
            add(
              'Metacritic via RAWG',
              item['metascore'],
              100,
              critics: true,
              platform: name,
              url: url,
            );
          }
          if (!ratings.any((rating) => rating.critics)) {
            add(
              'Metacritic via RAWG',
              row['metacritic'],
              100,
              critics: true,
              url: url,
            );
          }
          add(
            'RAWG · jogadores',
            row['rating'],
            5,
            count: (row['ratings_count'] as num?)?.toInt(),
            url: url,
          );
        });
      }
      if (igdb != null) {
        await attempt(() async {
          final row = await IgdbClient(
            client,
            await SharedPreferences.getInstance(),
          ).reviewScores(igdb);
          if (row != null) ratings.addAll(igdbReviewRatings(row));
        });
      }
    } else if (work.kind == MediaKind.anime) {
      final mal = id('mal:');
      final ani = id('anilist:');
      if (mal != null) {
        final url = 'https://myanimelist.net/anime/$mal/reviews';
        links.add(
          ExternalReviewLink('MyAnimeList', 'Resenhas de usuários', url),
        );
      }
      if (ani != null) {
        final url = 'https://anilist.co/anime/$ani';
        links.add(ExternalReviewLink('AniList', 'Avaliações de usuários', url));
        await attempt(() async {
          final response = await client
              .post(
                Uri.https('graphql.anilist.co', '/'),
                headers: {'Content-Type': 'application/json'},
                body: jsonEncode({
                  'query':
                      r'query($id:Int){Media(id:$id,type:ANIME){id averageScore}}',
                  'variables': {'id': int.parse(ani)},
                }),
              )
              .timeout(const Duration(seconds: 15));
          if (response.statusCode != 200) {
            throw const CatalogException('AniList indisponível.');
          }
          final row = (jsonDecode(response.body)['data'] as Map?)?['Media'];
          if (row is Map && row['id'] == int.parse(ani)) {
            add('AniList · usuários', row['averageScore'], 100, url: url);
          }
        });
      }
    }
    return ExternalReviewData(
      List.unmodifiable(ratings),
      List.unmodifiable(links),
      failed,
    );
  }
}

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:convert';

import 'cache_rules.dart' show isValidImdbId;
import 'catalog.dart';
import 'book_catalog.dart';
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

/// Require a unique title, matching release year and known platform when present.
/// Unknown or ambiguous titles are deliberately left without an OpenCritic match.
String _ocTitle(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9\u00c0-\u024f]+'), ' ')
    .trim();

bool openCriticMatch(MediaEntry work, Map row) {
  final name = row['name'];
  final year = int.tryParse(work.releaseYear);
  final date = row['firstReleaseDate'];
  if (name is! String ||
      _ocTitle(name) != _ocTitle(work.title) ||
      year == null ||
      date is! String ||
      DateTime.tryParse(date)?.year != year) {
    return false;
  }
  String platform(String value) {
    final p = _ocTitle(value);
    if (p == 'steam' || p == 'pc' || p == 'windows' || p == 'pc windows') {
      return 'pc';
    }
    if (p == 'ps5' || p == 'playstation 5') return 'ps5';
    if (p == 'ps4' || p == 'playstation 4') return 'ps4';
    if (p == 'xbox series x s' ||
        p == 'xbox series x' ||
        p == 'xbox series s') {
      return 'xbox series';
    }
    if (p == 'xbox one') return 'xbox one';
    if (p == 'nintendo switch' || p == 'switch') return 'switch';
    return '';
  }

  final known = work.platforms.map(platform).where((p) => p.isNotEmpty).toSet();
  final found = (row['platforms'] as List? ?? [])
      .whereType<String>()
      .map(platform)
      .where((p) => p.isNotEmpty)
      .toSet();
  return known.isEmpty || known.intersection(found).isNotEmpty;
}

String? _ocReviewUrl(Object? raw) {
  if (raw is! String) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      !RegExp(
        r'^[a-z0-9-]+(?:\.[a-z0-9-]+)+$',
        caseSensitive: false,
      ).hasMatch(uri.host) ||
      RegExp(r'^[0-9.]+$').hasMatch(uri.host) ||
      RegExp(
        r'\.(local|internal|test|localhost)$',
        caseSensitive: false,
      ).hasMatch(uri.host)) {
    return null;
  }
  return uri.toString();
}

class ExternalReviews {
  ExternalReviews(this.client, {this.storage = const FlutterSecureStorage()});
  final http.Client client;
  final FlutterSecureStorage storage;
  static final _cache = <String, (DateTime, ExternalReviewData)>{};
  static final _pending = <String, Future<ExternalReviewData>>{};

  Future<ExternalReviewData> read(MediaEntry work, {int episode = 0}) async {
    // A whole-work score is never a score for a particular episode.
    final book = work.kind == MediaKind.book ? publicBookIdentity(work) : null;
    if (episode != 0 ||
        work.isSoftware ||
        (work.kind == MediaKind.book
            ? book == null
            : catalogIdentifiers(work).isEmpty)) {
      return const ExternalReviewData([], [], false);
    }
    final ids = <String>{
      ...catalogIdentifiers(work),
      if (book?.openWork != null) 'openlibrary:${book!.openWork}',
      if (book?.googleVolume != null) 'google:${book!.googleVolume}',
    }.toList()..sort();
    final platforms = work.platforms.toList()..sort();
    final key =
        '${work.kind.index}:${ids.join(',')}:${work.kind == MediaKind.game ? "${work.title}:${work.releaseYear}:${platforms.join(',')}" : ""}';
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
          final row = await catalog.get(
            Uri.https('api.themoviedb.org', '/3/$type/$tmdb', {
              'api_key': access,
              'language': 'pt-BR',
              'append_to_response': 'external_ids',
            }),
          ) as Map;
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
          final row = await catalog.get(
            Uri.https('api.themoviedb.org', '/3/$type/$tmdb/reviews', {
              'api_key': access,
              'language': 'pt-BR',
              'page': '1',
            }),
          ) as Map;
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
      if (isValidImdbId(imdbId)) {
        final code = imdbId!.trim();
        links.add(
          ExternalReviewLink(
            'IMDb',
            'Avaliações de usuários',
            'https://www.imdb.com/title/$code/reviews/',
          ),
        );
        await attempt(() async {
          final access = await key('omdb');
          if (access.isEmpty) return;
          final row = await catalog.get(
            Uri.https('www.omdbapi.com', '/', {'apikey': access, 'i': code}),
          ) as Map;
          if (row['Response'] == 'False') return;
          ratings.addAll(omdbReviewRatings(row));
        });
      }
    } else if (work.kind == MediaKind.game) {
      if (sharedCatalogEnabled && int.tryParse(work.releaseYear) != null) {
        await attempt(() async {
          Future<dynamic> oc(String path, Map<String, String> params) async {
            final response = await requestSharedCatalog({
              'provider': 'opencritic',
              'path': path,
              'params': params,
            });
            if (response.statusCode != 200) {
              throw const CatalogException('OpenCritic indisponível.');
            }
            return jsonDecode(response.body);
          }

          final title = work.title.trim();
          if (title.length < 2 || title.length > 120) return;
          final candidates = await oc('/game/search', {'criteria': title});
          if (candidates is! List) return;
          final matching = candidates.whereType<Map>().where((row) {
            final name = row['name'];
            return name is String &&
                _ocTitle(name) == _ocTitle(title) &&
                row['id'] is int &&
                (row['id'] as int) > 0;
          }).toList();
          // Search results can be lightweight. Verify full metadata before
          // attributing any score. Never select the first ambiguous title.
          if (matching.length != 1) return;
          final gameId = matching.single['id'] as int;
          final detail = await oc('/game/$gameId', {});
          if (detail is! Map ||
              detail['id'] != gameId ||
              !openCriticMatch(work, detail)) {
            return;
          }
          final url = 'https://opencritic.com/game/$gameId';
          add(
            'OpenCritic',
            detail['topCriticScore'],
            100,
            critics: true,
            count: (detail['numReviews'] as num?)?.toInt(),
            url: url,
          );
          // One page, maximum five rendered reviews, never quote unlicensed text.
          final reviews = await oc('/review/game/$gameId', {});
          if (reviews is! List) return;
          final seen = <String>{};
          for (final review in reviews.whereType<Map>()) {
            final outlet = review['outlet'];
            final link = _ocReviewUrl(review['url']);
            if (outlet is! String ||
                outlet.isEmpty ||
                link == null ||
                !seen.add(link)) {
              continue;
            }
            final authors = (review['authors'] as List? ?? [])
                .whereType<String>()
                .join(', ');
            final lang = review['language'];
            final date = review['publishedDate'] is String
                ? DateTime.tryParse(review['publishedDate'] as String)
                : null;
            final metadata = [
              if (lang is String && lang.isNotEmpty) lang,
              if (date != null)
                '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}',
            ].join(' · ');
            // Review score formats vary; avoid assuming a denominator.
            links.add(
              ExternalReviewLink(
                'OpenCritic · $outlet',
                authors.isEmpty ? outlet : authors,
                link,
                language: metadata.isEmpty ? null : metadata,
                individual: true,
                critics: true,
              ),
            );
            if (seen.length >= 5) break;
          }
        });
      }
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
          final row = await catalog.get(
            Uri.https('api.rawg.io', '/api/games/$rawg', {'key': access}),
          ) as Map;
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
    } else if (work.kind == MediaKind.book) {
      final identity = publicBookIdentity(work);
      if (identity == null) return const ExternalReviewData([], [], false);
      final books = BookCatalog(client);
      Future<Map<String, dynamic>> publicBookData(Uri uri) async {
        final data = await books.publicRatingData(uri);
        if (data == null) throw const CatalogException('Fonte indisponível.');
        return data;
      }

      final openWork = identity.openWork;
      if (openWork != null) {
        final url = 'https://openlibrary.org$openWork';
        links.add(ExternalReviewLink('Open Library', 'Ver obra na fonte', url));
        await attempt(() async {
          final row = await publicBookData(
            Uri.https('openlibrary.org', '$openWork/ratings.json'),
          );
          final summary = row['summary'];
          if (summary is Map &&
              summary['count'] is int &&
              (summary['count'] as int) > 0 &&
              summary['average'] is num &&
              (summary['average'] as num) >= 1) {
            add(
              'Open Library · leitores da obra',
              summary['average'],
              5,
              count: summary['count'] as int,
              url: url,
            );
          }
        });
      }
      final google = identity.googleVolume;
      final isbn = identity.isbn;
      if (google != null || isbn != null) {
        await attempt(() async {
          Set<String> rowIsbns(Map info) => {
            for (final id
                in (info['industryIdentifiers'] is List
                    ? info['industryIdentifiers'] as List
                    : const []))
              if (id is Map &&
                  (id['type'] == 'ISBN_13' || id['type'] == 'ISBN_10') &&
                  id['identifier'] is String)
                BookCatalog.normalizedIsbn(id['identifier'] as String),
          }..remove('');
          bool matches(Map row) {
            final volume = row['id'];
            final info = row['volumeInfo'];
            return volume is String &&
                RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(volume) &&
                (google == null || volume == google) &&
                info is Map &&
                (isbn == null || rowIsbns(info).contains(isbn));
          }

          final raw = await publicBookData(
            google != null
                ? Uri.https('www.googleapis.com', '/books/v1/volumes/$google')
                : Uri.https('www.googleapis.com', '/books/v1/volumes', {
                    'q': 'isbn:$isbn',
                    'maxResults': '8',
                  }),
          );
          final rows = google != null
              ? [raw]
              : raw['items'] is List
              ? raw['items'] as List
              : const [];
          final candidates = <String, Map>{
            for (final row in rows)
              if (row is Map && matches(row)) row['id'] as String: row,
          };
          // No arbitrary volume selection or combining edition averages.
          if (candidates.length != 1 ||
              (google == null &&
                  (raw['totalItems'] is! int ||
                      (raw['totalItems'] as int) > rows.length))) {
            return;
          }
          final volume = candidates.keys.single;
          final info = candidates.values.single['volumeInfo'] as Map;
          final url = Uri.https('books.google.com', '/books', {
            'id': volume,
          }).toString();
          links.add(
            ExternalReviewLink('Google Books', 'Ver edição na fonte', url),
          );
          final count = info['ratingsCount'];
          final value = info['averageRating'];
          if (count is int && count > 0 && value is num && value >= 1) {
            add(
              'Google Books · leitores da edição',
              value,
              5,
              count: count,
              url: url,
            );
          }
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
                  'query': r'query($id:Int){Media(id:$id,type:ANIME){id averageScore}}',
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

import 'dart:convert';
import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';

class SocialReview {
  const SocialReview({
    required this.id,
    required this.author,
    required this.username,
    required this.name,
    required this.avatar,
    this.photoPng,
    this.rating,
    this.emotion,
    this.spoilerReported = false,
    required this.review,
  });
  final String id, author, username, name, review;
  final int avatar;
  final String? photoPng;
  final double? rating;
  final int? emotion;
  final bool spoilerReported;
}

class SocialReviewPageData {
  const SocialReviewPageData(
    this.average,
    this.count,
    this.reviews,
    this.more,
    this.nextCursor,
  );
  final double? average;
  final int count;
  final List<SocialReview> reviews;
  final bool more;
  final String? nextCursor;
}

class SocialReviews {
  SocialReviews(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));
  final MiauCloud cloud;
  final IntegrationHttp transport;
  static const pageSize = 20;

  Future<dynamic> _request(
    String path,
    String user, {
    Map<String, String>? query,
    Map<String, Object>? body,
  }) async {
    final headers = await cloud.headers(expectedUser: user);
    final uri = Uri.parse(
      '$cloudUrl/rest/v1/$path',
    ).replace(queryParameters: query);
    final response = body == null
        ? await transport.get(uri, headers: headers)
        : await transport.post(uri, headers: headers, body: jsonEncode(body));
    await cloud.requireAccount(expectedUser: user);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    return jsonDecode(response.body);
  }

  Future<SocialReviewPageData> read(
    MediaKind kind,
    String catalog,
    int episode, {
    required String expectedUser,
    String? after,
  }) async {
    final summary = await _request(
      'rpc/miauboxd_social_review_summary',
      expectedUser,
      body: {
        'work_kind': kind.index,
        'work_catalog': catalog,
        'episode_number': episode,
      },
    );
    if (summary is! List || summary.length != 1) {
      throw const FormatException('Média inválida.');
    }
    final raw = await _request(
      'miauboxd_social_reviews',
      expectedUser,
      query: {
        'select':
            'id,user_id,rating,review,emotion,spoiler_reported,work:miauboxd_social_works!inner(author:miauboxd_social_profiles!inner(username,display_name,avatar,photo_png))',
        'kind': 'eq.${kind.index}',
        'catalog_id': 'eq.$catalog',
        'episode': 'eq.$episode',
        'order': 'user_id.asc',
        'limit': '$pageSize',
        if (after != null) 'user_id': 'gt.$after',
      },
    );
    if (raw is! List || raw.length > pageSize) {
      throw const FormatException('Avaliações inválidas.');
    }
    final reviews = <SocialReview>[];
    for (final row in raw) {
      final user = row['user_id'] as String;
      final work = row['work'];
      final author = work is Map ? work['author'] : null;
      if (author is! Map ||
          author['username'] is! String ||
          author['display_name'] is! String ||
          author['avatar'] is! int) {
        continue;
      }
      reviews.add(
        SocialReview(
          id: row['id'] as String,
          author: user,
          username: author['username'] as String,
          name: author['display_name'] as String,
          avatar: author['avatar'] as int,
          photoPng: author['photo_png'] as String?,
          rating: row['rating'] == null ? null : (row['rating'] as num) / 2,
          review: row['review'] as String,
          emotion: row['emotion'] as int?,
          spoilerReported: row['spoiler_reported'] == true,
        ),
      );
    }
    final count = (summary.single['rating_count'] as num).toInt();
    return SocialReviewPageData(
      (summary.single['average_rating'] as num?)?.toDouble(),
      count,
      reviews,
      raw.length == pageSize,
      raw.isEmpty ? null : raw.last['user_id'] as String,
    );
  }
}

import 'dart:convert';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';

class CommunityPost {
  const CommunityPost({
    required this.id,
    required this.author,
    required this.username,
    required this.name,
    required this.avatar,
    required this.body,
    required this.createdAt,
    this.editedAt,
    this.spoilerReported = false,
    this.rating,
    this.emotion,
    this.evaluationAvailable = true,
  });

  final String id, author, username, name, body;
  final int avatar;
  final DateTime createdAt;
  final DateTime? editedAt;
  final bool spoilerReported;
  final double? rating;
  final int? emotion;
  final bool evaluationAvailable;

  CommunityPost withEvaluation({
    double? rating,
    int? emotion,
    bool available = true,
  }) => CommunityPost(
    id: id,
    author: author,
    username: username,
    name: name,
    avatar: avatar,
    body: body,
    createdAt: createdAt,
    editedAt: editedAt,
    spoilerReported: spoilerReported,
    rating: rating,
    emotion: emotion,
    evaluationAvailable: available,
  );

  factory CommunityPost.fromJson(Map<String, dynamic> row) {
    final profile = row['author'] as Map;
    return CommunityPost(
      id: row['id'] as String,
      author: row['author_id'] as String,
      username: profile['username'] as String,
      name: profile['display_name'] as String,
      avatar: profile['avatar'] as int,
      body: row['body'] as String,
      spoilerReported: row['spoiler_reported'] == true,
      createdAt: DateTime.parse(row['created_at'] as String),
      editedAt: row['edited_at'] == null
          ? null
          : DateTime.parse(row['edited_at'] as String),
    );
  }
}

class CommunityPostPage {
  const CommunityPostPage(this.posts, this.more);
  final List<CommunityPost> posts;
  final bool more;
}

class CommunityPosts {
  CommunityPosts(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));

  final MiauCloud cloud;
  final IntegrationHttp transport;
  static const pageSize = 20;
  static const _table = 'miauboxd_community_posts';
  static const _select =
      'id,author_id,body,created_at,edited_at,spoiler_reported,author:miauboxd_social_profiles!inner(username,display_name,avatar)';
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  Future<dynamic> _request(
    String table,
    String user, {
    required Map<String, String> query,
    Map<String, Object?>? body,
  }) async {
    final headers = await cloud.headers(expectedUser: user);
    final uri = Uri.parse(
      '$cloudUrl/rest/v1/$table',
    ).replace(queryParameters: query);
    final response = body == null
        ? await transport.get(uri, headers: headers)
        : await transport.post(uri, headers: headers, body: jsonEncode(body));
    await cloud.requireAccount(expectedUser: user);
    if (response.statusCode == 409 && body != null) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    return jsonDecode(response.body);
  }

  Map<String, String> _scope(MediaKind kind, String catalog, int episode) => {
    'kind': 'eq.${kind.index}',
    'catalog_id': 'eq.$catalog',
    'episode': 'eq.$episode',
  };

  /// Reuse the current RLS-filtered rating projection. Never copy private
  /// local notes or persist a second rating inside a publication.
  Future<List<CommunityPost>> _withEvaluations(
    List<CommunityPost> posts,
    MediaKind kind,
    String catalog,
    int episode,
    String user,
  ) async {
    if (posts.isEmpty) return posts;
    final authors = posts.map((post) => post.author).toSet();
    if (!authors.every(_uuid.hasMatch)) {
      throw const FormatException('Autor inválido.');
    }
    try {
      final rows = await _request(
        'miauboxd_social_reviews',
        user,
        query: {
          'select': 'user_id,rating,emotion',
          ..._scope(kind, catalog, episode),
          'user_id': 'in.(${authors.join(',')})',
          'limit': '${authors.length}',
        },
      );
      if (rows is! List || rows.length > authors.length) {
        throw const FormatException('Avaliações inválidas.');
      }
      final evaluations = <String, (double?, int?)>{};
      for (final row in rows) {
        final author = row['user_id'];
        if (author is! String ||
            !authors.contains(author) ||
            evaluations.containsKey(author)) {
          throw const FormatException('Avaliação inválida.');
        }
        final rating = row['rating'];
        final emotion = row['emotion'];
        evaluations[author] = (
          rating is int && rating >= 1 && rating <= 10 ? rating / 2 : null,
          emotion is int && emotion >= 0 && emotion < 6 ? emotion : null,
        );
      }
      return [
        for (final post in posts)
          post.withEvaluation(
            rating: evaluations[post.author]?.$1,
            emotion: evaluations[post.author]?.$2,
          ),
      ];
    } catch (_) {
      // Do not lose a confirmed publication if its optional metadata
      // is temporarily unavailable. Never reuse stale/private ratings.
      await cloud.requireAccount(expectedUser: user);
      return [
        for (final post in posts) post.withEvaluation(available: false),
      ];
    }
  }

  Future<CommunityPostPage> read(
    MediaKind kind,
    String catalog,
    int episode, {
    required String user,
    CommunityPost? after,
  }) async {
    if (after != null && !_uuid.hasMatch(after.id)) {
      throw const FormatException('Cursor inválido.');
    }
    final cursor = after?.createdAt.toUtc().toIso8601String();
    final rows = await _request(
      _table,
      user,
      query: {
        'select': _select,
        ..._scope(kind, catalog, episode),
        'order': 'created_at.desc,id.desc',
        'limit': '${pageSize + 1}',
        if (after != null)
          'or':
              '(created_at.lt.$cursor,and(created_at.eq.$cursor,id.lt.${after.id}))',
      },
    );
    if (rows is! List || rows.length > pageSize + 1) {
      throw const FormatException('Publicações inválidas.');
    }
    final posts = rows.take(pageSize).map(
      (row) => CommunityPost.fromJson(Map<String, dynamic>.from(row as Map)),
    ).toList();
    return CommunityPostPage(
      await _withEvaluations(posts, kind, catalog, episode, user),
      rows.length > pageSize,
    );
  }

  Future<void> reportSpoiler(
    String id, {
    required String user,
    bool legacyReview = false,
  }) async {
    if (!_uuid.hasMatch(id)) {
      throw const FormatException('Comentário inválido.');
    }
    await _request(
      'miauboxd_community_spoiler_flags',
      user,
      query: {'select': 'id'},
      body: {legacyReview ? 'review_id' : 'post_id': id},
    );
  }

  Future<CommunityPost> publish(
    MediaKind kind,
    String catalog,
    int episode,
    String id,
    String content, {
    required String user,
    required String preferredWorkKey,
  }) async {
    final body = content.trim();
    if (body.isEmpty || body.runes.length > 2000 || !_uuid.hasMatch(id)) {
      throw const CloudFailure(
        'Escreva uma publicação de até 2.000 caracteres.',
      );
    }
    final works = await _request(
      'miauboxd_social_works',
      user,
      query: {
        'select': 'work_key',
        'user_id': 'eq.$user',
        'kind': 'eq.${kind.index}',
        'catalog_id': 'eq.$catalog',
        'order': 'work_key.asc',
        'limit': '100',
      },
    );
    if (works is! List || works.isEmpty) {
      throw const CloudFailure(
        'Adicione a obra à sua biblioteca compartilhada e sincronize para postar.',
      );
    }
    final keys = works.map((row) => row['work_key'] as String).toList();
    final workKey = keys.contains(preferredWorkKey)
        ? preferredWorkKey
        : keys.first;
    final result = await _request(
      _table,
      user,
      query: {'select': _select},
      body: {
        'id': id,
        'work_key': workKey,
        'kind': kind.index,
        'catalog_id': catalog,
        'episode': episode,
        'body': body,
      },
    );
    // A lost response must not produce a duplicate on retry. Resolve the
    // existing ID without overwriting a publication with different content.
    final rows =
        result ??
        await _request(
          _table,
          user,
          query: {
            'select': _select,
            ..._scope(kind, catalog, episode),
            'id': 'eq.$id',
            'author_id': 'eq.$user',
            'limit': '1',
          },
        );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Não foi possível confirmar a publicação.');
    }
    final post = CommunityPost.fromJson(
      Map<String, dynamic>.from(rows.single as Map),
    );
    if (post.id != id || post.author != user || post.body != body) {
      throw const CloudFailure('Não foi possível confirmar a publicação.');
    }
    return (await _withEvaluations([post], kind, catalog, episode, user)).single;
  }
}

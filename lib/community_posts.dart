import 'dart:convert';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';

class CommunityReplyReaction {
  const CommunityReplyReaction(this.total, this.liked);
  final int total;
  final bool liked;
}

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
    this.photoPng,
    this.spoilerReported = false,
    this.isPrivate = false,
    this.isEpisodeComment = false,
    this.rating,
    this.emotion,
    this.evaluationAvailable = true,
  });

  final String id, author, username, name, body;
  final int avatar;
  final String? photoPng;
  final DateTime createdAt;
  final DateTime? editedAt;
  final bool spoilerReported, isPrivate, isEpisodeComment;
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
    photoPng: photoPng,
    body: body,
    createdAt: createdAt,
    editedAt: editedAt,
    spoilerReported: spoilerReported,
    isPrivate: isPrivate,
    isEpisodeComment: isEpisodeComment,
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
      photoPng: profile['photo_png'] as String?,
      body: row['body'] as String,
      spoilerReported: row['spoiler_reported'] == true,
      isPrivate: row['is_private'] == true,
      isEpisodeComment: row['is_episode_comment'] == true,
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
      'id,author_id,body,created_at,edited_at,spoiler_reported,is_private,is_episode_comment,author:miauboxd_social_profiles!miauboxd_community_posts_author_id_fkey!inner(username,display_name,avatar,photo_png)';
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  Future<dynamic> _request(
    String table,
    String user, {
    required Map<String, String> query,
    Map<String, Object?>? body,
    String? method,
  }) async {
    final headers = await cloud.headers(expectedUser: user);
    final uri = Uri.parse('$cloudUrl/rest/v1/$table')
        .replace(queryParameters: query);
    final response = await (switch (method) {
      'PATCH' => transport.patch(uri, headers: headers, body: jsonEncode(body)),
      'DELETE' => transport.delete(uri, headers: headers),
      _ =>
        body == null
            ? transport.get(uri, headers: headers)
            : transport.post(uri, headers: headers, body: jsonEncode(body)),
    });
    await cloud.requireAccount(expectedUser: user);
    if (response.statusCode == 409 && body != null) return null;
    if (response.statusCode == 300) {
      throw const CloudFailure(
        'O serviço de publicações retornou uma relação ambígua. Atualize o Miauboxd e tente novamente.',
      );
    }
    // Interpret only known PostgREST codes, never display raw server details.
    if (response.statusCode >= 400) {
      String? code;
      try {
        final error = jsonDecode(response.body);
        if (error is Map && error['code'] is String) {
          code = error['code'] as String;
        }
      } on FormatException {
        // An intermediary may respond with HTML or plain text.
      }
      if (code == 'PGRST200' ||
          code == 'PGRST202' ||
          code == 'PGRST204' ||
          code == 'PGRST205') {
        throw const CloudFailure(
          'O serviço de publicações ainda está sendo atualizado. Tente novamente mais tarde.',
        );
      }
      if (code == '42501' && table == _table && body != null) {
        throw const CloudFailure(
          'Não foi possível publicar. Confira se a obra está compartilhada e se as avaliações públicas estão habilitadas.',
        );
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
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
      return [for (final post in posts) post.withEvaluation(available: false)];
    }
  }

  Future<CommunityPost?> readById(String id, {required String user}) async {
    if (!_uuid.hasMatch(id)) return null;
    final rows = await _request(
      _table,
      user,
      query: {'id': 'eq.$id', 'select': _select, 'limit': '1'},
    );
    if (rows is! List || rows.length != 1) return null;
    return CommunityPost.fromJson(
      Map<String, dynamic>.from(rows.single as Map),
    );
  }

  Future<CommunityPostPage> read(
    MediaKind kind,
    String catalog,
    int episode, {
    required String user,
    CommunityPost? after,
    bool episodeComments = false,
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
        'is_episode_comment': 'eq.$episodeComments',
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
    final posts = rows
        .take(pageSize)
        .map(
          (row) =>
              CommunityPost.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    return CommunityPostPage(
      await _withEvaluations(posts, kind, catalog, episode, user),
      rows.length > pageSize,
    );
  }

  Future<CommunityPost> editPost(
    CommunityPost post,
    String text, {
    required String user,
    bool? isPrivate,
  }) async {
    final body = text.trim();
    if (body.isEmpty || body.runes.length > 2000 || post.author != user) {
      throw const CloudFailure('Publicação inválida.');
    }
    final rows = await _request(
      _table,
      user,
      method: 'PATCH',
      query: {
        'id': 'eq.${post.id}',
        'author_id': 'eq.$user',
        'select': _select,
      },
      body: {'body': body, 'is_private': ?isPrivate},
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Publicação indisponível.');
    }
    return CommunityPost.fromJson(Map<String, dynamic>.from(rows.single as Map))
        .withEvaluation(
          rating: post.rating,
          emotion: post.emotion,
          available: post.evaluationAvailable,
        );
  }

  Future<void> removePost(String id, {required String user}) async {
    final rows = await _request(
      _table,
      user,
      method: 'DELETE',
      query: {'id': 'eq.$id', 'author_id': 'eq.$user', 'select': 'id'},
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Publicação indisponível.');
    }
  }

  Future<Map<String, CommunityInteraction>> interactions(
    List<String> ids, {
    required String user,
  }) async {
    if (ids.isEmpty) return {};
    if (ids.length > 21 || !ids.every(_uuid.hasMatch)) {
      throw const FormatException('Publicações inválidas.');
    }
    final rows = await _request(
      'rpc/miauboxd_community_interaction_summary',
      user,
      query: {},
      body: {'targets': ids},
    );
    if (rows is! List || rows.length > ids.length) {
      throw const FormatException('Interações inválidas.');
    }
    return {
      for (final row in rows)
        if (ids.contains(row['post_id']))
          row['post_id'] as String: CommunityInteraction(
            (row['likes'] as num).toInt(),
            row['liked'] == true,
            (row['replies'] as num).toInt(),
          ),
    };
  }

  Future<void> setLike(
    String id, {
    required String user,
    required bool wanted,
  }) async {
    if (!_uuid.hasMatch(id)) {
      throw const FormatException('Publicação inválida.');
    }
    if (wanted) {
      await _request(
        'miauboxd_community_likes',
        user,
        query: {'select': 'post_id'},
        body: {'post_id': id},
      );
    } else {
      await _request(
        'miauboxd_community_likes',
        user,
        method: 'DELETE',
        query: {'post_id': 'eq.$id', 'actor_id': 'eq.$user'},
      );
    }
  }

  static const _replyTable = 'miauboxd_community_replies';
  static const _replySelect =
      'id,author_id,body,created_at,edited_at,author:miauboxd_social_profiles!miauboxd_community_replies_author_id_fkey!inner(username,display_name,avatar,photo_png)';

  Future<List<CommunityPost>> replies(
    String root, {
    required String user,
    CommunityPost? after,
  }) async {
    final cursor = after?.createdAt.toUtc().toIso8601String();
    final rows = await _request(
      _replyTable,
      user,
      query: {
        'select': _replySelect,
        'post_id': 'eq.$root',
        'order': 'created_at.asc,id.asc',
        'limit': '$pageSize',
        if (after != null)
          'or':
              '(created_at.gt.$cursor,and(created_at.eq.$cursor,id.gt.${after.id}))',
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Respostas inválidas.');
    }
    return rows
        .map(
          (row) =>
              CommunityPost.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
  }

  Future<Map<String, CommunityReplyReaction>> replyReactions(
    String root,
    List<String> ids, {
    required String user,
  }) async {
    if (ids.isEmpty) return {};
    if (ids.length > pageSize ||
        !_uuid.hasMatch(root) ||
        ids.any((id) => !_uuid.hasMatch(id))) {
      throw const FormatException('Respostas inválidas.');
    }
    final rows = await _request(
      'rpc/miauboxd_community_reply_reactions',
      user,
      query: {},
      body: {'root': root, 'targets': ids},
    );
    if (rows is! List || rows.length > ids.length) {
      throw const FormatException('Curtidas inválidas.');
    }
    return {
      for (final row in rows)
        if (ids.contains(row['target_id']))
          row['target_id'] as String: CommunityReplyReaction(
            (row['total'] as num).toInt(),
            row['liked'] == true,
          ),
    };
  }

  Future<CommunityReplyReaction> setReplyLike(
    String root,
    String id, {
    required String user,
    required bool wanted,
  }) async {
    if (!_uuid.hasMatch(root) || !_uuid.hasMatch(id)) {
      throw const FormatException('Resposta inválida.');
    }
    final rows = await _request(
      'rpc/miauboxd_community_set_reply_like',
      user,
      query: {},
      body: {'root': root, 'target': id, 'wanted': wanted},
    );
    if (rows is! List ||
        rows.length != 1 ||
        rows.single['target_id'] != id ||
        rows.single['liked'] != wanted) {
      throw const CloudFailure('Não foi possível confirmar a curtida.');
    }
    return CommunityReplyReaction(
      (rows.single['total'] as num).toInt(),
      wanted,
    );
  }

  Future<void> saveReply(
    String root,
    String id,
    String text, {
    required String user,
    bool editing = false,
  }) async {
    final body = text.trim();
    if (body.isEmpty || body.runes.length > 1000 || !_uuid.hasMatch(id)) {
      throw const CloudFailure('Escreva uma resposta de até 1.000 caracteres.');
    }
    final filter = {
      'id': 'eq.$id',
      'post_id': 'eq.$root',
      'author_id': 'eq.$user',
      'select': 'id,body',
    };
    final result = await _request(
      _replyTable,
      user,
      method: editing ? 'PATCH' : null,
      query: editing ? filter : {'select': 'id,body'},
      body: {
        if (!editing) ...{'id': id, 'post_id': root},
        'body': body,
      },
    );
    final rows = result ?? await _request(_replyTable, user, query: filter);
    if (rows is! List ||
        rows.length != 1 ||
        rows.single['id'] != id ||
        rows.single['body'] != body) {
      throw const CloudFailure('Não foi possível confirmar a resposta.');
    }
  }

  Future<void> removeReply(
    String root,
    String id, {
    required String user,
  }) async {
    final rows = await _request(
      _replyTable,
      user,
      method: 'DELETE',
      query: {
        'id': 'eq.$id',
        'post_id': 'eq.$root',
        'author_id': 'eq.$user',
        'select': 'id',
      },
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Resposta indisponível.');
    }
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
    bool isPrivate = false,
    bool episodeComment = false,
    Future<bool> Function(String user)? onMissingWork,
  }) async {
    final body = content.trim();
    if (episodeComment &&
        (episode <= 0 ||
            (kind != MediaKind.series && kind != MediaKind.anime) ||
            body.runes.length > 500)) {
      throw const CloudFailure(
        'Escreva um comentário de até 500 caracteres para este episódio.',
      );
    }
    if (body.isEmpty || body.runes.length > 2000 || !_uuid.hasMatch(id)) {
      throw const CloudFailure(
        'Escreva uma publicação de até 2.000 caracteres.',
      );
    }
    Future<dynamic> findWorks() => _request(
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
    var works = await findWorks();
    if (works is List && works.isEmpty && onMissingWork != null) {
      if (await onMissingWork(user)) {
        await cloud.requireAccount(expectedUser: user);
        works = await findWorks();
      }
    }
    if (works is! List || works.isEmpty) {
      throw const CloudFailure(
        'A obra ainda não está na biblioteca compartilhada. Confira Perfil > Ajustes > Privacidade social, use Sincronizar agora e tente novamente.',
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
        'is_private': isPrivate,
        'is_episode_comment': episodeComment,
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
    if (post.id != id ||
        post.author != user ||
        post.body != body ||
        post.isPrivate != isPrivate ||
        post.isEpisodeComment != episodeComment) {
      throw const CloudFailure('Não foi possível confirmar a publicação.');
    }
    return (await _withEvaluations(
      [post],
      kind,
      catalog,
      episode,
      user,
    )).single;
  }
}

/// A server-authorized reply preview, never persisted to disk.
class CommunityReplyPreview {
  const CommunityReplyPreview({
    required this.id,
    required this.author,
    required this.username,
    required this.name,
    required this.avatar,
    required this.body,
    this.recipientHandle,
    this.photoPng,
    this.likes = 0,
    this.liked = false,
  });
  final String id, author, username, name, body;
  final int avatar;
  final String? recipientHandle, photoPng;
  final int likes;
  final bool liked;

  CommunityReplyPreview withReaction(int total, bool wanted) =>
      CommunityReplyPreview(
        id: id,
        author: author,
        username: username,
        name: name,
        avatar: avatar,
        body: body,
        recipientHandle: recipientHandle,
        photoPng: photoPng,
        likes: total,
        liked: wanted,
      );

  factory CommunityReplyPreview.fromJson(Map row) {
    final author = row['author'] as Map;
    final recipient = row['recipient'];
    return CommunityReplyPreview(
      id: row['id'] as String,
      author: row['author_id'] as String,
      username: author['username'] as String,
      name: author['display_name'] as String,
      avatar: author['avatar'] as int,
      photoPng: author['photo_png'] as String?,
      likes: (row['likes'] as num?)?.toInt() ?? 0,
      liked: row['liked'] == true,
      body: row['body'] as String,
      recipientHandle: recipient is Map
          ? recipient['username'] as String?
          : null,
    );
  }
}

class CommunityInteraction {
  const CommunityInteraction(
    this.likes,
    this.liked,
    this.replies, {
    this.preview,
  });
  final int likes, replies;
  final bool liked;
  final CommunityReplyPreview? preview;
}

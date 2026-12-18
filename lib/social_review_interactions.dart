import 'dart:convert';
import 'dart:math';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'community_posts.dart' show CommunityInteraction, CommunityReplyPreview;
import 'integration_http.dart';

String newSocialReplyId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class ReviewReaction {
  const ReviewReaction(this.total, this.liked);
  final int total;
  final bool liked;
}

class ReviewReply {
  const ReviewReply({
    required this.id,
    required this.author,
    required this.username,
    required this.name,
    required this.avatar,
    required this.body,
    this.recipient,
    this.recipientHandle,
  });
  final String id, author, username, name, body;
  final String? recipient, recipientHandle;
  final int avatar;
}

class ReviewThreadPage {
  const ReviewThreadPage(
    this.replies,
    this.reactions,
    this.nextCursor,
    this.more,
  );
  final List<ReviewReply> replies;
  final Map<String, ReviewReaction> reactions;
  final String? nextCursor;
  final bool more;
}

class SocialReviewInteractions {
  SocialReviewInteractions(this.cloud, {this.activity = false})
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));
  final MiauCloud cloud;
  final bool activity;
  String get _rootTable =>
      activity ? 'miauboxd_social_activity' : 'miauboxd_social_reviews';
  String get _replyTable =>
      activity ? 'miauboxd_social_activity_replies' : 'miauboxd_social_replies';
  String get _rootColumn => activity ? 'activity_id' : 'review_id';
  String get _scope => activity ? 'activity' : 'review';
  final IntegrationHttp transport;
  static const pageSize = 20;
  bool _previewUnavailable = false;

  Future<dynamic> _request(
    String path,
    String user, {
    String method = 'GET',
    Map<String, String>? query,
    Map<String, Object?>? body,
    bool allowMissingRpc = false,
  }) async {
    final headers = await cloud.headers(expectedUser: user);
    final uri = Uri.parse(
      '$cloudUrl/rest/v1/$path',
    ).replace(queryParameters: query);
    final response = await (switch (method) {
      'POST' => transport.post(uri, headers: headers, body: jsonEncode(body)),
      'PATCH' => transport.patch(uri, headers: headers, body: jsonEncode(body)),
      'DELETE' => transport.delete(uri, headers: headers),
      _ => transport.get(uri, headers: headers),
    });
    await cloud.requireAccount(expectedUser: user);
    if (allowMissingRpc && response.statusCode == 404) return null;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }

  Future<Map<String, CommunityInteraction>> summaries(
    List<String> ids, {
    required String user,
    bool includePreview = false,
  }) async {
    if (ids.isEmpty) return {};
    if (activity || ids.length > 21) {
      throw const FormatException('Comentários inválidos.');
    }
    dynamic rows;
    if (includePreview && !_previewUnavailable) {
      rows = await _request(
        'rpc/miauboxd_social_review_interaction_summary_v2',
        user,
        method: 'POST',
        body: {'targets': ids},
        allowMissingRpc: true,
      );
      if (rows == null) _previewUnavailable = true;
    }
    rows ??= await _request(
      'rpc/miauboxd_social_review_interaction_summary',
      user,
      method: 'POST',
      body: {'targets': ids},
    );
    if (rows is! List || rows.length > ids.length) {
      throw const FormatException('Interações inválidas.');
    }
    return {
      for (final row in rows)
        if (ids.contains(row['review_id']))
          row['review_id'] as String: CommunityInteraction(
            (row['likes'] as num).toInt(),
            row['liked'] == true,
            (row['replies'] as num).toInt(),
            preview: row['preview'] is Map
                ? CommunityReplyPreview.fromJson(row['preview'] as Map)
                : null,
          ),
    };
  }

  /// Newest first, bounded pages, authorized again by RLS on each request.
  Future<List<CommunityReplyPreview>> inlineReplies(
    String root, {
    required String user,
    int offset = 0,
  }) async {
    if (offset < 0 || offset > 1000) {
      throw const FormatException('Página inválida.');
    }
    final rows = await _request(
      _replyTable,
      user,
      query: {
        'select':
            'id,author_id,reply_to,body,author:miauboxd_social_profiles!${_replyTable}_author_id_fkey(username,display_name,avatar,photo_png),recipient:miauboxd_social_profiles!${_replyTable}_reply_to_fkey(username)',
        _rootColumn: 'eq.$root',
        'order': 'created_at.desc,id.desc',
        'offset': '$offset',
        'limit': '$pageSize',
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Respostas inválidas.');
    }
    final replies = rows
        .whereType<Map>()
        .where((row) => row['author'] is Map)
        .map(CommunityReplyPreview.fromJson)
        .toList();
    final reactions = await replyReactions(
      root,
      replies.map((row) => row.id).toList(),
      user: user,
    );
    return [
      for (final row in replies)
        row.withReaction(
          reactions[row.id]?.total ?? 0,
          reactions[row.id]?.liked ?? false,
        ),
    ];
  }

  Future<Map<String, ReviewReaction>> replyReactions(
    String root,
    List<String> ids, {
    required String user,
  }) async {
    if (ids.isEmpty) return {};
    if (ids.length > pageSize) {
      throw const FormatException('Curtidas inválidas.');
    }
    final rows = await _request(
      'rpc/miauboxd_social_${_scope}_reactions',
      user,
      method: 'POST',
      body: {'root': root, 'targets': ids},
    );
    if (rows is! List || rows.length > ids.length) {
      throw const FormatException('Curtidas inválidas.');
    }
    return {
      for (final row in rows)
        if (ids.contains(row['target_id']))
          row['target_id'] as String: ReviewReaction(
            (row['total'] as num).toInt(),
            row['liked'] == true,
          ),
    };
  }

  Future<ReviewReaction> setReplyLike(
    String root,
    String id, {
    required String user,
    required bool wanted,
  }) async {
    if (root == id) throw const FormatException('Resposta inválida.');
    await like(root, id, user: user, wanted: wanted);
    final visible = await _request(
      _replyTable,
      user,
      query: {
        'select': 'id',
        _rootColumn: 'eq.$root',
        'id': 'eq.$id',
        'limit': '1',
      },
    );
    if (visible is! List || visible.length != 1 || visible.single['id'] != id) {
      throw const CloudFailure('Resposta indisponível.');
    }
    final result =
        (await replyReactions(root, [id], user: user))[id] ??
        const ReviewReaction(0, false);
    if (result.liked != wanted) {
      throw const CloudFailure('Não foi possível confirmar a curtida.');
    }
    return result;
  }

  Future<void> sendConfirmed(
    String root,
    String id,
    String recipient,
    String text, {
    required String user,
  }) async {
    await send(root, id, recipient, text, user: user);
    final rows = await _request(
      _replyTable,
      user,
      query: {
        'select': 'id,body',
        'id': 'eq.$id',
        _rootColumn: 'eq.$root',
        'author_id': 'eq.$user',
        'limit': '1',
      },
    );
    if (rows is! List ||
        rows.length != 1 ||
        rows.single['id'] != id ||
        rows.single['body'] != text.trim()) {
      throw const CloudFailure('Não foi possível confirmar a resposta.');
    }
  }

  Future<ReviewThreadPage> read(
    String root, {
    required String user,
    String? after,
    String? only,
  }) async {
    final visible = await _request(
      _rootTable,
      user,
      query: {'select': 'id', 'id': 'eq.$root', 'limit': '1'},
    );
    if (visible is! List || visible.length != 1) {
      throw const CloudFailure('Comentário indisponível.');
    }
    final raw = await _request(
      _replyTable,
      user,
      query: {
        'select':
            'id,author_id,reply_to,body,author:miauboxd_social_profiles!${_replyTable}_author_id_fkey(username,display_name,avatar,photo_png),recipient:miauboxd_social_profiles!${_replyTable}_reply_to_fkey(username)',
        _rootColumn: 'eq.$root',
        'order': 'id.asc',
        'limit': '$pageSize',
        if (only != null)
          'id': 'eq.$only'
        else if (after != null)
          'id': 'gt.$after',
      },
    );
    if (raw is! List || raw.length > pageSize) {
      throw const FormatException('Respostas inválidas.');
    }
    final replies = <ReviewReply>[];
    for (final row in raw) {
      final author = row['author'];
      if (author is! Map) continue;
      final recipient = row['recipient'];
      replies.add(
        ReviewReply(
          id: row['id'] as String,
          author: row['author_id'] as String,
          username: author['username'] as String,
          name: author['display_name'] as String,
          avatar: author['avatar'] as int,
          body: row['body'] as String,
          recipient: row['reply_to'] as String?,
          recipientHandle: recipient is Map
              ? recipient['username'] as String?
              : null,
        ),
      );
    }
    final reactions = await _request(
      'rpc/miauboxd_social_${_scope}_reactions',
      user,
      method: 'POST',
      body: {
        'root': root,
        'targets': [root, ...replies.map((r) => r.id)],
      },
    );
    if (reactions is! List || reactions.length > pageSize + 1) {
      throw const FormatException('Curtidas inválidas.');
    }
    return ReviewThreadPage(
      replies,
      {
        for (final row in reactions)
          row['target_id'] as String: ReviewReaction(
            (row['total'] as num).toInt(),
            row['liked'] as bool,
          ),
      },
      raw.isEmpty ? null : raw.last['id'] as String,
      raw.length == pageSize,
    );
  }

  Future<void> like(
    String root,
    String target, {
    required String user,
    required bool wanted,
  }) async {
    await _request(
      'rpc/miauboxd_social_set_${_scope}_like',
      user,
      method: 'POST',
      body: {
        'root': root,
        'target': target,
        'reply': root == target ? null : target,
        'wanted': wanted,
      },
    );
  }

  Future<void> send(
    String root,
    String id,
    String recipient,
    String text, {
    required String user,
  }) async {
    final body = text.trim();
    if (body.isEmpty || body.runes.length > 1000) {
      throw const CloudFailure('Escreva uma resposta de até 1.000 caracteres.');
    }
    await _request(
      'rpc/miauboxd_social_send_${_scope}_reply',
      user,
      method: 'POST',
      body: {
        'root': root,
        'reply_id': id,
        'recipient': recipient,
        'content': body,
      },
    );
  }

  Future<void> edit(
    String root,
    String id,
    String text, {
    required String user,
  }) async {
    final body = text.trim();
    if (body.isEmpty || body.runes.length > 1000) {
      throw const CloudFailure('Escreva uma resposta de até 1.000 caracteres.');
    }
    final rows = await _request(
      _replyTable,
      user,
      method: 'PATCH',
      query: {'id': 'eq.$id', _rootColumn: 'eq.$root', 'author_id': 'eq.$user'},
      body: {'body': body},
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Resposta indisponível.');
    }
  }

  Future<void> remove(String root, String id, {required String user}) async {
    await _request(
      _replyTable,
      user,
      method: 'DELETE',
      query: {'id': 'eq.$id', _rootColumn: 'eq.$root', 'author_id': 'eq.$user'},
    );
  }
}

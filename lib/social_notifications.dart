import 'dart:convert';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'social_connections.dart';

enum FriendshipState { none, sent, received, friends }

enum FriendshipAction { request, cancel, accept, decline, remove }

typedef FriendshipRelation = (FriendshipState state, String? requestId);

class FriendRequestNotice {
  const FriendRequestNotice(this.id, this.sender, this.name, this.at);

  final String id, sender, name;
  final DateTime at;

  factory FriendRequestNotice.fromJson(Map row) => FriendRequestNotice(
    row['request_id'] as String,
    row['sender_id'] as String,
    row['display_name'] as String,
    DateTime.parse(row['requested_at'] as String),
  );
}

class SocialNotice {
  const SocialNotice({
    required this.id,
    required this.actor,
    required this.username,
    required this.avatar,
    this.photoPng,
    required this.kind,
    required this.seen,
    required this.at,
    this.review,
    this.activity,
    this.reply,
    this.post,
  });
  final String id, actor, username;
  final int avatar, kind;
  final String? photoPng;
  final bool seen;
  final DateTime at;
  final String? review, activity, reply, post;
  factory SocialNotice.fromJson(Map row) {
    final author = row['sender'] as Map;
    return SocialNotice(
      id: row['id'] as String,
      actor: row['actor'] as String,
      username: author['username'] as String,
      avatar: author['avatar'] as int,
      photoPng: author['photo_png'] as String?,
      kind: row['kind'] as int,
      seen: row['seen'] as bool,
      at: DateTime.parse(row['created_at'] as String),
      review: row['review_id'] as String?,
      activity: row['activity_id'] as String?,
      reply:
          (row['review_reply'] ?? row['activity_reply'] ?? row['post_reply'])
              as String?,
      post: row['post_id'] as String?,
    );
  }
  SocialNotice asSeen() => seen
      ? this
      : SocialNotice(
          id: id,
          actor: actor,
          username: username,
          avatar: avatar,
          photoPng: photoPng,
          kind: kind,
          seen: true,
          at: at,
          review: review,
          activity: activity,
          reply: reply,
          post: post,
        );

  String get label => switch (kind) {
    0 => 'solicitou seguir você',
    1 => 'começou a seguir você',
    2 => 'aceitou sua solicitação',
    3 => 'curtiu sua publicação ou resposta',
    4 => 'respondeu a você',
    5 => 'mencionou você',
    _ => 'interagiu com você',
  };
}

class SocialNoticeTarget {
  const SocialNoticeTarget(
    this.root,
    this.author,
    this.handle,
    this.activity,
    this.focus,
    this.contextLabel,
  );
  final String root, author, handle;
  final bool activity;
  final String? focus, contextLabel;
}

class WeeklyDigestNotice {
  const WeeklyDigestNotice(this.id, this.at, this.seen);
  final String id;
  final DateTime at;
  final bool seen;

  factory WeeklyDigestNotice.fromJson(Map row) => WeeklyDigestNotice(
    row['id'] as String,
    DateTime.parse(row['at'] as String),
    row['seen'] == true,
  );
}

class SocialInboxStatus {
  const SocialInboxStatus({
    required this.socialEnabled,
    required this.unread,
    this.weeklyEnabled,
    this.digest,
  });
  final bool socialEnabled, unread;
  final bool? weeklyEnabled;
  final WeeklyDigestNotice? digest;
}

class SocialNotifications {
  SocialNotifications(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));
  final MiauCloud cloud;
  final IntegrationHttp transport;
  static const pageSize = 20;
  static const table = 'miauboxd_social_notifications';

  Future<dynamic> _request(
    String path,
    String user, {
    String method = 'GET',
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    final headers = await cloud.headers(expectedUser: user);
    final uri = Uri.parse(
      '$cloudUrl/rest/v1/$path',
    ).replace(queryParameters: query);
    final response = await (switch (method) {
      'POST' => transport.post(uri, headers: headers, body: jsonEncode(body)),
      'PATCH' => transport.patch(uri, headers: headers, body: jsonEncode(body)),
      _ => transport.get(uri, headers: headers),
    });
    await cloud.requireAccount(expectedUser: user);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
        code: '${response.statusCode}',
      );
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }

  // Null means the rollout migration is not installed; an empty row is not
  // the same thing and must not fall back to legacy follows.
  Future<FriendshipRelation?> friendship(String user, String other) async {
    try {
      final rows = await _request(
        'rpc/miauboxd_friendship_status',
        user,
        method: 'POST',
        body: {'p_other': other},
      );
      if (rows is List && rows.isEmpty) return (FriendshipState.none, null);
      if (rows is List && rows.length == 1 && rows.single is Map) {
        final row = rows.single as Map;
        final requestId = row['request_id'];
        final state = switch (row['relationship']) {
          'sent' => FriendshipState.sent,
          'received' => FriendshipState.received,
          'friends' => FriendshipState.friends,
          _ => null,
        };
        if (requestId is String && requestId.isNotEmpty && state != null) {
          return (state, requestId);
        }
      }
      throw const CloudFailure('Amizade indisponível.');
    } on CloudFailure catch (error) {
      if (error.code != '404') rethrow;
      return null;
    }
  }

  Future<void> changeFriendship(
    String user,
    String other,
    FriendshipAction action,
    String? requestId,
  ) async {
    if (action != FriendshipAction.request &&
        (requestId == null || requestId.isEmpty)) {
      throw const CloudFailure('Atualize o pedido de amizade.');
    }
    final result = await _request(
      'rpc/miauboxd_friendship_change',
      user,
      method: 'POST',
      body: {'p_other': other, 'p_action': action.name, 'p_request': requestId},
    );
    if (result == 'rate_limited') {
      throw const CloudFailure('Muitos pedidos. Aguarde alguns minutos.');
    }
    final valid = switch (action) {
      FriendshipAction.request =>
        result == 'sent' || result == 'received' || result == 'friends',
      FriendshipAction.accept => result == 'friends',
      _ => result == 'none',
    };
    // A stale response means another client changed the pair. Always reload.
    if (!valid && result != 'stale') {
      throw const CloudFailure('Não foi possível alterar a amizade.');
    }
    SocialConnections.revision++;
  }

  static const friendPageSize = 50;

  Future<List<SocialPerson>> friends(String user, {int offset = 0}) async {
    final data = await _request(
      'rpc/miauboxd_my_friends',
      user,
      method: 'POST',
      body: {'p_offset': offset},
    );
    if (data is! List) throw const CloudFailure('Amigos indisponíveis.');
    return [
      for (final row in data)
        SocialPerson(
          id: row['friend_id'] as String,
          username: row['username'] as String,
          name: row['display_name'] as String,
          accepted: true,
          friendshipRequestId: row['request_id'] as String?,
        ),
    ];
  }

  static const friendRequestPageSize = 50;

  Future<List<FriendRequestNotice>> friendRequests(
    String user, {
    int offset = 0,
  }) async {
    try {
      final data = await _request(
        'rpc/miauboxd_friendship_inbox',
        user,
        method: 'POST',
        body: {'p_offset': offset},
      );
      if (data is! List) throw const CloudFailure('Pedidos indisponíveis.');
      return [for (final row in data) FriendRequestNotice.fromJson(row as Map)];
    } on CloudFailure catch (error) {
      if (error.code != '404') rethrow;
      return const [];
    }
  }

  /// The Android bridge passes a local one-use ticket, never an actor ID.
  /// Look up the current request with the signed-in account's RLS before acting.
  Future<void> resolvePushFriendRequest(
    String user,
    String requestId, {
    required bool accept,
  }) async {
    if (!RegExp(r'^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}
    String user,
    FriendRequestNotice request, {
    required bool accept,
  }) => changeFriendship(
    user,
    request.sender,
    accept ? FriendshipAction.accept : FriendshipAction.decline,
    request.id,
  );

  Future<SocialInboxStatus> inboxStatus(String user) async {
    try {
      final row = await _request(
        'rpc/miauboxd_inbox_status',
        user,
        method: 'POST',
        body: {'p_offset': DateTime.now().timeZoneOffset.inMinutes},
      );
      if (row is! Map) throw const CloudFailure('Perfil indisponível.');
      return SocialInboxStatus(
        socialEnabled: row['social_enabled'] == true,
        unread: row['unread'] == true,
        weeklyEnabled: row['weekly_enabled'] == true,
        digest: row['digest'] is Map
            ? WeeklyDigestNotice.fromJson(row['digest'] as Map)
            : null,
      );
    } on CloudFailure catch (error) {
      if (error.code != '404') rethrow;
      // Existing installations remain usable during the staged DB deployment.
      return SocialInboxStatus(
        socialEnabled: await enabled(user),
        unread: await unread(user),
      );
    }
  }

  Future<void> setWeekly(String user, bool value) async {
    await _request(
      'rpc/miauboxd_weekly_digest_preference',
      user,
      method: 'POST',
      body: {
        'p_enabled': value,
        'p_offset': DateTime.now().timeZoneOffset.inMinutes,
      },
    );
  }

  Future<void> markDigest(String user, {String? id}) async {
    await _request(
      'rpc/miauboxd_weekly_digest_read',
      user,
      method: 'POST',
      body: {'p_id': id},
    );
  }

  Future<bool> enabled(String user) async {
    final rows = await _request(
      'miauboxd_social_profiles',
      user,
      query: {'select': 'notify_social', 'user_id': 'eq.$user', 'limit': '1'},
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Perfil indisponível.');
    }
    return rows.single['notify_social'] as bool;
  }

  Future<void> setEnabled(String user, bool value) async {
    final rows = await _request(
      'miauboxd_social_profiles',
      user,
      method: 'PATCH',
      query: {'user_id': 'eq.$user'},
      body: {'notify_social': value},
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Perfil indisponível.');
    }
  }

  Future<bool> unread(String user) async {
    final rows = await _request(
      table,
      user,
      query: {
        'select': 'id',
        'recipient': 'eq.$user',
        'seen': 'eq.false',
        'limit': '1',
      },
    );
    return rows is List && rows.isNotEmpty;
  }

  Future<List<SocialNotice>> list(String user, {int offset = 0}) async {
    final rows = await _request(
      table,
      user,
      query: {
        'select':
            'id,actor,kind,seen,created_at,review_id,activity_id,review_reply,activity_reply,post_id,post_reply,sender:miauboxd_social_profiles!miauboxd_social_notifications_actor_fkey(username,avatar,photo_png)',
        'recipient': 'eq.$user',
        'order': 'created_at.desc,id.desc',
        'limit': '$pageSize',
        'offset': '$offset',
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Notificações inválidas.');
    }
    return rows.map((row) => SocialNotice.fromJson(row as Map)).toList();
  }

  Future<void> mark(String user, String id) async {
    await _request(
      table,
      user,
      method: 'PATCH',
      query: {'id': 'eq.$id', 'recipient': 'eq.$user'},
      body: {'seen': true},
    );
  }

  Future<void> markAll(String user) async {
    await _request(
      'rpc/miauboxd_social_mark_notices_read',
      user,
      method: 'POST',
      body: {},
    );
  }

  Future<bool> visible(String user, SocialNotice notice) async {
    final rows = await _request(
      table,
      user,
      query: {
        'select': 'id',
        'recipient': 'eq.$user',
        'id': 'eq.${notice.id}',
        'limit': '1',
      },
    );
    return rows is List && rows.length == 1;
  }

  Future<SocialNoticeTarget?> target(String user, SocialNotice notice) async {
    final visible = await _request(
      table,
      user,
      query: {
        'select': 'id',
        'recipient': 'eq.$user',
        'id': 'eq.${notice.id}',
        'limit': '1',
      },
    );
    if (visible is! List || visible.length != 1) return null;
    final root = notice.review ?? notice.activity;
    if (root == null) return null;
    final isActivity = notice.activity != null;
    final rows = await _request(
      isActivity ? 'miauboxd_social_activity' : 'miauboxd_social_reviews',
      user,
      query: {
        'select': 'user_id,episode,work:miauboxd_social_works(title)',
        'id': 'eq.$root',
        'limit': '1',
      },
    );
    if (rows is! List || rows.length != 1) return null;
    final author = rows.single['user_id'] as String;
    final people = await _request(
      'miauboxd_social_profiles',
      user,
      query: {'select': 'username', 'user_id': 'eq.$author', 'limit': '1'},
    );
    if (people is! List || people.length != 1) return null;
    return SocialNoticeTarget(
      root,
      author,
      people.single['username'] as String,
      isActivity,
      notice.reply,
      _contextLabel(rows.single as Map),
    );
  }

  String? _contextLabel(Map row) {
    final work = row['work'];
    final title = work is Map ? work['title'] as String? : null;
    final episode = row['episode'] as int?;
    if (title == null) return null;
    return episode != null && episode > 0
        ? '$title · episódio $episode'
        : title;
  }
}
)
        .hasMatch(requestId)) return;
    final rows = await _request(
      'miauboxd_friendships',
      user,
      query: {
        'select': 'requested_by',
        'request_id': 'eq.$requestId',
        'accepted_at': 'is.null',
        'limit': '1',
      },
    );
    if (rows is! List || rows.length != 1 || rows.single is! Map) return;
    final actor = (rows.single as Map)['requested_by'];
    if (actor is! String || actor.isEmpty || actor == user) return;
    await changeFriendship(user, actor,
        accept ? FriendshipAction.accept : FriendshipAction.decline, requestId);
  }

  Future<void> resolveFriendRequest(
    String user,
    FriendRequestNotice request, {
    required bool accept,
  }) => changeFriendship(
    user,
    request.sender,
    accept ? FriendshipAction.accept : FriendshipAction.decline,
    request.id,
  );

  Future<SocialInboxStatus> inboxStatus(String user) async {
    try {
      final row = await _request(
        'rpc/miauboxd_inbox_status',
        user,
        method: 'POST',
        body: {'p_offset': DateTime.now().timeZoneOffset.inMinutes},
      );
      if (row is! Map) throw const CloudFailure('Perfil indisponível.');
      return SocialInboxStatus(
        socialEnabled: row['social_enabled'] == true,
        unread: row['unread'] == true,
        weeklyEnabled: row['weekly_enabled'] == true,
        digest: row['digest'] is Map
            ? WeeklyDigestNotice.fromJson(row['digest'] as Map)
            : null,
      );
    } on CloudFailure catch (error) {
      if (error.code != '404') rethrow;
      // Existing installations remain usable during the staged DB deployment.
      return SocialInboxStatus(
        socialEnabled: await enabled(user),
        unread: await unread(user),
      );
    }
  }

  Future<void> setWeekly(String user, bool value) async {
    await _request(
      'rpc/miauboxd_weekly_digest_preference',
      user,
      method: 'POST',
      body: {
        'p_enabled': value,
        'p_offset': DateTime.now().timeZoneOffset.inMinutes,
      },
    );
  }

  Future<void> markDigest(String user, {String? id}) async {
    await _request(
      'rpc/miauboxd_weekly_digest_read',
      user,
      method: 'POST',
      body: {'p_id': id},
    );
  }

  Future<bool> enabled(String user) async {
    final rows = await _request(
      'miauboxd_social_profiles',
      user,
      query: {'select': 'notify_social', 'user_id': 'eq.$user', 'limit': '1'},
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Perfil indisponível.');
    }
    return rows.single['notify_social'] as bool;
  }

  Future<void> setEnabled(String user, bool value) async {
    final rows = await _request(
      'miauboxd_social_profiles',
      user,
      method: 'PATCH',
      query: {'user_id': 'eq.$user'},
      body: {'notify_social': value},
    );
    if (rows is! List || rows.length != 1) {
      throw const CloudFailure('Perfil indisponível.');
    }
  }

  Future<bool> unread(String user) async {
    final rows = await _request(
      table,
      user,
      query: {
        'select': 'id',
        'recipient': 'eq.$user',
        'seen': 'eq.false',
        'limit': '1',
      },
    );
    return rows is List && rows.isNotEmpty;
  }

  Future<List<SocialNotice>> list(String user, {int offset = 0}) async {
    final rows = await _request(
      table,
      user,
      query: {
        'select':
            'id,actor,kind,seen,created_at,review_id,activity_id,review_reply,activity_reply,post_id,post_reply,sender:miauboxd_social_profiles!miauboxd_social_notifications_actor_fkey(username,avatar,photo_png)',
        'recipient': 'eq.$user',
        'order': 'created_at.desc,id.desc',
        'limit': '$pageSize',
        'offset': '$offset',
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Notificações inválidas.');
    }
    return rows.map((row) => SocialNotice.fromJson(row as Map)).toList();
  }

  Future<void> mark(String user, String id) async {
    await _request(
      table,
      user,
      method: 'PATCH',
      query: {'id': 'eq.$id', 'recipient': 'eq.$user'},
      body: {'seen': true},
    );
  }

  Future<void> markAll(String user) async {
    await _request(
      'rpc/miauboxd_social_mark_notices_read',
      user,
      method: 'POST',
      body: {},
    );
  }

  Future<bool> visible(String user, SocialNotice notice) async {
    final rows = await _request(
      table,
      user,
      query: {
        'select': 'id',
        'recipient': 'eq.$user',
        'id': 'eq.${notice.id}',
        'limit': '1',
      },
    );
    return rows is List && rows.length == 1;
  }

  Future<SocialNoticeTarget?> target(String user, SocialNotice notice) async {
    final visible = await _request(
      table,
      user,
      query: {
        'select': 'id',
        'recipient': 'eq.$user',
        'id': 'eq.${notice.id}',
        'limit': '1',
      },
    );
    if (visible is! List || visible.length != 1) return null;
    final root = notice.review ?? notice.activity;
    if (root == null) return null;
    final isActivity = notice.activity != null;
    final rows = await _request(
      isActivity ? 'miauboxd_social_activity' : 'miauboxd_social_reviews',
      user,
      query: {
        'select': 'user_id,episode,work:miauboxd_social_works(title,kind)',
        'id': 'eq.$root',
        'limit': '1',
      },
    );
    if (rows is! List || rows.length != 1) return null;
    final author = rows.single['user_id'] as String;
    final people = await _request(
      'miauboxd_social_profiles',
      user,
      query: {'select': 'username', 'user_id': 'eq.$author', 'limit': '1'},
    );
    if (people is! List || people.length != 1) return null;
    return SocialNoticeTarget(
      root,
      author,
      people.single['username'] as String,
      isActivity,
      notice.reply,
      _contextLabel(rows.single as Map),
    );
  }

  String? _contextLabel(Map row) {
    final work = row['work'];
    final title = work is Map ? work['title'] as String? : null;
    final episode = row['episode'] as int?;
    if (title == null) return null;
    return episode != null && episode > 0 && work is Map && work['kind'] != 4
        ? '$title · episódio $episode'
        : title;
  }
}

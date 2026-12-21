import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'social_profile_photo.dart';

enum SocialConnectionList {
  following,
  followers,
  requests,
  sentRequests,
  blocked,
}

class SocialPerson {
  const SocialPerson({
    required this.id,
    required this.username,
    required this.name,
    this.avatar = 0,
    this.photoPng,
    this.biography = '',
    this.isPrivate = true,
    this.shareLibrary,
    this.accepted = false,
    this.friendshipRequestId,
  });

  factory SocialPerson.fromJson(Map row, {bool accepted = false}) {
    if (row['user_id'] is! String ||
        row['username'] is! String ||
        row['display_name'] is! String ||
        row['avatar'] is! int ||
        row['biography'] is! String ||
        row['is_private'] is! bool) {
      throw const FormatException('Perfil inválido.');
    }
    return SocialPerson(
      id: row['user_id'] as String,
      username: row['username'] as String,
      name: row['display_name'] as String,
      avatar: row['avatar'] as int,
      photoPng:
          row['photo_png'] is String &&
              decodeProfilePhoto(row['photo_png'] as String) != null
          ? row['photo_png'] as String
          : null,
      biography: row['biography'] as String,
      isPrivate: row['is_private'] as bool,
      shareLibrary: row['share_library'] as bool?,
      accepted: accepted,
    );
  }

  final String id;
  final String username;
  final String name;
  final int avatar;
  final String? photoPng;
  final String biography;
  final bool isPrivate;
  final bool? shareLibrary;
  final bool accepted;
  final String? friendshipRequestId;
}

class SocialConnections {
  SocialConnections(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));

  static const pageSize = 20;
  // A revision signal only; no personal data is stored globally.
  static int revision = 0;
  static const _fields =
      'user_id,username,display_name,avatar,biography,is_private,photo_png';
  final MiauCloud cloud;
  final IntegrationHttp transport;

  Uri _uri(String table, [Map<String, String>? query]) =>
      Uri.parse('$cloudUrl/rest/v1/miauboxd_social_$table')
          .replace(queryParameters: query);

  Future<List<dynamic>> _rows(
    http.Response response,
    String expectedUser,
  ) async {
    await cloud.requireAccount(expectedUser: expectedUser);
    if (response.statusCode == 409) {
      throw const CloudFailure('Esta relação já existe.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    if (response.body.isEmpty) return [];
    final data = jsonDecode(response.body);
    if (data is! List || data.length > pageSize) {
      throw const FormatException('Resposta social inválida.');
    }
    return data;
  }

  Future<List<SocialPerson>> welcomeSuggestions({
    required String expectedUser,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = await transport.post(
      Uri.parse('$cloudUrl/rest/v1/rpc/miauboxd_welcome_suggestions'),
      headers: headers,
      body: '{}',
    );
    final rows = await _rows(response, expectedUser);
    return rows.map((row) => SocialPerson.fromJson(row as Map)).toList();
  }

  Future<SocialPerson?> find(
    String username, {
    required String expectedUser,
  }) async {
    final value = username.trim().toLowerCase().replaceFirst(RegExp(r'^@'), '');
    if (!RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(value)) {
      throw const CloudFailure('Informe o username completo.');
    }
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = await transport.get(
      _uri('profiles', {
        'select': _fields,
        'username': 'eq.$value',
        'user_id': 'neq.$expectedUser',
        'limit': '1',
      }),
      headers: headers,
    );
    final rows = await _rows(response, expectedUser);
    if (rows.isEmpty) return null;
    return SocialPerson.fromJson(rows.single as Map);
  }

  Future<List<SocialPerson>> search(
    String query, {
    required String expectedUser,
    String? after,
  }) async {
    final value = query.trim().replaceFirst(RegExp(r'^@'), '');
    if (value.length < 3 ||
        value.length > 50 ||
        !RegExp(r'^[a-zA-Z0-9_À-ÖØ-öø-ÿ -]+$').hasMatch(value)) {
      throw const CloudFailure(
        'Digite de 3 a 50 caracteres do nome ou @username.',
      );
    }
    final pattern = value.replaceAll('_', r'\_');
    final headers = await cloud.headers(expectedUser: expectedUser);
    final rows = await _rows(
      await transport.get(
        _uri('profiles', {
          'select': _fields,
          'or': '(username.ilike.$pattern*,display_name.ilike.*$pattern*)',
          'user_id': 'neq.$expectedUser',
          if (after != null) 'username': 'gt.$after',
          'order': 'username.asc',
          'limit': '$pageSize',
        }),
        headers: headers,
      ),
      expectedUser,
    );
    return rows.map((row) => SocialPerson.fromJson(row as Map)).toList();
  }

  Future<Map<String, bool>> followingStatus(
    List<SocialPerson> people, {
    required String expectedUser,
  }) => followingStatusForIds(
    people.map((person) => person.id),
    expectedUser: expectedUser,
  );

  Future<Map<String, bool>> followingStatusForIds(
    Iterable<String> ids, {
    required String expectedUser,
  }) async {
    final peers = ids.toSet();
    if (peers.isEmpty) return {};
    if (peers.length > pageSize) {
      throw const FormatException('Consulta de relações muito grande.');
    }
    final headers = await cloud.headers(expectedUser: expectedUser);
    final rows = await _rows(
      await transport.get(
        _uri('follows', {
          'select': 'followed_id,accepted',
          'follower_id': 'eq.$expectedUser',
          'followed_id': 'in.(${peers.join(',')})',
          'limit': '$pageSize',
        }),
        headers: headers,
      ),
      expectedUser,
    );
    return {
      for (final row in rows)
        row['followed_id'] as String: row['accepted'] == true,
    };
  }

  Future<SocialPerson?> profile(
    String id, {
    required String expectedUser,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = await transport.get(
      _uri('profiles', {
        'select': '$_fields,share_library',
        'user_id': 'eq.$id',
        'limit': '1',
      }),
      headers: headers,
    );
    final rows = await _rows(response, expectedUser);
    if (rows.isEmpty) return null;
    final person = SocialPerson.fromJson(rows.single as Map);
    if (person.id != id) throw const FormatException('Perfil inválido.');
    return person;
  }

  Future<List<SocialPerson>> list(
    SocialConnectionList kind, {
    required String expectedUser,
    String? after,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final blocked = kind == SocialConnectionList.blocked;
    final outgoing =
        kind == SocialConnectionList.following ||
        kind == SocialConnectionList.sentRequests;
    final peer = blocked
        ? 'blocked_id'
        : outgoing
        ? 'followed_id'
        : 'follower_id';
    final owner = blocked
        ? 'blocker_id'
        : outgoing
        ? 'follower_id'
        : 'followed_id';
    final response = await transport.get(
      _uri(blocked ? 'blocks' : 'follows', {
        'select': blocked
            ? 'blocked_id,blocked_username'
            : '$peer,accepted,member:miauboxd_social_profiles!'
                  'miauboxd_social_follows_${peer}_fkey($_fields)',
        owner: 'eq.$expectedUser',
        if (!blocked)
          'accepted':
              kind == SocialConnectionList.requests ||
                  kind == SocialConnectionList.sentRequests
              ? 'eq.false'
              : 'eq.true',
        if (after != null) peer: 'gt.$after',
        'order': '$peer.asc',
        'limit': '$pageSize',
      }),
      headers: headers,
    );
    final rows = await _rows(response, expectedUser);
    return rows
        .map((raw) {
          final row = raw as Map;
          if (blocked) {
            final id = row['blocked_id'] as String;
            final username = row['blocked_username'] as String? ?? '';
            return SocialPerson(
              id: id,
              username: username,
              name: username.isEmpty ? 'Perfil bloqueado' : '@$username',
            );
          }
          final member = row['member'];
          if (member is! Map || member['user_id'] != row[peer]) {
            return SocialPerson(
              id: row[peer] as String,
              username: '',
              name: 'Perfil indisponível',
              accepted: row['accepted'] == true,
            );
          }
          return SocialPerson.fromJson(
            member,
            accepted: row['accepted'] == true,
          );
        })
        .toList(growable: false);
  }

  Future<void> follow(String peer, {required String expectedUser}) =>
      _mutate('follows', 'POST', expectedUser, body: {'followed_id': peer});

  Future<void> accept(String peer, {required String expectedUser}) => _mutate(
    'follows',
    'PATCH',
    expectedUser,
    filters: {'follower_id': 'eq.$peer', 'followed_id': 'eq.$expectedUser'},
    body: {'accepted': true},
  );

  Future<void> remove(
    String peer, {
    required String expectedUser,
    required bool incoming,
  }) => _mutate(
    'follows',
    'DELETE',
    expectedUser,
    filters: {
      'follower_id': 'eq.${incoming ? peer : expectedUser}',
      'followed_id': 'eq.${incoming ? expectedUser : peer}',
    },
  );

  Future<void> block(String peer, {required String expectedUser}) =>
      _mutate('blocks', 'POST', expectedUser, body: {'blocked_id': peer});

  Future<void> unblock(String peer, {required String expectedUser}) => _mutate(
    'blocks',
    'DELETE',
    expectedUser,
    filters: {'blocker_id': 'eq.$expectedUser', 'blocked_id': 'eq.$peer'},
  );

  Future<void> _mutate(
    String table,
    String method,
    String expectedUser, {
    Map<String, String>? filters,
    Map<String, Object>? body,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final uri = _uri(table, {
      ...?filters,
      'select': table == 'blocks'
          ? 'blocked_id'
          : 'follower_id,followed_id,accepted',
    });
    final response = switch (method) {
      'POST' => await transport.post(
        uri,
        headers: headers,
        body: jsonEncode(body),
      ),
      'PATCH' => await transport.patch(
        uri,
        headers: headers,
        body: jsonEncode(body),
      ),
      _ => await transport.delete(uri, headers: headers),
    };
    final rows = await _rows(response, expectedUser);
    if (rows.isEmpty && method != 'DELETE') {
      throw const CloudFailure('A relação mudou. Atualize e tente novamente.');
    }
    revision++;
  }
}

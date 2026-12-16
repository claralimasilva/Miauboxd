import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';

enum SocialConnectionList { following, followers, requests, blocked }

class SocialPerson {
  const SocialPerson({
    required this.id,
    required this.username,
    required this.name,
    this.avatar = 0,
    this.biography = '',
    this.isPrivate = true,
    this.accepted = false,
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
      biography: row['biography'] as String,
      isPrivate: row['is_private'] as bool,
      accepted: accepted,
    );
  }

  final String id;
  final String username;
  final String name;
  final int avatar;
  final String biography;
  final bool isPrivate;
  final bool accepted;
}

class SocialConnections {
  SocialConnections(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));

  static const pageSize = 20;
  static const _fields =
      'user_id,username,display_name,avatar,biography,is_private';
  final MiauCloud cloud;
  final IntegrationHttp transport;

  Uri _uri(String table, [Map<String, String>? query]) => Uri.parse(
    '$cloudUrl/rest/v1/miauboxd_social_$table',
  ).replace(queryParameters: query);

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

  Future<List<SocialPerson>> search(String username,{required String expectedUser,String? after}) async {
    final value=username.trim().toLowerCase().replaceFirst(RegExp(r'^@'),'');
    if(!RegExp(r'^[a-z0-9_]{3,24}
    String id, {
    required String expectedUser,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = await transport.get(
      _uri('profiles', {'select': _fields, 'user_id': 'eq.$id', 'limit': '1'}),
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
    final outgoing = kind == SocialConnectionList.following;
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
        if (kind == SocialConnectionList.requests) 'accepted': 'eq.false',
        if (kind == SocialConnectionList.followers) 'accepted': 'eq.true',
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
  }
}
).hasMatch(value)) {
      throw const CloudFailure('Digite pelo menos 3 caracteres do @username.');
    }
    final headers=await cloud.headers(expectedUser:expectedUser);
    final rows=await _rows(await transport.get(_uri('profiles',{
      'select':_fields,
      'username':'like.${value.replaceAll('_',r'\_')}*',
      'user_id':'neq.$expectedUser',
      if(after!=null)'and':'(username.gt.$after)',
      'order':'username.asc',
      'limit':'$pageSize',
    }),headers:headers),expectedUser);
    return rows.map((row)=>SocialPerson.fromJson(row as Map)).toList();
  }

  Future<Map<String,bool>> followingStatus(List<SocialPerson> people,{required String expectedUser}) async {
    if(people.isEmpty)return {};
    final headers=await cloud.headers(expectedUser:expectedUser);
    final rows=await _rows(await transport.get(_uri('follows',{
      'select':'followed_id,accepted',
      'follower_id':'eq.$expectedUser',
      'followed_id':'in.(${people.map((p)=>p.id).join(',')})',
      'limit':'$pageSize',
    }),headers:headers),expectedUser);
    return {for(final row in rows)row['followed_id'] as String:row['accepted']==true};
  }

  Future<SocialPerson?> profile(
    String id, {
    required String expectedUser,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = await transport.get(
      _uri('profiles', {'select': _fields, 'user_id': 'eq.$id', 'limit': '1'}),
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
    final outgoing = kind == SocialConnectionList.following;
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
        if (kind == SocialConnectionList.requests) 'accepted': 'eq.false',
        if (kind == SocialConnectionList.followers) 'accepted': 'eq.true',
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
  }
}

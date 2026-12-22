// ignore_for_file: deprecated_member_use
import 'dart:convert';

import 'package:flutter/material.dart';

import 'cloud_backup.dart';
import 'community_posts.dart';
import 'community_posts_panel.dart' show CommunitySpoilerContent;
import 'community_reply_page.dart';
import 'friends_work.dart';
import 'integration_http.dart';
import 'social_connections.dart';

typedef FriendsContribution = ({String id, String author, bool review});
typedef LoadFriendsContributions = Future<List<FriendsContribution>> Function(
  String user,
  FriendsWorkReference work,
  Set<String> members,
);

String? friendsWorkCatalogId(FriendsWorkReference work) {
  final prefix = '${work.kind.name}:';
  if (!work.key.startsWith(prefix)) return null;
  final id = work.key.substring(prefix.length);
  return id.length <= 80 &&
          RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*(:[A-Za-z0-9][A-Za-z0-9._-]*)+$')
              .hasMatch(id)
      ? id
      : null;
}

class FriendsContributions {
  FriendsContributions(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 10));

  final MiauCloud cloud;
  final IntegrationHttp transport;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  Future<List<dynamic>> _read(
    String user,
    String table,
    Map<String, String> params,
  ) async {
    final revision = SocialConnections.revision;
    final account = MiauCloud.localAccountRevision.value;
    final headers = await cloud.headers(expectedUser: user);
    final result = await transport.get(
      Uri.parse('$cloudUrl/rest/v1/$table').replace(queryParameters: params),
      headers: headers,
    );
    await cloud.requireAccount(expectedUser: user);
    if (result.statusCode != 200 ||
        revision != SocialConnections.revision ||
        account != MiauCloud.localAccountRevision.value) {
      throw const CloudFailure('Conteúdo indisponível.');
    }
    final decoded = jsonDecode(result.body);
    if (decoded is! List || decoded.length > 60) {
      throw const FormatException('Conteúdo indisponível.');
    }
    return decoded;
  }

  Future<List<FriendsContribution>> list(
    String user,
    FriendsWorkReference work,
    Set<String> members,
  ) async {
    final catalog = friendsWorkCatalogId(work);
    final ids = members.where(_uuid.hasMatch).take(32).toSet();
    if (catalog == null || ids.isEmpty) return const [];
    final membersFilter = 'in.(${ids.join(',')})';
    final shared = {
      'catalog_id': 'eq.$catalog',
      'kind': 'eq.${work.kind.index}',
      'limit': '60',
    };
    final responses = await Future.wait([
      _read(user, 'miauboxd_social_reviews', {
        ...shared,
        'select': 'id,user_id',
        'user_id': membersFilter,
        'review': 'neq.',
        'order': 'episode.asc,id.asc',
      }).onError((_, _) => const []),
      _read(user, 'miauboxd_community_posts', {
        ...shared,
        'select': 'id,author_id',
        'author_id': membersFilter,
        'order': 'created_at.desc,id.desc',
      }).onError((_, _) => const []),
    ]);
    final found = <(String, bool), FriendsContribution>{};
    for (var index = 0; index < responses.length; index++) {
      final review = index == 0;
      for (final row in responses[index]) {
        if (row is! Map) continue;
        final id = row['id'];
        final author = row[review ? 'user_id' : 'author_id'];
        if (id is String &&
            _uuid.hasMatch(id) &&
            author is String &&
            ids.contains(author)) {
          found.putIfAbsent((
            author,
            review,
          ), () => (id: id, author: author, review: review));
        }
      }
    }
    return found.values.toList(growable: false);
  }

  Future<void> open(
    BuildContext context,
    String user,
    FriendsWorkReference work,
    FriendsContribution target,
  ) async {
    final catalog = friendsWorkCatalogId(work);
    if (catalog == null ||
        !_uuid.hasMatch(target.id) ||
        !_uuid.hasMatch(target.author)) {
      return;
    }
    try {
      if (target.review) {
        final rows = await _read(user, 'miauboxd_social_reviews', {
          'select': 'review,spoiler_reported',
          'id': 'eq.${target.id}',
          'user_id': 'eq.${target.author}',
          'kind': 'eq.${work.kind.index}',
          'catalog_id': 'eq.$catalog',
          'limit': '1',
        });
        final row = rows.singleOrNull;
        final body = row is Map ? row['review'] : null;
        if (body is! String || body.trim().isEmpty) {
          throw const CloudFailure('Resenha indisponível.');
        }
        if (!context.mounted) return;
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Resenha · ${work.title}'),
            content: SingleChildScrollView(
              child: CommunitySpoilerContent(
                reported: row['spoiler_reported'] == true,
                child: SelectableText(body),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Fechar'),
              ),
            ],
          ),
        );
      } else {
        final service = CommunityPosts(cloud);
        final post = await service.readById(target.id, user: user);
        if (post == null || post.author != target.author) {
          throw const CloudFailure('Publicação indisponível.');
        }
        if (!context.mounted) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => CommunityRepliesPage(
              post: post,
              service: service,
              user: user,
              showPost: true,
            ),
          ),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('Este conteúdo não está mais disponível.'),
          ),
        );
      }
    }
  }
}

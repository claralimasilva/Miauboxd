import 'dart:convert';

import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';
import 'social_connections.dart';
import 'social_notifications.dart';
import 'social_review_projection.dart';

class FriendsWorkReference {
  const FriendsWorkReference(this.key, this.kind, this.title);

  static FriendsWorkReference? fromEntry(MediaEntry entry) {
    if (entry.isFanfic || entry.status == MediaStatus.notGame) return null;
    final ids = catalogIdentifiers(entry).toList()..sort();
    final preferred = socialCatalogId(entry);
    final id = preferred.isNotEmpty
        ? preferred
        : ids.firstOrNull ?? _bookProviderId(entry);
    if (id == null || !_catalogSegments.hasMatch(id)) return null;
    final cleanTitle = entry.title.replaceAll(_titleControls, ' ').trim();
    final title = String.fromCharCodes(cleanTitle.runes.take(200)).trim();
    if (title.isEmpty) return null;
    final key = '${entry.kind.name}:$id';
    if (key.length > 240) return null;
    return FriendsWorkReference(key, entry.kind, title);
  }

  // Mirrors the database's colon-separated ASCII key grammar.
  static final _catalogSegments = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._-]*(:[A-Za-z0-9][A-Za-z0-9._-]*)+$',
  );
  static final _titleControls = RegExp(
    r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]+',
    unicode: true,
  );

  static String? _bookProviderId(MediaEntry entry) {
    if (entry.kind != MediaKind.book) return null;
    final alternatives = <String>{};
    for (final raw in [entry.id, ...entry.externalIds]) {
      final work = RegExp(r'^openlibrary:/works/(OL[0-9]{1,12}W)$')
          .firstMatch(raw);
      if (work != null) alternatives.add('openlibrary:works:${work.group(1)}');
      if (RegExp(r'^(google:[A-Za-z0-9_-]{1,40}|applebooks:[0-9]{1,20})$')
          .hasMatch(raw)) {
        alternatives.add(raw);
      }
    }
    return (alternatives.toList()..sort()).firstOrNull;
  }

  final String key, title;
  final MediaKind kind;
}

class FriendsWorkProgress {
  const FriendsWorkProgress.episode(int season, int episode)
    : this._(season: season, episode: episode);
  const FriendsWorkProgress.absoluteEpisode(int episode)
    : this._(absoluteEpisode: episode);
  const FriendsWorkProgress.done(bool done) : this._(done: done);
  const FriendsWorkProgress.percent(int percent) : this._(percent: percent);
  const FriendsWorkProgress._({
    this.season,
    this.episode,
    this.absoluteEpisode,
    this.done,
    this.percent,
  });

  static FriendsWorkProgress? fromJson(MediaKind kind, Object? raw) {
    if (raw is! Map) return null;
    final season = raw['season'];
    final episode = raw['episode'];
    final absolute = raw['absolute_episode'];
    final percent = raw['percent'];
    final done = raw['done'];
    return switch (kind) {
      MediaKind.series || MediaKind.anime
          when absolute is int && absolute >= 1 && absolute <= 99999 =>
        FriendsWorkProgress.absoluteEpisode(absolute),
      MediaKind.series || MediaKind.anime
          when season is int &&
              episode is int &&
              season >= 0 &&
              season <= 999 &&
              episode > 0 &&
              episode <= 99999 =>
        FriendsWorkProgress.episode(season, episode),
      MediaKind.film ||
      MediaKind.game when done is bool => FriendsWorkProgress.done(done),
      MediaKind.book when percent is int && percent >= 0 && percent <= 100 =>
        FriendsWorkProgress.percent(percent),
      _ => null,
    };
  }

  static FriendsWorkProgress? fromLocal(MediaEntry entry) =>
      switch (entry.kind) {
        MediaKind.book =>
          entry.status == MediaStatus.completed
              ? const FriendsWorkProgress.percent(100)
              : entry.bookProgressPercent == null
              ? null
              : FriendsWorkProgress.percent(entry.bookProgressPercent!),
        MediaKind.film || MediaKind.game => FriendsWorkProgress.done(
          entry.status == MediaStatus.completed,
        ),
        // The library uses absolute episode numbers; don't invent a season.
        MediaKind.series || MediaKind.anime => null,
      };

  static FriendsWorkProgress? forAutoSync(MediaEntry entry) {
    if (!entry.episodic) return fromLocal(entry);
    // Position in the library's absolute numbering. A gap or specials
    // cannot reveal a season, so never fabricate one.
    var last = 0;
    for (final episode in entry.watchedEpisodes) {
      if (episode <= 99999 && episode > last) last = episode;
    }
    return last == 0 ? null : FriendsWorkProgress.absoluteEpisode(last);
  }

  final int? season, episode, absoluteEpisode, percent;
  final bool? done;

  Map<String, Object> toJson() => {
    'season': ?season,
    'episode': ?episode,
    'absolute_episode': ?absoluteEpisode,
    'done': ?done,
    'percent': ?percent,
  };

  String label(MediaKind kind) => switch (kind) {
    MediaKind.series || MediaKind.anime =>
      absoluteEpisode == null
          ? 'Temporada $season · Episódio $episode'
          : 'Episódio $absoluteEpisode',
    MediaKind.film => done == true ? 'Assistido' : 'Não assistido',
    MediaKind.game => done == true ? 'Jogado' : 'Não jogado',
    MediaKind.book => '$percent% lido',
  };
}

class FriendsWorkMember {
  const FriendsWorkMember(this.id, this.name, this.progress);
  final String id, name;
  final FriendsWorkProgress? progress;
}

class FriendsWorkGroup {
  const FriendsWorkGroup({
    required this.id,
    required this.work,
    required this.ownerId,
    required this.ownerName,
    required this.accepted,
    required this.members,
    this.generation,
  });

  factory FriendsWorkGroup.fromJson(Map<String, dynamic> raw) {
    final kind = MediaKind.values.byName(raw['kind'] as String);
    final accepted = raw['state'] == 'accepted';
    return FriendsWorkGroup(
      id: raw['group_id'] as String,
      work: FriendsWorkReference(
        raw['work_key'] as String,
        kind,
        raw['title'] as String,
      ),
      ownerId: raw['owner_id'] as String,
      ownerName: raw['owner_name'] as String,
      accepted: accepted,
      generation: accepted ? raw['membership_generation'] as String? : null,
      members: accepted
          ? [
              for (final member in (raw['participants'] as List? ?? const []))
                if (member is Map)
                  FriendsWorkMember(
                    member['user_id'] as String,
                    member['name'] as String,
                    FriendsWorkProgress.fromJson(kind, member['progress']),
                  ),
            ]
          : const [],
    );
  }
  final String id, ownerId, ownerName;
  final FriendsWorkReference work;
  final bool accepted;
  final String? generation;
  final List<FriendsWorkMember> members;
}

abstract interface class FriendsWorkAccess {
  Future<List<FriendsWorkGroup>> list(String user, {String? workKey});
  Future<List<SocialPerson>> friends(String user, {int offset = 0});
  Future<void> invite(String user, String peer, FriendsWorkReference work);
  Future<void> respond(String user, String groupId, bool accept);
  Future<void> progress(
    String user,
    String groupId,
    FriendsWorkProgress? progress,
  );
}

/// The server refused because too many invitations were sent recently.
class FriendsInviteLimit implements Exception {
  const FriendsInviteLimit();
}

class FriendsWorkService implements FriendsWorkAccess {
  FriendsWorkService(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));

  final MiauCloud cloud;
  final IntegrationHttp transport;

  Future<Object?> _rpc(
    String user,
    String operation,
    Map<String, Object?> data, {
    bool Function()? stillAllowed,
  }) async {
    var headers = await cloud.headers(expectedUser: user);
    if (stillAllowed?.call() == false) return null;
    final endpoint = Uri.parse(
      '$cloudUrl/rest/v1/rpc/miauboxd_friends_work_$operation',
    );
    final encoded = jsonEncode(data);
    var response = await transport.post(
      endpoint,
      headers: {...headers, 'Content-Type': 'application/json'},
      body: encoded,
    );
    if (response.statusCode == 401 && stillAllowed?.call() != false) {
      headers = await cloud.refreshHeadersAfterUnauthorized(
        expectedUser: user,
        rejectedAuthorization: headers['Authorization'] ?? '',
      );
      if (stillAllowed?.call() == false) return null;
      response = await transport.post(
        endpoint,
        headers: {...headers, 'Content-Type': 'application/json'},
        body: encoded,
      );
    }
    await cloud.requireAccount(expectedUser: user);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (operation == 'invite' && response.body.contains('"54000"')) {
        throw const FriendsInviteLimit();
      }
      throw const CloudFailure('Não foi possível abrir Juntos.');
    }
    return jsonDecode(response.body);
  }

  @override
  Future<List<FriendsWorkGroup>> list(String user, {String? workKey}) async {
    final data = await _rpc(user, 'list', {'p_work_key': ?workKey});
    if (data is! List || data.length > 200) {
      throw const FormatException('Resposta inválida.');
    }
    return [
      for (final row in data)
        FriendsWorkGroup.fromJson(row as Map<String, dynamic>),
    ];
  }

  Future<Map<String, bool>> invited(
    String user,
    FriendsWorkReference work,
  ) async {
    final data = await _rpc(user, 'invited', {'p_work_key': work.key});
    if (data is! List || data.length > 25) {
      throw const FormatException('Lista de convites inválida.');
    }
    return {
      for (final row in data)
        if (row case {
          'user_id': final String id,
          'accepted': final bool accepted,
        })
          id: accepted,
    };
  }

  @override
  Future<List<SocialPerson>> friends(String user, {int offset = 0}) =>
      SocialNotifications(cloud).friends(user, offset: offset);

  @override
  Future<void> invite(
    String user,
    String peer,
    FriendsWorkReference work,
  ) async {
    final data = await _rpc(user, 'invite', {
      'p_other': peer,
      'p_work_key': work.key,
      'p_kind': work.kind.name,
      'p_title': work.title,
    });
    if (data is! String) throw const FormatException('Convite não confirmado.');
  }

  @override
  Future<void> respond(String user, String groupId, bool accept) async {
    if (await _rpc(user, 'respond', {'p_group': groupId, 'p_accept': accept}) !=
        true) {
      throw const FormatException('Resposta não confirmada.');
    }
  }

  @override
  Future<void> progress(
    String user,
    String groupId,
    FriendsWorkProgress? progress,
  ) async {
    if (await _rpc(user, 'progress', {
          'p_group': groupId,
          'p_progress': progress?.toJson(),
        }) !=
        true) {
      throw const FormatException('Progresso não confirmado.');
    }
  }

  Future<bool> autoProgress(
    String user,
    String groupId,
    String generation,
    FriendsWorkProgress progress,
    bool Function() stillAllowed,
  ) async =>
      await _rpc(user, 'auto_progress', {
        'p_generation': generation,
        'p_group': groupId,
        'p_progress': progress.toJson(),
      }, stillAllowed: stillAllowed) ==
      true;
}

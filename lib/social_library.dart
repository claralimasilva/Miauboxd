import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';
import 'social_hidden_works.dart';
import 'social_profiles.dart';

/// Only these fields may be published. Enum ordinals are a versioned wire
/// contract: kind series/film/anime/game, status planned/active/completed/paused/dropped.
class SharedWork {
  const SharedWork({
    required this.key,
    required this.kind,
    required this.status,
    required this.favorite,
    required this.title,
    required this.catalogId,
    required this.platform,
  });

  factory SharedWork.fromEntry(MediaEntry entry) {
    final ids = catalogIdentifiers(entry).toList()..sort();
    final platform = entry.kind != MediaKind.game
        ? 0
        : entry.source == 'Steam' ||
              entry.steamAppId != null ||
              entry.id.startsWith('steam:')
        ? 1
        : entry.source == 'PlayStation' ||
              entry.playStation.isNotEmpty ||
              entry.id.startsWith('psn:')
        ? 2
        : 0;
    // Prefer the provider used by this entry, then a verified alias.
    final id = ids.contains(entry.id)
        ? entry.id
        : (ids.isEmpty ? '' : ids.first);
    return SharedWork(
      key: socialWorkKey(entry),
      kind: entry.kind,
      status: entry.status,
      favorite: entry.favorite,
      title: String.fromCharCodes(entry.title.trim().runes.take(250)),
      catalogId: id.length <= 80 ? id : '',
      platform: platform,
    );
  }

  factory SharedWork.fromJson(Map row) => SharedWork(
    key: row['work_key'] as String,
    kind: MediaKind.values[row['kind'] as int],
    status: MediaStatus.values[row['status'] as int],
    favorite: row['favorite'] as bool,
    title: row['title'] as String,
    catalogId: row['catalog_id'] as String,
    platform: row['platform'] as int,
  );

  final String key, title, catalogId;
  final MediaKind kind;
  final MediaStatus status;
  final bool favorite;
  final int platform;

  Map<String, Object> toJson() => {
    'work_key': key,
    'kind': kind.index,
    'status': status.index,
    'favorite': favorite,
    'title': title,
    'catalog_id': catalogId,
    'platform': platform,
  };

  /// Never copy a friend's progress, status, review, favorite or account IDs.
  MediaEntry newEntry({MediaEntry? catalog}) {
    final source = platform == 1
        ? 'Steam'
        : platform == 2
        ? 'PlayStation'
        : catalog?.source ?? '';
    return MediaEntry(
      id: platform != 0
          ? 'social:$platform:$key'
          : catalog?.id ?? (catalogId.isNotEmpty ? catalogId : 'social:$key'),
      title: catalog?.title ?? title,
      kind: kind,
      synopsis: catalog?.synopsis ?? '',
      poster: catalog?.poster ?? '',
      source: source,
      externalIds: {
        if (catalogId.isNotEmpty) catalogId,
        ...?catalog?.externalIds,
        if (catalog != null) ...catalogIdentifiers(catalog),
      }.toList(),
      sourceUrl: catalog?.sourceUrl ?? '',
      total: catalog?.total ?? 0,
      externalRating: catalog?.externalRating ?? '',
      releaseYear: catalog?.releaseYear ?? '',
      runtimeMinutes: catalog?.runtimeMinutes,
      genres: catalog?.genres ?? const [],
      platforms: catalog?.platforms ?? const [],
    );
  }
}

List<Map<String, Object>> socialProjection(
  Iterable<MediaEntry> entries,
  Set<String> hidden,
) {
  final rows = <String, SharedWork>{};
  for (final entry in entries) {
    final row = SharedWork.fromEntry(entry);
    if (!hidden.contains(row.key) && row.title.isNotEmpty) rows[row.key] = row;
  }
  final keys = rows.keys.toList()..sort();
  return [for (final key in keys) rows[key]!.toJson()];
}

class SharedWorkCount {
  const SharedWorkCount(this.kind, this.status, this.favorite, this.total);
  factory SharedWorkCount.fromJson(Map row) => SharedWorkCount(
    MediaKind.values[row['kind'] as int],
    MediaStatus.values[row['status'] as int],
    row['favorite'] as bool,
    row['total'] as int,
  );
  final MediaKind kind;
  final MediaStatus status;
  final bool favorite;
  final int total;
}

class SocialActivity {
  const SocialActivity(this.owner, this.username, this.work, this.at);
  factory SocialActivity.fromJson(Map row) => SocialActivity(
    row['user_id'] as String,
    (row['author'] as Map)['username'] as String,
    SharedWork.fromJson(row['work'] as Map),
    DateTime.parse(row['happened_at'] as String),
  );
  final String owner, username;
  final SharedWork work;
  final DateTime at;
}

class SocialLibrary {
  SocialLibrary(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 30));
  final MiauCloud cloud;
  final IntegrationHttp transport;
  static const pageSize = 20;
  static const autoOwnerKey = 'social_sync_device_owner';
  static final _syncing = <String>{};
  static const fields =
      'work_key,kind,status,favorite,title,catalog_id,platform';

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

  Future<List<SharedWorkCount>> summary(
    String owner, {
    required String expectedUser,
  }) async {
    final rows = await _request(
      'rpc/miauboxd_social_library_summary',
      expectedUser,
      body: {'target': owner},
    );
    if (rows is! List || rows.length > 40) {
      throw const FormatException('Resumo inválido.');
    }
    return rows.map((row) => SharedWorkCount.fromJson(row as Map)).toList();
  }

  Future<(int, int)?> counts(
    String owner, {
    required String expectedUser,
  }) async {
    final rows = await _request(
      'rpc/miauboxd_social_counts',
      expectedUser,
      body: {'target': owner},
    );
    if (rows is! List || rows.length > 1) {
      throw const FormatException('Contagem inválida.');
    }
    if (rows.isEmpty) return null;
    return (rows.single['followers'] as int, rows.single['following'] as int);
  }

  Future<List<SharedWork>> list(
    String owner, {
    required String expectedUser,
    required MediaKind kind,
    required MediaStatus? status,
    String? after,
  }) async {
    final rows = await _request(
      'miauboxd_social_works',
      expectedUser,
      query: {
        'select': fields,
        'user_id': 'eq.$owner',
        'kind': 'eq.${kind.index}',
        if (status == null)
          'favorite': 'eq.true'
        else
          'status': 'eq.${status.index}',
        if (after != null) 'work_key': 'gt.$after',
        'order': 'work_key.asc',
        'limit': '$pageSize',
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Biblioteca inválida.');
    }
    return rows.map((row) => SharedWork.fromJson(row as Map)).toList();
  }

  Future<SharedWork?> work(
    String owner,
    String key, {
    required String expectedUser,
  }) async {
    final rows = await _request(
      'miauboxd_social_works',
      expectedUser,
      query: {
        'select': fields,
        'user_id': 'eq.$owner',
        'work_key': 'eq.$key',
        'limit': '1',
      },
    );
    if (rows is! List || rows.length > 1) {
      throw const FormatException('Obra inválida.');
    }
    if (rows.isEmpty) return null;
    return SharedWork.fromJson(rows.single as Map);
  }

  Future<List<SocialActivity>> feed({
    required String expectedUser,
    int offset = 0,
  }) async {
    final rows = await _request(
      'miauboxd_social_activity',
      expectedUser,
      query: {
        'select':
            'user_id,happened_at,work:miauboxd_social_works!inner($fields)',
        'user_id': 'neq.$expectedUser',
        'order': 'happened_at.desc,user_id.asc,work_key.asc',
        'offset': '$offset',
        'limit': '$pageSize',
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Feed inválido.');
    }
    final results = <SocialActivity>[];
    final owners = rows.map((row) => row['user_id'] as String).toSet();
    if (owners.isEmpty) return results;
    final profiles = await _request(
      'miauboxd_social_profiles',
      expectedUser,
      query: {
        'select': 'user_id,username',
        'user_id': 'in.(${owners.join(',')})',
        'limit': '$pageSize',
      },
    );
    final authors = <String, String>{
      for (final row in profiles as List)
        row['user_id'] as String: row['username'] as String,
    };
    for (final raw in rows) {
      final row = raw as Map;
      final owner = row['user_id'] as String;
      if (authors.containsKey(owner)) {
        results.add(
          SocialActivity.fromJson({
            ...row,
            'author': {'username': authors[owner]},
          }),
        );
      }
    }
    return results;
  }

  /// A single coalescing sync per account; the durable local library is the
  /// offline queue. Only the successful digest and device consent are stored.
  Future<void> sync(
    List<MediaEntry> entries, {
    required String expectedUser,
    required SharedPreferences prefs,
    bool force = false,
  }) async {
    if (!_syncing.add(expectedUser)) {
      throw const CloudFailure('Sincronização social em andamento.');
    }
    try {
      final profile = await SocialProfiles(
        cloud,
      ).read(expectedUser: expectedUser);
      if (profile?.shareLibrary != true) {
        if (prefs.getString(autoOwnerKey) == expectedUser) {
          await prefs.remove(autoOwnerKey);
        }
        throw const CloudFailure('Ative o compartilhamento da biblioteca.');
      }
      final hidden = await SocialHiddenWorks(
        cloud,
      ).read(expectedUser: expectedUser);
      final works = socialProjection(entries, hidden);
      if (works.length > 5000) {
        throw const CloudFailure('Limite social de 5.000 obras excedido.');
      }
      final encoded = jsonEncode(works);
      final digest = sha256.convert(utf8.encode(encoded)).toString();
      final digestKey = 'social_projection_digest:$expectedUser';
      if (!force && prefs.getString(digestKey) == digest) return;
      if (utf8.encode(encoded).length > 1800000) {
        throw const CloudFailure('Biblioteca social muito grande.');
      }
      if (!force && prefs.getString(autoOwnerKey) != expectedUser) return;
      await _request(
        'rpc/miauboxd_social_sync_library',
        expectedUser,
        body: {'works': works},
      );
      await prefs.setString(digestKey, digest);
    } finally {
      _syncing.remove(expectedUser);
    }
  }

  Future<bool> activityVisible(
    String owner,
    String key, {
    required String expectedUser,
  }) async {
    final rows = await _request(
      'miauboxd_social_activity',
      expectedUser,
      query: {
        'select': 'work_key',
        'user_id': 'eq.$owner',
        'work_key': 'eq.$key',
        'limit': '1',
      },
    );
    return rows is List && rows.length == 1;
  }
}

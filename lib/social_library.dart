import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';
import 'social_hidden_works.dart';
import 'social_profiles.dart';
import 'social_review_projection.dart';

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
    this.watched,
    this.totalEpisodes,
  });

  factory SharedWork.fromEntry(MediaEntry entry) {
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
    final id = socialCatalogId(entry);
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
    watched: _progressField(row, 'watched'),
    totalEpisodes: _progressField(row, 'total'),
  );

  final String key, title, catalogId;
  final MediaKind kind;
  final MediaStatus status;
  final bool favorite;
  final int platform;
  final int? watched, totalEpisodes;

  static int? _progressField(Map row, String field) {
    final raw = row['progress'];
    final progress = raw is List && raw.length == 1 ? raw.single : raw;
    return progress is Map && progress[field] is int
        ? progress[field] as int
        : null;
  }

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
    // Keep software in private backups without publishing unsupported game statuses.
    if (entry.isSoftware || entry.isFanfic) continue;
    final row = SharedWork.fromEntry(entry);
    if (!hidden.contains(row.key) && row.title.isNotEmpty) rows[row.key] = row;
  }
  final keys = rows.keys.toList()..sort();
  return [for (final key in keys) rows[key]!.toJson()];
}

/// Share aggregate episode counts and explicit recent activity candidates only.
/// For books, an explicit update sends its timestamp but never the page or percent.
List<Map<String, Object>> socialProgressProjection(
  Iterable<MediaEntry> entries,
  Set<String> hidden, {
  required bool includeActivity,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final oldest = clock.subtract(const Duration(days: 30));
  final newest = clock.add(const Duration(minutes: 5));
  final rows = <String, Map<String, Object>>{};
  for (final entry in entries) {
    final key = socialWorkKey(entry);
    if (entry.isFanfic || hidden.contains(key) || entry.title.trim().isEmpty) {
      continue;
    }
    if (entry.kind == MediaKind.book) {
      if (!includeActivity || entry.status != MediaStatus.active) continue;
      DateTime? latestUpdate;
      for (final event in entry.history) {
        if (event.episode != null ||
            event.label != 'Progresso de leitura atualizado' ||
            event.at.isBefore(oldest) ||
            event.at.isAfter(newest)) {
          continue;
        }
        if (latestUpdate == null || event.at.isAfter(latestUpdate)) {
          latestUpdate = event.at;
        }
      }
      if (latestUpdate != null) {
        rows[key] = {
          'work_key': key,
          'book_update': true,
          'event_at': latestUpdate.toUtc().toIso8601String(),
        };
      }
      continue;
    }
    if (!entry.episodic) continue;
    ActivityRecord? latest;
    if (includeActivity) {
      for (final event in entry.history) {
        final number = event.episode;
        if (number == null ||
            number < 1 ||
            number > 100000 ||
            !entry.watchedEpisodes.contains(number) ||
            event.at.isBefore(oldest) ||
            event.at.isAfter(newest)) {
          continue;
        }
        if (latest == null || event.at.isAfter(latest.at)) latest = event;
      }
    }
    rows[key] = {
      'work_key': key,
      'watched': entry.watchedEpisodes.length.clamp(0, 100000),
      'total': entry.total.clamp(0, 100000),
      if (latest != null) 'episode': latest.episode!,
      if (latest != null) 'event_at': latest.at.toUtc().toIso8601String(),
    };
  }
  final keys = rows.keys.toList()..sort();
  return [for (final key in keys) rows[key]!];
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

/// Date and id of the last row, exactly as the server sent them.
typedef PublicFeedCursor = (String, String);
typedef PublicFeedPage = ({
  List<SocialActivity> events,
  PublicFeedCursor? next,
});

class SocialActivity {
  const SocialActivity(
    this.owner,
    this.username,
    this.work,
    this.at, {
    this.episode,
    this.bookProgressUpdate = false,
    this.id = '',
    this.eventType = 'activity',
    this.spoilerReported = false,
    this.body,
    this.dateKnown = true,
    this.avatar = 0,
    this.photoPng,
    this.rating,
    this.emotion,
  });
  factory SocialActivity.fromJson(Map row) => SocialActivity(
    row['user_id'] as String,
    (row['author'] as Map)['username'] as String,
    SharedWork.fromJson(row['work'] as Map),
    row['happened_at'] == null
        ? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)
        : DateTime.parse(row['happened_at'] as String),
    episode: _isBookProgress(row) ? null : row['episode'] as int?,
    bookProgressUpdate: _isBookProgress(row),
    id: row['id'] as String,
    eventType: row['event_type'] as String? ?? 'activity',
    spoilerReported: row['spoiler_reported'] == true,
    body: row['body'] as String?,
    dateKnown: row['happened_at'] != null,
    avatar: (row['author'] as Map)['avatar'] as int? ?? 0,
    photoPng: (row['author'] as Map)['photo_png'] as String?,
    rating: ((row['work'] as Map)['feed_rating'] as num?)?.toDouble(),
    emotion: (row['work'] as Map)['feed_emotion'] as int?,
  );
  final String owner, username, id;
  final String eventType;
  final bool spoilerReported, dateKnown;
  final String? body;
  final int avatar;
  final String? photoPng;
  final double? rating;
  final int? emotion;
  bool get isReview => eventType == 'post' || eventType == 'review';
  bool get isRating => eventType == 'rating';
  String get feedKey => '$eventType:$id';
  final SharedWork work;
  final DateTime at;
  final int? episode;
  final bool bookProgressUpdate;

  // Reserved on kind 4 activity rows; never an actual chapter/episode.
  static bool _isBookProgress(Map row) =>
      (row['work'] as Map)['kind'] == MediaKind.book.index &&
      (row['event_type'] == null || row['event_type'] == 'activity') &&
      row['episode'] == 100000;
}

bool feedReviewNeedsSpoiler(
  SocialActivity event,
  Iterable<MediaEntry> library,
) =>
    event.isReview &&
    (event.spoilerReported ||
        !library.any(
          (entry) =>
              entry.kind == event.work.kind &&
              event.work.catalogId.isNotEmpty &&
              catalogIdentifiers(entry).contains(event.work.catalogId) &&
              (event.episode != null && event.episode! > 0
                  ? entry.watchedEpisodes.contains(event.episode)
                  : entry.status == MediaStatus.completed),
        ));

/// Local modification clock, recorded only after a successful library write.
/// Unknown pre-upgrade data uses the epoch and cannot replace a newer version.
class SocialLocalVersion {
  const SocialLocalVersion(this.digest, this.modifiedAt);
  static const key = 'social_local_library_version';
  final String digest;
  final DateTime modifiedAt;

  static String fingerprint(List<MediaEntry> entries) =>
      sha256.convert(utf8.encode(encodeLibrary(entries))).toString();

  factory SocialLocalVersion.initial(List<MediaEntry> entries) =>
      SocialLocalVersion(
        fingerprint(entries),
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );

  static SocialLocalVersion? read(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(key);
      if (raw == null) return null;
      final row = jsonDecode(raw) as Map;
      return SocialLocalVersion(
        row['digest'] as String,
        DateTime.parse(row['modified_at'] as String).toUtc(),
      );
    } catch (_) {
      return null;
    }
  }

  SocialLocalVersion changed(List<MediaEntry> entries, {DateTime? now}) {
    final next = fingerprint(entries);
    return next == digest
        ? this
        : SocialLocalVersion(next, (now ?? DateTime.now()).toUtc());
  }

  Future<void> save(SharedPreferences prefs) async {
    if (!await prefs.setString(
      key,
      jsonEncode({
        'digest': digest,
        'modified_at': modifiedAt.toIso8601String(),
      }),
    )) {
      throw const CloudFailure('Não foi possível registrar a versão local.');
    }
  }

  static Future<void> initialize(
    SharedPreferences prefs,
    List<MediaEntry> entries,
  ) async {
    final previous = read(prefs);
    final initial = SocialLocalVersion.initial(entries);
    if (previous == null || previous.digest != initial.digest) {
      await initial.save(prefs);
    }
  }

  static Future<void> record(
    SharedPreferences prefs,
    List<MediaEntry> entries,
  ) async {
    final previous = read(prefs);
    final next =
        previous?.changed(entries) ?? SocialLocalVersion.initial(entries);
    if (previous == null || next.digest != previous.digest) {
      await next.save(prefs);
    }
  }
}

/// Stable request IDs survive a lost HTTP response, without persisting a
/// second copy of the library. Only the account-scoped sync cursor is saved.
class SocialSyncCursor {
  const SocialSyncCursor({
    this.revision = zero,
    this.digest,
    this.pendingId,
    this.pendingDigest,
    this.pendingBase,
  });
  static const zero = '00000000-0000-0000-0000-000000000000';
  final String revision;
  final String? digest, pendingId, pendingDigest, pendingBase;

  factory SocialSyncCursor.decode(String? raw) {
    if (raw == null) return const SocialSyncCursor();
    try {
      final row = jsonDecode(raw) as Map;
      return SocialSyncCursor(
        revision: row['revision'] as String,
        digest: row['digest'] as String?,
        pendingId: row['pending_id'] as String?,
        pendingDigest: row['pending_digest'] as String?,
        pendingBase: row['pending_base'] as String?,
      );
    } catch (_) {
      return const SocialSyncCursor();
    }
  }

  String encode() => jsonEncode({
    'revision': revision,
    'digest': digest,
    'pending_id': pendingId,
    'pending_digest': pendingDigest,
    'pending_base': pendingBase,
  });

  SocialSyncCursor acknowledge(String server) =>
      pendingId == server && pendingDigest != null
      ? SocialSyncCursor(revision: server, digest: pendingDigest)
      : this;

  SocialSyncCursor prepare(String base, String nextDigest) {
    if (pendingId != null &&
        pendingBase == base &&
        pendingDigest == nextDigest) {
      return this;
    }
    final rng = Random.secure();
    final bytes = List.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final id =
        '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    return SocialSyncCursor(
      revision: revision,
      digest: digest,
      pendingId: id,
      pendingDigest: nextDigest,
      pendingBase: base,
    );
  }
}

class SocialLibrary {
  SocialLibrary(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 30));
  final MiauCloud cloud;
  final IntegrationHttp transport;
  static const pageSize = 20;
  static const autoOwnerKey = 'social_sync_device_owner';
  static String syncedLocalKey(String user) => 'social_synced_local:$user';

  static bool needsAutomaticSync(SharedPreferences prefs, String user) {
    if (prefs.getBool(cloudResetPendingKey) == true ||
        prefs.getString(autoOwnerKey) != user) {
      return false;
    }
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (owner != null && owner != user) return false;
    if (prefs.getBool(privateWithdrawalPendingKey(user)) == true) return true;
    final version = SocialLocalVersion.read(prefs);
    return version == null ||
        version.digest != prefs.getString(syncedLocalKey(user));
  }

  /// Null is legacy consent: never infer an opt-in on another device.
  static Future<void> applyAutoConsent(
    SharedPreferences prefs,
    String user,
    SocialProfileDraft? profile, {
    bool invalidate = true,
    bool explicitDeviceConsent = false,
  }) async {
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (prefs.getBool(cloudResetPendingKey) == true ||
        (owner != null && owner != user)) {
      return;
    }
    if (profile?.shareLibrary != true || profile?.autoSync == false) {
      if (prefs.getString(autoOwnerKey) == user) {
        await prefs.remove(autoOwnerKey);
      }
    } else if (profile?.autoSync == true &&
        (owner == user ||
            prefs.getString(autoOwnerKey) == user ||
            explicitDeviceConsent)) {
      if (prefs.getString(autoOwnerKey) != user) {
        await prefs.setString(autoOwnerKey, user);
      }
    }
    if (invalidate) await prefs.remove(syncedLocalKey(user));
  }

  static final _syncing = <String>{};
  static const fields =
      'work_key,kind,status,favorite,title,catalog_id,platform';
  static const detailFields =
      '$fields,progress:miauboxd_social_progress(watched,total)';

  Future<dynamic> _request(
    String path,
    String user, {
    Map<String, String>? query,
    Map<String, Object>? body,
  }) async {
    final headers = await cloud.headers(expectedUser: user);
    final uri = Uri.parse('$cloudUrl/rest/v1/$path')
        .replace(queryParameters: query);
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
        'select': detailFields,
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
        'select': detailFields,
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
    bool own = false,
    int limit = pageSize,
  }) async {
    final rows = await _request(
      'miauboxd_social_activity',
      expectedUser,
      query: {
        'select':
            'id,user_id,happened_at,episode,work:miauboxd_social_works!inner($fields,author:miauboxd_social_profiles!inner(username))',
        'user_id': own ? 'eq.$expectedUser' : 'neq.$expectedUser',
        'order': 'happened_at.desc,user_id.asc,work_key.asc',
        'offset': '$offset',
        'limit': '${limit.clamp(1, pageSize)}',
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Feed inválido.');
    }
    final results = <SocialActivity>[];
    for (final raw in rows) {
      final row = raw as Map;
      final work = row['work'];
      final author = work is Map ? work['author'] : null;
      // Missing or RLS-filtered relations never yield a visible event.
      if (author is! Map || author['username'] is! String) continue;
      results.add(SocialActivity.fromJson({...row, 'author': author}));
    }
    return results;
  }

  Future<List<SocialActivity>> combinedFeed({
    required String expectedUser,
    bool own = false,
    bool friendsOnly = false,
    int offset = 0,
    int limit = pageSize,
  }) async {
    final size = limit.clamp(1, pageSize).toInt();
    final rows = await _request(
      friendsOnly && !own
          ? 'rpc/miauboxd_friend_feed_v1'
          : 'rpc/miauboxd_social_feed_v2',
      expectedUser,
      body: {'own': own, 'page_offset': offset, 'page_limit': size},
    );
    if (rows is! List || rows.length > size) {
      throw const FormatException('Feed inválido.');
    }
    return rows.map((row) => SocialActivity.fromJson(row as Map)).toList();
  }

  /// One page of what public profiles published for anyone to see. The cursor
  /// keeps the server text: the Web would lose the microseconds of a DateTime.
  Future<PublicFeedPage> publicFeed({
    required String expectedUser,
    MediaKind? kind,
    PublicFeedCursor? after,
  }) async {
    final rows = await _request(
      'rpc/miauboxd_public_feed_v1',
      expectedUser,
      body: {
        'page_limit': pageSize,
        'include_milestones': true,
        if (kind != null) 'work_kind': kind.index,
        if (after != null) ...{'before_at': after.$1, 'before_id': after.$2},
      },
    );
    if (rows is! List || rows.length > pageSize) {
      throw const FormatException('Feed da comunidade inválido.');
    }
    final last = rows.lastOrNull as Map?;
    return (
      events: rows.map((row) => SocialActivity.fromJson(row as Map)).toList(),
      next: rows.length < pageSize || last == null
          ? null
          : (last['happened_at'] as String, last['id'] as String),
    );
  }

  Future<bool> friendEventVisible(
    SocialActivity event, {
    required String expectedUser,
  }) async {
    if (event.id.isEmpty) return false;
    final rows = await _request(
      'rpc/miauboxd_friend_feed_v1',
      expectedUser,
      body: {
        'own': false,
        'page_limit': 1,
        'target_id': event.id,
        'target_type': event.eventType,
      },
    );
    if (rows is! List || rows.length != 1) return false;
    final row = SocialActivity.fromJson(rows.single as Map);
    return row.feedKey == event.feedKey &&
        row.owner == event.owner &&
        row.work.key == event.work.key;
  }

  Future<SocialActivity?> openFeedReview(
    SocialActivity event, {
    required String expectedUser,
    required bool own,
    bool friendsOnly = false,
    bool community = false,
  }) async {
    if (!event.isReview) return null;
    final rows = await _request(
      community
          ? 'rpc/miauboxd_public_feed_v1'
          : friendsOnly && !own
          ? 'rpc/miauboxd_friend_feed_v1'
          : 'rpc/miauboxd_social_feed_v2',
      expectedUser,
      body: {
        if (!community) 'own': own,
        'page_limit': 1,
        'target_id': event.id,
        'target_type': event.eventType,
      },
    );
    if (rows is! List || rows.length != 1) return null;
    final row = SocialActivity.fromJson(rows.single as Map);
    if (row.feedKey != event.feedKey ||
        row.owner != event.owner ||
        row.body == null ||
        row.body!.trim().isEmpty) {
      return null;
    }
    return row;
  }

  /// The newest local modification wins; a reconnect does not renew its date.
  /// The local SQLite library is never replaced by the social projection.
  Future<bool> sync(
    List<MediaEntry> entries, {
    required String expectedUser,
    required SharedPreferences prefs,
    bool force = false,
  }) async {
    if (prefs.getBool(cloudResetPendingKey) == true) {
      throw const CloudFailure('Saída da conta em andamento.');
    }
    final localOwner = prefs.getString(cloudLocalOwnerKey);
    if (localOwner != null && localOwner != expectedUser) {
      throw const CloudFailure(
        'Biblioteca local vinculada a outra Conta Miau.',
      );
    }
    if (!_syncing.add(expectedUser)) {
      throw const CloudFailure('Sincronização social em andamento.');
    }
    try {
      final snapshot = decodeLibrary(encodeLibrary(entries));
      final snapshotDigest = SocialLocalVersion.fingerprint(snapshot);
      final version =
          SocialLocalVersion.read(prefs) ??
          SocialLocalVersion(
            snapshotDigest,
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          );
      if (version.digest != snapshotDigest) {
        throw const CloudFailure(
          'A biblioteca mudou durante a sincronização. Tente novamente.',
        );
      }
      final profile = await SocialProfiles(cloud)
          .read(expectedUser: expectedUser);
      if (profile?.shareLibrary != true) {
        if (prefs.getString(autoOwnerKey) == expectedUser) {
          await prefs.remove(autoOwnerKey);
        }
        throw const CloudFailure('Ative o compartilhamento da biblioteca.');
      }
      if (!force && profile?.autoSync == false) {
        await prefs.remove(autoOwnerKey);
        return false;
      }
      final pending = privateWithdrawalPendingKey(expectedUser);
      if (prefs.getBool(pending) == true) {
        final withdrawn = await withdrawPrivateReviews(
          snapshot,
          expectedUser: expectedUser,
          prefs: prefs,
        );
        if (withdrawn &&
            SocialLocalVersion.read(prefs)?.digest == version.digest) {
          await prefs.remove(pending);
        }
      }
      final hidden = await SocialHiddenWorks(cloud)
          .read(expectedUser: expectedUser);
      final works = socialProjection(snapshot, hidden);
      if (works.length > 5000) {
        throw const CloudFailure('Limite social de 5.000 obras excedido.');
      }
      final progress = profile!.shareProgress
          ? socialProgressProjection(
              snapshot,
              hidden,
              includeActivity: profile.shareActivity,
            )
          : <Map<String, Object>>[];
      final reviews = profile.shareReviews
          ? socialReviewProjection(snapshot, hidden)
          : <Map<String, Object?>>[];
      if (reviews.length > 10000) {
        throw const CloudFailure(
          'Limite social de 10.000 avaliações excedido.',
        );
      }
      final encoded = jsonEncode({
        'reviews': reviews,
        'works': works,
        'progress_rows': progress,
        'modified_at': version.modifiedAt.toIso8601String(),
      });
      final payloadBytes = utf8.encode(encoded);
      if (payloadBytes.length > 1800000) {
        throw const CloudFailure('Biblioteca social muito grande.');
      }
      final digest = sha256.convert(payloadBytes).toString();
      if (!force && prefs.getString(autoOwnerKey) != expectedUser) return false;
      final key = 'social_sync_cursor:$expectedUser';
      final remote = await _request(
        'rpc/miauboxd_social_revision',
        expectedUser,
        body: {},
      );
      if (remote is! String) {
        throw const FormatException('Revisão social inválida.');
      }
      var cursor = SocialSyncCursor.decode(prefs.getString(key))
          .acknowledge(remote);
      if (!force &&
          cursor.digest == digest &&
          cursor.pendingId == null &&
          remote == cursor.revision) {
        await cursorSave(prefs, key, cursor);
        await prefs.setString(syncedLocalKey(expectedUser), version.digest);
        return true;
      }
      cursor = cursor.prepare(cursor.revision, digest);
      await cursorSave(prefs, key, cursor);
      if (!force && prefs.getString(autoOwnerKey) != expectedUser) return false;
      final result = await _request(
        'rpc/miauboxd_social_sync_v5',
        expectedUser,
        body: {
          'expected': cursor.revision,
          'request_id': cursor.pendingId!,
          'modified_at': version.modifiedAt.toIso8601String(),
          'works': works,
          'progress_rows': progress,
          'reviews': reviews,
        },
      );
      if (result is! Map ||
          result['revision'] is! String ||
          result['applied'] is! bool) {
        throw const FormatException('Resposta de sincronização inválida.');
      }
      if (result['applied'] != true) {
        // Do not adopt the winning device's revision: equal dates cannot
        // authorize this device to overwrite the remote winner.
        await cursorSave(
          prefs,
          key,
          SocialSyncCursor(revision: cursor.revision, digest: cursor.digest),
        );
        // Another device won. Retry only after a new local modification.
        await prefs.setString(syncedLocalKey(expectedUser), version.digest);
        return false;
      }
      final revision = result['revision'] as String;
      if (revision != cursor.pendingId) {
        throw const FormatException('Revisão inesperada.');
      }
      await cursorSave(
        prefs,
        key,
        SocialSyncCursor(revision: revision, digest: digest),
      );
      await prefs.setString(syncedLocalKey(expectedUser), version.digest);
      return true;
    } finally {
      _syncing.remove(expectedUser);
    }
  }

  Future<void> cursorSave(
    SharedPreferences prefs,
    String key,
    SocialSyncCursor cursor,
  ) async {
    if (!await prefs.setString(key, cursor.encode())) {
      throw const CloudFailure(
        'Não foi possível salvar a tentativa de sincronização.',
      );
    }
  }

  static String privateWithdrawalPendingKey(String user) =>
      'social_private_withdrawal_pending:$user';

  Future<bool> withdrawPrivateReviews(
    List<MediaEntry> entries, {
    required String expectedUser,
    required SharedPreferences prefs,
  }) async {
    final keys = privateSocialReviewKeys(entries);
    if (keys.isEmpty) return true;
    final version = SocialLocalVersion.read(prefs);
    if (version == null ||
        version.digest != SocialLocalVersion.fingerprint(entries)) {
      return false;
    }
    final result = await _request(
      'rpc/miauboxd_social_withdraw_reviews',
      expectedUser,
      body: {'keys': keys, 'changed_at': version.modifiedAt.toIso8601String()},
    );
    return result == true;
  }

  Future<bool> activityVisible(
    String owner,
    String key, {
    required String expectedUser,
    DateTime? at,
  }) async {
    final rows = await _request(
      'miauboxd_social_activity',
      expectedUser,
      query: {
        'select': 'work_key',
        'user_id': 'eq.$owner',
        'work_key': 'eq.$key',
        if (at != null) 'happened_at': 'eq.${at.toUtc().toIso8601String()}',
        'limit': '1',
      },
    );
    return rows is List && rows.length == 1;
  }

  Future<void> hideActivity(
    SocialActivity event, {
    required String expectedUser,
  }) async {
    if (event.owner != expectedUser) {
      throw const CloudFailure('Atividade de outra conta.');
    }
    final headers = await cloud.headers(expectedUser: expectedUser);
    final uri = Uri.parse('$cloudUrl/rest/v1/miauboxd_social_activity').replace(
      queryParameters: {
        'user_id': 'eq.$expectedUser',
        'work_key': 'eq.${event.work.key}',
        'happened_at': 'eq.${event.at.toUtc().toIso8601String()}',
      },
    );
    final response = await transport.delete(uri, headers: headers);
    await cloud.requireAccount(expectedUser: expectedUser);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
  }
}

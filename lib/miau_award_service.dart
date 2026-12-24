import 'dart:convert';

import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'integration_http.dart';
import 'miau_awards.dart';
import 'miau_award_result_model.dart';

class AwardReceipt {
  const AwardReceipt(this.workId, this.updatedAt);
  final String? workId;
  final DateTime updatedAt;

  factory AwardReceipt.fromJson(Map<String, dynamic> json) => AwardReceipt(
    json['work_id'] as String?,
    DateTime.parse(json['updated_at'] as String),
  );
}

class AwardSuggestionStatus {
  const AwardSuggestionStatus(this.title, this.state);
  final String title, state;

  String get label => switch (state) {
    'approved' => 'Aprovada',
    'rejected' => 'Não aprovada',
    _ => 'Em avaliação',
  };
}

/// Public slate and private receipt are separate, never shared in a disk cache.
class MiauAwardService {
  MiauAwardService(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));
  final MiauCloud cloud;
  final IntegrationHttp transport;

  Uri uri(String path) => Uri.parse('$cloudUrl/rest/v1/$path');
  Object? decode(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const CloudFailure('Não foi possível consultar as premiações.');
    }
    return jsonDecode(response.body);
  }

  static (DateTime, AwardEdition?)? _publicEdition;
  static Future<AwardEdition?>? _pendingEdition;

  /// Synchronous public snapshot for immediate rendering on route re-entry.
  static AwardEdition? get cachedEdition => _publicEdition?.$2;

  static void clearPublicCache() {
    _publicEdition = null;
  }

  static bool get hasFreshEdition {
    final cached = _publicEdition;
    if (cached == null) return false;
    final now = DateTime.now();
    if (now.difference(cached.$1) >= const Duration(minutes: 2)) return false;
    // Never reuse a voting state across the opening/closing boundary.
    final edition = cached.$2;
    for (final boundary in [edition?.opensAt, edition?.closesAt]) {
      if (boundary != null &&
          cached.$1.isBefore(boundary) &&
          !now.isBefore(boundary)) {
        return false;
      }
    }
    return true;
  }

  /// Only public approved slate; never store private receipts here.
  Future<AwardEdition?> current({bool force = false}) async {
    if (!force && hasFreshEdition) {
      return cachedEdition;
    }
    final pending = _pendingEdition;
    if (pending != null) return pending;
    final task = _fetchCurrent();
    _pendingEdition = task;
    try {
      final value = await task;
      _publicEdition = (DateTime.now(), value);
      return value;
    } finally {
      if (identical(_pendingEdition, task)) _pendingEdition = null;
    }
  }

  Future<AwardEdition?> _fetchCurrent() async {
    var response = await transport.post(
      uri('rpc/miauboxd_award_current_v3'),
      headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
      body: '{}',
    );
    if (response.statusCode == 404) {
      response = await transport.post(
        uri('rpc/miauboxd_award_current_v2'),
        headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
        body: '{}',
      );
    }
    final value = decode(response);
    return value == null
        ? null
        : AwardEdition.fromJson(value as Map<String, dynamic>);
  }

  Future<List<int>> publishedYears() async {
    final response = await transport.get(
      uri('miauboxd_award_publications').replace(
        queryParameters: {
          'select': 'year',
          'order': 'year.desc',
          'limit': '200',
        },
      ),
      headers: {'apikey': cloudKey},
    );
    return (decode(response) as List).map((row) => row['year'] as int).toList();
  }

  Future<AwardPublishedResults?> results(int year) async {
    Future<http.Response> fetch(String columns) => transport.get(
      uri('miauboxd_award_publications').replace(
        queryParameters: {'select': columns, 'year': 'eq.$year', 'limit': '1'},
      ),
      headers: {'apikey': cloudKey},
    );
    var response = await fetch('year,published_at,categories,book_categories');
    if (response.statusCode == 400 || response.statusCode == 404) {
      response = await fetch('year,published_at,categories');
    }
    final rows = decode(response) as List;
    return rows.isEmpty
        ? null
        : AwardPublishedResults.fromJson(rows.single as Map<String, dynamic>);
  }

  Future<String?> account() async {
    await cloud.readSession();
    return cloud.userId;
  }

  Future<AwardReceipt?> receipt(
    int year,
    AwardCategory category,
    String user,
  ) async {
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.get(
      uri('miauboxd_award_votes').replace(
        queryParameters: {
          'year': 'eq.$year',
          'category_key': 'eq.${category.key}',
          'user_id': 'eq.$user',
          'select': 'work_id,updated_at',
          'limit': '1',
        },
      ),
      headers: headers,
    );
    await cloud.requireAccount(expectedUser: user);
    final rows = decode(response) as List;
    return rows.isEmpty
        ? null
        : AwardReceipt.fromJson(rows.single as Map<String, dynamic>);
  }

  /// Private owner-only suggestions. Never reuse the public edition cache.
  Future<List<AwardSuggestionStatus>> ownSuggestions(
    int year,
    AwardCategory category,
  ) async {
    final revision = MiauCloud.localAccountRevision.value;
    final user = await account();
    if (user == null) return const [];
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.get(
      uri('miauboxd_award_suggestions').replace(
        queryParameters: {
          'year': 'eq.$year',
          'category_key': 'eq.${category.key}',
          'user_id': 'eq.$user',
          'select': 'suggested_title,moderation',
          'order': 'created_at.desc',
          'limit': '3',
        },
      ),
      headers: headers,
    );
    await cloud.requireAccount(expectedUser: user);
    if (revision != MiauCloud.localAccountRevision.value) {
      return const [];
    }
    final rows = decode(response) as List;
    return [
      for (final row in rows)
        if (row case {
          'suggested_title': final String title,
          'moderation': final String state,
        })
          AwardSuggestionStatus(title, state),
    ];
  }

  Future<bool> suggest(
    int year,
    AwardCategory category,
    String catalogId,
    String title,
    String user,
  ) async {
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.post(
      uri('rpc/miauboxd_award_suggest'),
      headers: headers,
      body: jsonEncode({
        'p_year': year,
        'p_category': category.key,
        'p_catalog_id': catalogId,
        'p_title': title,
      }),
    );
    await cloud.requireAccount(expectedUser: user);
    return decode(response) == true;
  }

  Future<AwardReceipt> vote(
    int year,
    AwardCategory category,
    String? work,
    String user,
  ) async {
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.post(
      uri('rpc/miauboxd_award_cast_vote'),
      headers: headers,
      body: jsonEncode({
        'p_year': year,
        'p_category': category.key,
        'p_work': work,
      }),
    );
    await cloud.requireAccount(expectedUser: user);
    return AwardReceipt.fromJson(decode(response) as Map<String, dynamic>);
  }

  /// Server-side admin check; always fails closed to false.
  Future<bool> isAdmin() async {
    final revision = MiauCloud.localAccountRevision.value;
    final user = await account();
    if (user == null) return false;
    try {
      final headers = await cloud.headers(expectedUser: user);
      final response = await transport.post(
        uri('rpc/miauboxd_award_is_admin'),
        headers: headers,
        body: '{}',
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }
      await cloud.requireAccount(expectedUser: user);
      if (revision != MiauCloud.localAccountRevision.value) {
        return false;
      }
      return jsonDecode(response.body) == true;
    } catch (_) {
      return false;
    }
  }

  /// Admin-only pending suggestions queue. Never cached in public edition state.
  Future<AwardModerationQueue?> pendingSuggestions({int? year}) async {
    final revision = MiauCloud.localAccountRevision.value;
    final user = await account();
    if (user == null) {
      throw const CloudFailure('Entre na Conta Miau para moderar indicações.');
    }
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.post(
      uri('rpc/miauboxd_award_pending_suggestions'),
      headers: headers,
      body: jsonEncode({'p_year': year}),
    );
    await cloud.requireAccount(expectedUser: user);
    if (revision != MiauCloud.localAccountRevision.value) {
      return null;
    }
    final value = decode(response);
    return value == null
        ? null
        : AwardModerationQueue.fromJson(value as Map<String, dynamic>);
  }

  Future<AwardModerationOutcome> moderateSuggestion({
    required int year,
    required AwardCategory category,
    required String catalogId,
    required String decision,
    String? title,
    int? releaseYear,
    String? posterUrl,
    String? workId,
  }) async {
    final user = await account();
    if (user == null) {
      throw const CloudFailure('Entre na Conta Miau para moderar indicações.');
    }
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.post(
      uri('rpc/miauboxd_award_moderate_suggestion'),
      headers: headers,
      body: jsonEncode({
        'p_year': year,
        'p_category': category.key,
        'p_catalog_id': catalogId,
        'p_decision': decision,
        'p_title': title,
        'p_release_year': releaseYear,
        'p_poster_url': posterUrl,
        'p_work_id': workId,
      }),
    );
    await cloud.requireAccount(expectedUser: user);
    final outcome = AwardModerationOutcome.fromJson(
      decode(response) as Map<String, dynamic>,
    );
    if (decision == 'approved' || decision == 'link_alias') {
      clearPublicCache();
    }
    return outcome;
  }

  Future<void> startBooksSupplement(int year) async {
    final user = await account();
    if (user == null) {
      throw const CloudFailure('Entre na Conta Miau para moderar indicações.');
    }
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.post(
      uri('rpc/miauboxd_award_start_books_supplement'),
      headers: headers,
      body: jsonEncode({'p_year': year}),
    );
    await cloud.requireAccount(expectedUser: user);
    decode(response);
    clearPublicCache();
  }

  Future<void> openBooksSupplement(int year) async {
    final user = await account();
    if (user == null) {
      throw const CloudFailure('Entre na Conta Miau para moderar indicações.');
    }
    final headers = await cloud.headers(expectedUser: user);
    final response = await transport.post(
      uri('rpc/miauboxd_award_open_books_supplement'),
      headers: headers,
      body: jsonEncode({'p_year': year}),
    );
    await cloud.requireAccount(expectedUser: user);
    decode(response);
    clearPublicCache();
  }
}

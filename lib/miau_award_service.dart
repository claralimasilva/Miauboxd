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

  Future<AwardEdition?> current() async {
    final response = await transport.post(
      uri('rpc/miauboxd_award_current'),
      headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
      body: '{}',
    );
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
    final response = await transport.get(
      uri('miauboxd_award_publications').replace(
        queryParameters: {
          'select': 'year,published_at,categories',
          'year': 'eq.$year',
          'limit': '1',
        },
      ),
      headers: {'apikey': cloudKey},
    );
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
}

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library.dart';

/// Stable across backup/restore. No title, catalog metadata or personal note.
String socialWorkKey(MediaEntry entry) =>
    sha256.convert(utf8.encode('${entry.kind.name}:${entry.id}')).toString();

class SocialHiddenWorks {
  SocialHiddenWorks(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));

  final MiauCloud cloud;
  final IntegrationHttp transport;
  static const _pageSize = 100;
  static final _keyPattern = RegExp(r'^[0-9a-f]{64}$');

  Uri _uri(Map<String, String> query) =>
      Uri.parse('$cloudUrl/rest/v1/miauboxd_social_hidden_works')
          .replace(queryParameters: query);

  void _check(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
  }

  Future<Set<String>> read({required String expectedUser}) async {
    final keys = <String>{};
    String? after;
    while (true) {
      final headers = await cloud.headers(expectedUser: expectedUser);
      final response = await transport.get(
        _uri({
          'select': 'work_key',
          'user_id': 'eq.$expectedUser',
          'order': 'work_key.asc',
          'limit': '$_pageSize',
          if (after != null) 'work_key': 'gt.$after',
        }),
        headers: headers,
      );
      await cloud.requireAccount(expectedUser: expectedUser);
      _check(response);
      final rows = jsonDecode(response.body);
      if (rows is! List || rows.length > _pageSize) {
        throw const FormatException('Lista de obras ocultas inválida.');
      }
      for (final row in rows) {
        final key = row is Map ? row['work_key'] : null;
        if (key is! String ||
            !_keyPattern.hasMatch(key) ||
            (after != null && key.compareTo(after) <= 0)) {
          throw const FormatException('Obra oculta inválida.');
        }
        keys.add(key);
        after = key;
      }
      if (rows.length < _pageSize) return keys;
    }
  }

  Future<void> setHidden(
    MediaEntry entry, {
    required String expectedUser,
    required bool hidden,
  }) async {
    final key = socialWorkKey(entry);
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = hidden
        ? await transport.post(
            _uri({'select': 'work_key'}),
            headers: headers,
            body: jsonEncode({'work_key': key}),
          )
        : await transport.delete(
            _uri({
              'select': 'work_key',
              'user_id': 'eq.$expectedUser',
              'work_key': 'eq.$key',
            }),
            headers: headers,
          );
    await cloud.requireAccount(expectedUser: expectedUser);
    // The only uniqueness constraint is (owner, work_key).
    if (hidden && response.statusCode == 409) return;
    _check(response);
  }
}

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';

class SocialProfileDraft {
  factory SocialProfileDraft({
    required String username,
    required String displayName,
    String biography = '',
  }) {
    final normalized = username.trim().toLowerCase();
    final name = displayName.trim();
    final bio = biography.trim();
    if (!RegExp(r'^[a-z0-9_]{3,24}$').hasMatch(normalized)) {
      throw const CloudFailure(
        'Use de 3 a 24 letras sem acento, números ou sublinhados.',
      );
    }
    if (name.isEmpty || name.runes.length > 60 || bio.runes.length > 280) {
      throw const CloudFailure('Nome ou biografia com tamanho inválido.');
    }
    return SocialProfileDraft._(normalized, name, bio);
  }

  const SocialProfileDraft._(this.username, this.displayName, this.biography);

  final String username;
  final String displayName;
  final String biography;

  Map<String, String> toJson() => {
    'username': username,
    'display_name': displayName,
    'biography': biography,
  };
}

/// Only explicit requests to the separate social table, never to backups.
class SocialProfiles {
  SocialProfiles(this.cloud)
    : transport = IntegrationHttp(cloud.client, const Duration(seconds: 20));

  final MiauCloud cloud;
  final IntegrationHttp transport;

  Uri _uri(String user) =>
      Uri.parse('$cloudUrl/rest/v1/miauboxd_social_profiles').replace(
        queryParameters: {
          'user_id': 'eq.$user',
          'select': 'user_id,username,display_name,biography,is_private',
        },
      );

  Future<SocialProfileDraft?> read({required String expectedUser}) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = await transport.get(_uri(expectedUser), headers: headers);
    return _readResponse(response, expectedUser);
  }

  Future<SocialProfileDraft> save(
    SocialProfileDraft profile, {
    required String expectedUser,
    required bool create,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final body = jsonEncode(profile.toJson());
    final response = create
        ? await transport.post(
            Uri.parse('$cloudUrl/rest/v1/miauboxd_social_profiles'),
            headers: headers,
            body: body,
          )
        : await transport.patch(
            _uri(expectedUser),
            headers: headers,
            body: body,
          );
    final saved = await _readResponse(response, expectedUser);
    if (saved == null) {
      throw const CloudFailure('Perfil não encontrado. Atualize a consulta.');
    }
    return saved;
  }

  Future<void> remove({required String expectedUser}) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final response = await transport.delete(
      _uri(expectedUser),
      headers: headers,
    );
    await cloud.requireAccount(expectedUser: expectedUser);
    _checkStatus(response);
  }

  void _checkStatus(http.Response response) {
    if (response.statusCode == 409) {
      throw const CloudFailure(
        'Este nome de usuário já está em uso ou o perfil já existe.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
  }

  Future<SocialProfileDraft?> _readResponse(
    http.Response response,
    String expectedUser,
  ) async {
    await cloud.requireAccount(expectedUser: expectedUser);
    _checkStatus(response);
    final rows = jsonDecode(response.body);
    if (rows is! List || rows.length > 1) {
      throw const FormatException('Resposta de perfil inválida.');
    }
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (row is! Map ||
        row['user_id'] != expectedUser ||
        row['is_private'] != true ||
        row['username'] is! String ||
        row['display_name'] is! String ||
        row['biography'] is! String) {
      throw const FormatException('Resposta de perfil inválida.');
    }
    return SocialProfileDraft(
      username: row['username'] as String,
      displayName: row['display_name'] as String,
      biography: row['biography'] as String,
    );
  }
}

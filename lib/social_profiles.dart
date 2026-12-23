import 'dart:convert';

import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'integration_http.dart';
import 'social_profile_photo.dart';

class SocialProfileDraft {
  factory SocialProfileDraft({
    required String username,
    required String displayName,
    String biography = '',
    int avatar = 0,
    String? photoPng,
    bool isPrivate = false,
    bool discoverable = true,
    bool shareActivity = true,
    bool shareReviews = true,
    bool shareProgress = true,
    bool shareLibrary = true,
    bool shareMilestones = false,
    bool? autoSync,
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
    if (avatar < 0 || avatar > 5) {
      throw const CloudFailure('Avatar inválido.');
    }
    if (photoPng != null && decodeProfilePhoto(photoPng) == null) {
      throw const CloudFailure('Foto de perfil inválida.');
    }
    return SocialProfileDraft._(
      normalized,
      name,
      bio,
      avatar,
      photoPng,
      isPrivate,
      discoverable,
      shareActivity,
      shareReviews,
      shareProgress,
      shareLibrary,
      shareMilestones,
      autoSync,
    );
  }

  const SocialProfileDraft._(
    this.username,
    this.displayName,
    this.biography,
    this.avatar,
    this.photoPng,
    this.isPrivate,
    this.discoverable,
    this.shareActivity,
    this.shareReviews,
    this.shareProgress,
    this.shareLibrary,
    this.shareMilestones,
    this.autoSync,
  );

  final String username;
  final String displayName;
  final String biography;

  final int avatar;
  final String? photoPng;
  final bool isPrivate;
  final bool discoverable;
  final bool shareActivity;
  final bool shareReviews;
  final bool shareProgress;
  final bool shareLibrary;

  /// Started and finished works in the public community feed. Off by default.
  final bool shareMilestones;
  final bool? autoSync;

  Map<String, Object> toJson({required bool create}) => {
    'username': username,
    'display_name': displayName,
    'biography': biography,
    'avatar': avatar,
    'is_private': isPrivate,
    'discoverable': discoverable,
    'share_activity': shareActivity,
    'share_reviews': shareReviews,
    'share_progress': shareProgress,
    'share_library': shareLibrary,
    'share_milestones': shareMilestones,
    if (create) 'notify_social': true,
    if (create || autoSync != null) 'auto_sync_social': autoSync ?? true,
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
          'select':
              'user_id,username,display_name,biography,avatar,is_private,discoverable,'
              'share_library,share_progress,share_reviews,share_activity,share_milestones,auto_sync_social,photo_png',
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
    bool identityOnly = false,
    bool privacyOnly = false,
    bool photoChanged = false,
  }) async {
    final headers = await cloud.headers(expectedUser: expectedUser);
    final fields = <String, Object?>{
      ...profile.toJson(create: create),
      if (photoChanged && !privacyOnly) 'photo_png': profile.photoPng,
    };
    if (!create && identityOnly) {
      fields.removeWhere(
        (key, _) => !const {
          'username',
          'display_name',
          'biography',
          'avatar',
          'photo_png',
        }.contains(key),
      );
    } else if (!create && privacyOnly) {
      fields.removeWhere(
        (key, _) => const {
          'username',
          'display_name',
          'biography',
          'avatar',
          'photo_png',
        }.contains(key),
      );
    }
    final body = jsonEncode(fields);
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
        row['is_private'] is! bool ||
        row['discoverable'] is! bool ||
        row['share_activity'] is! bool ||
        row['share_reviews'] is! bool ||
        row['share_progress'] is! bool ||
        row['share_library'] is! bool ||
        row['avatar'] is! int ||
        row['username'] is! String ||
        row['display_name'] is! String ||
        row['biography'] is! String) {
      throw const FormatException('Resposta de perfil inválida.');
    }
    return SocialProfileDraft(
      username: row['username'] as String,
      displayName: row['display_name'] as String,
      biography: row['biography'] as String,
      avatar: row['avatar'] as int,
      photoPng:
          row['photo_png'] is String &&
              decodeProfilePhoto(row['photo_png'] as String) != null
          ? row['photo_png'] as String
          : null,
      isPrivate: row['is_private'] as bool,
      discoverable: row['discoverable'] as bool,
      shareActivity: row['share_activity'] as bool,
      shareReviews: row['share_reviews'] as bool,
      shareProgress: row['share_progress'] as bool,
      shareLibrary: row['share_library'] as bool,
      shareMilestones: row['share_milestones'] == true,
      autoSync: row['auto_sync_social'] as bool?,
    );
  }
}

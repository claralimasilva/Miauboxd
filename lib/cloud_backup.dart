import 'app_failure.dart';
import 'dart:convert';
import 'integration_http.dart';
import 'integration_credential_backup.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'library.dart';
import 'library_backup.dart';
import 'collections.dart';
import 'miau_rewards.dart';
import 'miau_oauth_client.dart';

const cloudUrl = 'https://gpdlrimrskohvgcanuod.supabase.co';
const cloudKey = 'sb_publishable_s_rss8MaInl5RhnhbaltRQ_ey0oqBMM';
const cloudApp = 'miauboxd';
const cloudStringKeys = [
  'media_collections_v1',
  'miau_goals_v1',
  'miau_rewards_unlocked_v1',
];
const cloudListKeys = ['miau_completed_goals_v1', 'library_pinned_ids'];

class CloudFailure implements Exception {
  const CloudFailure(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => message;
}

class CloudSnapshot {
  const CloudSnapshot(this.revision, this.payload);
  final int revision;
  final Map<String, dynamic> payload;
}

Map<String, dynamic> cloudPayload(
  List<MediaEntry> entries,
  SharedPreferences prefs,
) => {
  'library': jsonDecode(LibraryBackup.encode(entries)),
  'preferences': {
    for (final key in cloudStringKeys)
      if (prefs.getString(key) != null) key: prefs.getString(key),
    for (final key in cloudListKeys)
      if (prefs.getStringList(key) != null) key: prefs.getStringList(key),
  },
};
List<MediaEntry> validateCloudPayload(Map<String, dynamic> payload) {
  final library = payload['library'];
  if (library is! Map || library.containsKey('credentials')) {
    throw const FormatException('Backup inválido.');
  }
  final entries = LibraryBackup.decode(jsonEncode(library));
  final extras = payload['preferences'];
  if (extras is! Map) throw const FormatException('Preferências inválidas.');
  for (final key in cloudStringKeys) {
    final value = extras[key];
    if (value == null) continue;
    if (value is! String) {
      throw const FormatException('Preferências inválidas.');
    }
    if (key == 'media_collections_v1') {
      decodeCollections(value);
    } else if (key == 'miau_goals_v1') {
      for (final row in jsonDecode(value) as List) {
        MiauGoal.fromJson(row as Map<String, dynamic>);
      }
    } else {
      final map = jsonDecode(value);
      if (map is! Map || map.values.any((v) => v is! String)) {
        throw const FormatException('Medalhas inválidas.');
      }
    }
  }
  for (final key in cloudListKeys) {
    final value = extras[key];
    if (value != null && (value is! List || value.any((v) => v is! String))) {
      throw const FormatException('Preferências inválidas.');
    }
  }
  return entries;
}

Future<void> restoreCloudExtras(
  Map<String, dynamic> payload,
  SharedPreferences prefs,
) async {
  validateCloudPayload(payload);
  final extras = payload['preferences'] as Map;
  for (final key in cloudStringKeys) {
    final value = extras[key];
    final ok = value is String
        ? await prefs.setString(key, value)
        : await prefs.remove(key);
    if (!ok) {
      throw const CloudFailure(
        'Não foi possível restaurar todas as preferências.',
      );
    }
  }
  for (final key in cloudListKeys) {
    final value = extras[key];
    final ok = value is List
        ? await prefs.setStringList(key, value.cast<String>())
        : await prefs.remove(key);
    if (!ok) {
      throw const CloudFailure(
        'Não foi possível restaurar todas as preferências.',
      );
    }
  }
}

class MiauCloud {
  MiauCloud(this.client, {FlutterSecureStorage? secure, MiauOAuthClient? oauth})
    : secure = secure ?? const FlutterSecureStorage(),
      oauth = oauth ?? configuredMiauOAuth(client);

  static MiauOAuthClient? configuredMiauOAuth(http.Client client) {
    const enabled = kIsWeb
        ? bool.fromEnvironment('MIAU_OAUTH_WEB_ENABLED')
        : bool.fromEnvironment('MIAU_OAUTH_ENABLED');
    // Public Android client registered in the shared Miau Auth project.
    // Web requires a distinct client and explicit build-time settings.
    const id = kIsWeb
        ? String.fromEnvironment('MIAU_OAUTH_WEB_CLIENT_ID')
        : String.fromEnvironment('MIAU_OAUTH_CLIENT_ID', defaultValue: '47128ba6-85fd-4eae-b1b3-fba54ce7138a');
    const redirect = kIsWeb
        ? 'https://claralimasilva.github.io/Miauboxd/'
        : String.fromEnvironment('MIAU_OAUTH_REDIRECT', defaultValue: 'https://miau-conta.vercel.app/callback/miauboxd');
    if (!enabled || id.isEmpty || redirect.isEmpty) return null;
    if (kIsWeb && (id == '47128ba6-85fd-4eae-b1b3-fba54ce7138a' ||
        !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}
    final uri = Uri.tryParse(redirect);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.path.isEmpty ||
        uri.path == '/' ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return MiauOAuthClient(
      client,
      clientId: id,
      redirectUri: uri,
      projectUrl: Uri.parse(cloudUrl),
      publishableKey: cloudKey,
    );
  }

  // Injected only by a verified platform adapter after deployment checks.
  final MiauOAuthClient? oauth;
  static const oauthPendingKey = 'miauboxd_oauth_pending_v1';
  static bool _oauthCompleting = false;

  Future<Uri> beginOAuth() async {
    final configured = oauth;
    if (configured == null || _oauthCompleting) {
      throw const CloudFailure('Acesso central ainda indisponível.');
    }
    await readSession();
    if (session != null) {
      throw const CloudFailure(
        'Saia da conta atual antes de entrar novamente.',
      );
    }
    final attempt = configured.begin();
    await secure.write(
      key: oauthPendingKey,
      value: jsonEncode(configured.pendingRecord(attempt)),
    );
    return attempt.authorizationUri;
  }

  Future<void> cancelOAuth() => secure.delete(key: oauthPendingKey);

  Future<void> completeOAuth(Uri callback) async {
    final configured = oauth;
    if (configured == null || _oauthCompleting) {
      throw const CloudFailure('Solicitação de acesso indisponível.');
    }
    _oauthCompleting = true;
    try {
      await readSession();
      final raw = await secure.read(key: oauthPendingKey);
      if (session != null || raw == null) {
        throw const CloudFailure('Solicitação de acesso inválida.');
      }
      final attempt = configured.restorePending(jsonDecode(raw));
      // Remove the verifier before exchange; retain only a cancellation marker.
      final marker = jsonEncode({
        'completing': attempt.authorizationUri.queryParameters['state'],
      });
      await secure.write(key: oauthPendingKey, value: marker);
      try {
        final data = await configured.complete(attempt, callback);
        await readSession();
        if (session != null ||
            await secure.read(key: oauthPendingKey) != marker) {
          throw const CloudFailure('A solicitação de acesso mudou.');
        }
        await _save(data);
      } finally {
        if (await secure.read(key: oauthPendingKey) == marker) {
          await cancelOAuth();
        }
      }
    } on MiauOAuthFailure catch (error) {
      throw CloudFailure(error.message);
    } on FormatException {
      throw const CloudFailure('Solicitação de acesso inválida.');
    } finally {
      _oauthCompleting = false;
    }
  }

  final http.Client client;
  final FlutterSecureStorage secure;
  static const sessionKey = 'miauboxd_cloud_session_v1';
  Map<String, dynamic>? session;
  String? get userId => (session?['user'] as Map?)?['id'] as String?;
  String? get email => (session?['user'] as Map?)?['email'] as String?;
  static bool _validSession(Object? value) {
    if (value is! Map<String, dynamic>) return false;
    final user = value['user'];
    return user is Map &&
        user['id'] is String &&
        (user['id'] as String).isNotEmpty &&
        (user['email'] == null || user['email'] is String) &&
        value['access_token'] is String &&
        (value['access_token'] as String).isNotEmpty &&
        value['refresh_token'] is String &&
        (value['refresh_token'] as String).isNotEmpty;
  }

  Future<void> readSession() async {
    final raw = await secure.read(key: sessionKey);
    session = null;
    if (raw == null) return;
    try {
      final value = jsonDecode(raw);
      if (_validSession(value)) {
        session = value as Map<String, dynamic>;
      }
    } on FormatException {
      // Invalid local session requires sign-in, not access to backups.
    }
  }

  Future<String> requireAccount({String? expectedUser}) async {
    await readSession();
    final user = userId;
    if (user == null || (expectedUser != null && user != expectedUser)) {
      throw const CloudFailure(
        'A conta mudou ou foi desconectada. Entre novamente.',
      );
    }
    return user;
  }

  Future<void> _save(Map<String, dynamic> data) async {
    if (!_validSession(data)) {
      throw const CloudFailure('Confirme seu e-mail antes de entrar.');
    }
    final expiry = data['expires_in'];
    final seconds = expiry is num && expiry.isFinite && expiry > 0
        ? expiry.clamp(1, 86400).toInt()
        : 3600;
    data['local_expiry'] =
        DateTime.now().millisecondsSinceEpoch + seconds * 1000;
    await cancelOAuth();
    await secure.write(key: sessionKey, value: jsonEncode(data));
    session = data;
  }

  Future<Map<String, dynamic>> _auth(
    String path,
    Map<String, dynamic> body, {
    Map<String, String>? query,
  }) async {
    final response = await IntegrationHttp(client, const Duration(seconds: 20))
        .post(
          Uri.parse('$cloudUrl/auth/v1/$path').replace(queryParameters: query),
          headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String? code;
      try {
        final error = jsonDecode(response.body);
        if (error is Map && error['error_code'] is String) {
          code = error['error_code'] as String;
        }
      } on FormatException {
        // Some gateways return a non-JSON error response.
      }
      throw CloudFailure(
        AppFailure.message(
          response.statusCode == 400 || response.statusCode == 422
              ? FailureKind.authentication
              : AppFailure.fromStatus(response.statusCode, account: true),
        ),
        code: code,
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> signIn(String email, String password) async => _save(
    await _auth(
      'token',
      {'email': email, 'password': password},
      query: {'grant_type': 'password'},
    ),
  );
  Future<bool> signUp(String email, String password) async {
    final data = await _auth('signup', {'email': email, 'password': password});
    if (data['access_token'] == null) return false;
    await _save(data);
    return true;
  }

  /// Confirm the initial signup, then persist only the verified session.
  Future<void> confirmSignup(String email, String code) async {
    if (!RegExp(r'^\d{6,10}$').hasMatch(code)) {
      throw const CloudFailure('Confira o código recebido por e-mail.');
    }
    final data = await _auth('verify', {
      'email': email,
      'token': code,
      'type': 'signup',
    });
    if (!_validSession(data) ||
        (data['user'] as Map)['email']?.toString().toLowerCase() !=
            email.toLowerCase()) {
      throw const CloudFailure('Código de confirmação inválido.');
    }
    await _save(data);
  }

  Future<void> resendSignup(String email) async {
    await _auth('resend', {'email': email, 'type': 'signup'});
  }

  Future<void> requestRecovery(String email) async {
    final response = await IntegrationHttp(client, const Duration(seconds: 20))
        .post(
          Uri.parse('$cloudUrl/auth/v1/recover'),
          headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
          body: jsonEncode({'email': email}),
        );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
  }

  /// Recovery credentials are transient: never replace a persisted session
  /// with the recovery token, or upload a library during password reset.
  Future<void> resetPassword(String email, String code, String password) async {
    if (password.length < 8 || !RegExp(r'^\d{6,10}$').hasMatch(code)) {
      throw const CloudFailure(
        'Confira o código e a nova senha (mínimo 8 caracteres).',
      );
    }
    final data = await _auth('verify', {
      'email': email,
      'token': code,
      'type': 'recovery',
    });
    if (!_validSession(data) ||
        (data['user'] as Map)['email']?.toString().toLowerCase() !=
            email.toLowerCase()) {
      throw const CloudFailure('Código de recuperação inválido.');
    }
    final request = http.Request('PUT', Uri.parse('$cloudUrl/auth/v1/user'))
      ..headers.addAll({
        'apikey': cloudKey,
        'Authorization': 'Bearer ${data['access_token']}',
        'Content-Type': 'application/json',
      })
      ..body = jsonEncode({'password': password});
    final transport = IntegrationHttp(client, const Duration(seconds: 20));
    final response = await transport.read(await transport.send(request));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
  }

  Future<void> signOut() async {
    await cancelOAuth();
    await secure.delete(key: sessionKey);
    session = null;
  }

  Future<Map<String, String>> headers({String? expectedUser}) async {
    final user = await requireAccount(expectedUser: expectedUser);
    final oauthId = session!['oauth_client_id'];
    final configured = oauth;
    if (oauthId != null &&
        (configured == null || oauthId != configured.clientId)) {
      throw const CloudFailure('Acesso central indisponível. Entre novamente.');
    }
    final expiry = session!['local_expiry'];
    if (expiry is! num ||
        !expiry.isFinite ||
        expiry < DateTime.now().millisecondsSinceEpoch + 60000) {
      final token = session!['refresh_token'];
      final Map<String, dynamic> refreshed;
      if (oauthId != null && configured != null) {
        try {
          refreshed = await configured.refresh(
            token as String,
            expectedUser: user,
          );
        } on MiauOAuthFailure catch (error) {
          throw CloudFailure(error.message);
        }
      } else {
        refreshed = await _auth(
          'token',
          {'refresh_token': token},
          query: {'grant_type': 'refresh_token'},
        );
      }
      // Do not restore a session that was disconnected or replaced
      // while its refresh request was in flight.
      await requireAccount(expectedUser: user);
      if (session!['refresh_token'] != token ||
          session!['oauth_client_id'] != oauthId ||
          refreshed['oauth_client_id'] != oauthId ||
          !_validSession(refreshed) ||
          (refreshed['user'] as Map)['id'] != user) {
        throw const CloudFailure('A sessão mudou. Tente novamente.');
      }
      await _save(refreshed);
    }
    return {
      'apikey': cloudKey,
      'Authorization': 'Bearer ${session!['access_token']}',
      'Content-Type': 'application/json',
      'Prefer': 'return=representation',
    };
  }

  Uri _uri(String user, {int? revision}) =>
      Uri.parse('$cloudUrl/rest/v1/miau_backups').replace(
        queryParameters: {
          'user_id': 'eq.$user',
          'app_id': 'eq.$cloudApp',
          if (revision != null) 'revision': 'eq.$revision',
        },
      );
  Future<CloudSnapshot?> fetch({String? expectedUser}) async {
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = await IntegrationHttp(
      client,
      const Duration(seconds: 25),
    ).get(_uri(user), headers: h);
    if (response.statusCode != 200) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    final rows = jsonDecode(response.body) as List;
    if (rows.isEmpty) return null;
    final row = rows.single as Map;
    return CloudSnapshot(
      row['revision'] as int,
      Map<String, dynamic>.from(row['payload'] as Map),
    );
  }

  Future<int> upload(
    Map<String, dynamic> payload, {
    required int? expectedRevision,
    String? expectedUser,
  }) async {
    validateCloudPayload(payload);
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = expectedRevision == null
        ? await IntegrationHttp(client, const Duration(seconds: 30)).post(
            Uri.parse('$cloudUrl/rest/v1/miau_backups'),
            headers: h,
            body: jsonEncode({
              'user_id': user,
              'app_id': cloudApp,
              'payload': payload,
            }),
          )
        : await IntegrationHttp(client, const Duration(seconds: 30)).patch(
            _uri(user, revision: expectedRevision),
            headers: h,
            body: jsonEncode({'payload': payload}),
          );
    if (response.statusCode == 409) {
      throw const CloudFailure(
        'Outro dispositivo alterou o backup. Consulte a nuvem novamente.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    final rows = jsonDecode(response.body) as List;
    if (rows.isEmpty) {
      throw const CloudFailure(
        'O backup mudou em outro dispositivo. Nenhum dado foi sobrescrito.',
      );
    }
    return (rows.single as Map)['revision'] as int;
  }

  Future<void> deleteAccount(String password, {String? expectedUser}) async {
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = await IntegrationHttp(client, const Duration(seconds: 30))
        .post(
          Uri.parse('$cloudUrl/functions/v1/delete-miau-account'),
          headers: h,
          body: jsonEncode({
            'confirm': 'EXCLUIR CONTA MIAU',
            'password': password,
          }),
        );
    if (response.statusCode != 200) {
      throw const CloudFailure(
        'Não foi possível excluir a conta. Confira sua senha e conexão.',
      );
    }
    await requireAccount(expectedUser: user);
    await signOut();
  }

  Future<void> delete(int revision, {String? expectedUser}) async {
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = await IntegrationHttp(
      client,
      const Duration(seconds: 20),
    ).delete(_uri(user, revision: revision), headers: h);
    if (response.statusCode != 200 ||
        (jsonDecode(response.body) as List).isEmpty) {
      throw const CloudFailure('O backup mudou ou não pôde ser excluído.');
    }
  }
}

const cloudAutoKey = 'miauboxd_cloud_auto_v1';
const cloudStatusKey = 'miauboxd_cloud_status_v1';
String cloudDigest(Map<String, dynamic> payload) {
  final library = Map<String, dynamic>.from(payload['library'] as Map)
    ..remove('exportedAt');
  return sha256
      .convert(
        utf8.encode(
          jsonEncode(
            canonicalCloudValue({
              'library': library,
              'preferences': payload['preferences'],
            }),
          ),
        ),
      )
      .toString();
}

String cloudRevisionKey(String user) => 'miauboxd_cloud_revision_$user';
String cloudDigestKey(String user) => 'miauboxd_cloud_digest_$user';
Future<void> recordCloudSync(
  SharedPreferences prefs,
  String user,
  int revision,
  Map<String, dynamic> payload,
) async {
  await prefs.setInt(cloudRevisionKey(user), revision);
  await prefs.setString(cloudDigestKey(user), cloudDigest(payload));
  await prefs.setString(cloudBaseKey(user), jsonEncode(payload));
}

const cloudLocalOwnerKey = 'miauboxd_cloud_local_owner_v1';
String cloudFirstBackupKey(String user) => 'miauboxd_cloud_first_backup_$user';

enum FirstCloudBackup { saved, alreadySaved, remoteExists, otherOwner }

/// Called only after explicit sign-in/signup consent. Create-only protects
/// existing backups and concurrent first logins. Never restores local data.
Future<FirstCloudBackup> preserveFirstCloudBackup(
  MiauCloud cloud,
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  required String user,
}) async {
  await cloud.requireAccount(expectedUser: user);
  final owner = prefs.getString(cloudLocalOwnerKey);
  if (owner != null && owner != user) return FirstCloudBackup.otherOwner;
  if (prefs.getBool(cloudFirstBackupKey(user)) == true) {
    return FirstCloudBackup.alreadySaved;
  }
  // Bind this local library before any upload; a later login to another
  // account must not silently copy it. Failed writes remain retryable.
  if (!await prefs.setString(cloudLocalOwnerKey, user)) {
    throw const CloudFailure('Não foi possível proteger a vinculação local.');
  }
  final payload = cloudPayload(entries, prefs);
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote != null) {
    if (cloudDigest(remote.payload) == cloudDigest(payload)) {
      await recordCloudSync(prefs, user, remote.revision, payload);
      await prefs.setBool(cloudFirstBackupKey(user), true);
      return FirstCloudBackup.alreadySaved;
    }
    // No blind overwrite, including an existing backup on another device.
    return FirstCloudBackup.remoteExists;
  }
  final revision = await cloud.upload(
    payload,
    expectedRevision: null,
    expectedUser: user,
  );
  await cloud.requireAccount(expectedUser: user);
  await recordCloudSync(prefs, user, revision, payload);
  await prefs.setBool(cloudFirstBackupKey(user), true);
  return FirstCloudBackup.saved;
}

const cloudResetPendingKey = 'miauboxd_logout_reset_pending';

/// Save only when the existing revision is known, or when the cloud is empty.
/// Never overwrite a divergent backup merely because the user is signing out.
Future<void> protectBeforeLogout(
  MiauCloud cloud,
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  required String user,
}) async {
  await cloud.requireAccount(expectedUser: user);
  final owner = prefs.getString(cloudLocalOwnerKey);
  if (owner != null && owner != user) {
    throw const CloudFailure(
      'Esta biblioteca pertence a outra conta. Resolva a vinculação antes de sair.',
    );
  }
  final payload = cloudPayload(entries, prefs);
  final digest = cloudDigest(payload);
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote != null) {
    validateCloudPayload(remote.payload);
    final knownDigest = prefs.getString(cloudDigestKey(user));
    final knownRevision = prefs.getInt(cloudRevisionKey(user));
    if (cloudDigest(remote.payload) == digest ||
        (knownDigest != null && knownDigest == digest) ||
        (prefs.getBool(cloudResetPendingKey) == true && entries.isEmpty)) {
      return;
    }
    if (knownRevision != remote.revision || knownDigest == null) {
      throw const CloudFailure(
        'Existem dados diferentes na nuvem. Use Mesclar dispositivos antes de sair.',
      );
    }
  } else if (prefs.getBool(cloudResetPendingKey) == true) {
    throw const CloudFailure(
      'Não foi possível encontrar o backup protegido. Não limpe os dados restantes.',
    );
  }
  final revision = await cloud.upload(
    payload,
    expectedRevision: remote?.revision,
    expectedUser: user,
  );
  await cloud.requireAccount(expectedUser: user);
  // Confirm that the stored copy is actually readable before clearing locally.
  final saved = await cloud.fetch(expectedUser: user);
  if (saved == null ||
      saved.revision != revision ||
      cloudDigest(saved.payload) != digest) {
    throw const CloudFailure(
      'Não foi possível confirmar o backup. Os dados locais foram mantidos.',
    );
  }
}

bool emptyAccountLibrary(List<MediaEntry> entries, SharedPreferences prefs) {
  if (entries.isNotEmpty) return false;
  for (final key in cloudStringKeys) {
    final raw = prefs.getString(key);
    if (raw != null && raw != '[]' && raw != '{}' && raw.isNotEmpty) {
      return false;
    }
  }
  return cloudListKeys.every((key) => (prefs.getStringList(key) ?? []).isEmpty);
}

/// Restore only into a genuinely empty device. Existing offline data must
/// follow the explicit first-backup/merge flow.
Future<bool> restoreEmptyAccount(
  MiauCloud cloud,
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  required String user,
  required Future<bool> Function(List<MediaEntry>) restore,
}) async {
  final owner = prefs.getString(cloudLocalOwnerKey);
  if ((owner != null && owner != user) ||
      !emptyAccountLibrary(entries, prefs)) {
    return false;
  }
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote == null) return false;
  final next = validateCloudPayload(remote.payload);
  if (!emptyAccountLibrary(entries, prefs)) return false;
  if (!await prefs.setString(cloudLocalOwnerKey, user)) {
    throw const CloudFailure('Não foi possível vincular a biblioteca.');
  }
  if (!await restore(next)) {
    throw const CloudFailure(
      'Não foi possível restaurar o backup. Tente novamente.',
    );
  }
  await restoreCloudExtras(remote.payload, prefs);
  await recordCloudSync(prefs, user, remote.revision, remote.payload);
  await prefs.setBool(cloudFirstBackupKey(user), true);
  await prefs.remove(cloudResetPendingKey);
  return true;
}

/// Account-owned preferences only; preserve device theme and catalog keys.
Future<void> clearAccountPreferences(SharedPreferences prefs) async {
  final keys = prefs
      .getKeys()
      .where(
        (key) =>
            cloudStringKeys.contains(key) ||
            cloudListKeys.contains(key) ||
            const {
              'library_v1',
              'release_calendar',
              'release_muted',
              'social_local_library_version',
              'social_sync_device_owner',
              'steam_last_sync',
              'steam_achievement_pending',
              'psn_last_sync',
              'psn_last_full_sync',
              'miauboxd_cloud_local_owner_v1',
              'miauboxd_cloud_auto_v1',
              'miauboxd_cloud_status_v1',
            }.contains(key) ||
            key.startsWith('miauboxd_cloud_revision_') ||
            key.startsWith('miauboxd_cloud_digest_') ||
            key.startsWith('miauboxd_cloud_base_') ||
            key.startsWith('miauboxd_cloud_first_backup_') ||
            key.startsWith('social_sync_cursor:') ||
            key.startsWith('social_sync_conflict:') ||
            key.startsWith('social_private_withdrawal_pending:') ||
            key.startsWith('steam_full_sync:'),
      )
      .toList();
  for (final key in keys) {
    if (!await prefs.remove(key)) {
      throw const CloudFailure(
        'Não foi possível limpar todos os dados locais. Tente novamente.',
      );
    }
  }
}

bool cloudOperationBusy = false;
Future<void> automaticCloudBackup(
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  Future<bool> Function(Map<String, dynamic>, String)? applyRemote,
}) async {
  if (cloudOperationBusy ||
      prefs.getBool(cloudResetPendingKey) == true ||
      !(prefs.getBool(cloudAutoKey) ?? false)) {
    return;
  }
  cloudOperationBusy = true;
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    final user = cloud.userId;
    if (user == null) return;
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (owner != null && owner != user) {
      await prefs.setBool(cloudAutoKey, false);
      return;
    }
    final payload = cloudPayload(entries, prefs);
    final localDigest = cloudDigest(payload);
    final knownRevision = prefs.getInt(cloudRevisionKey(user));
    final knownDigest = prefs.getString(cloudDigestKey(user));
    final remote = await cloud.fetch(expectedUser: user);
    await cloud.requireAccount(expectedUser: user);
    if (remote != null &&
        knownRevision != null &&
        remote.revision != knownRevision &&
        localDigest == knownDigest &&
        applyRemote != null) {
      validateCloudPayload(remote.payload);
      if (await applyRemote(remote.payload, localDigest)) {
        await recordCloudSync(prefs, user, remote.revision, remote.payload);
        await prefs.setString(cloudLocalOwnerKey, user);
        await IntegrationCredentialBackup(cloud).sync(user, prefs);
        await prefs.setString(cloudStatusKey, 'Alterações da nuvem recebidas.');
        return;
      }
    }
    if (remote?.revision != knownRevision ||
        (remote != null && knownRevision == null)) {
      await prefs.setString(
        cloudStatusKey,
        'Há alterações na nuvem. Abra Conta e backup para resolver.',
      );
      return;
    }
    if (remote == null && knownRevision == null) {
      await prefs.setString(
        cloudStatusKey,
        'Envie o primeiro backup manualmente.',
      );
      return;
    }
    if (localDigest == knownDigest) {
      await prefs.setString(cloudLocalOwnerKey, user);
      await IntegrationCredentialBackup(cloud).sync(user, prefs);
      return;
    }
    final revision = await cloud.upload(
      payload,
      expectedRevision: knownRevision,
      expectedUser: user,
    );
    await cloud.requireAccount(expectedUser: user);
    await recordCloudSync(prefs, user, revision, payload);
    await prefs.setString(cloudLocalOwnerKey, user);
    await IntegrationCredentialBackup(cloud).sync(user, prefs);
    await prefs.setString(cloudStatusKey, 'Backup automático atualizado.');
  } catch (_) {
    await prefs.setString(
      cloudStatusKey,
      'Backup pendente. Tentaremos novamente quando abrir o app.',
    );
  } finally {
    client.close();
    cloudOperationBusy = false;
  }
}

Object? canonicalCloudValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: canonicalCloudValue(value[key])};
  }
  if (value is List) return value.map(canonicalCloudValue).toList();
  return value;
}

String cloudBaseKey(String user) => 'miauboxd_cloud_base_$user';
String cloudValue(Object? value) => jsonEncode(canonicalCloudValue(value));

class CloudMergePlan {
  const CloudMergePlan(this.local, this.remote, {this.base});
  final Map<String, dynamic> local, remote;
  final Map<String, dynamic>? base;
  List<MediaEntry> get localEntries => validateCloudPayload(local);
  List<MediaEntry> get remoteEntries => validateCloudPayload(remote);
  Map<String, dynamic> rows(Map<String, dynamic>? payload, String group) {
    if (payload == null) return {};
    if (group == 'works') {
      return {for (final e in validateCloudPayload(payload)) e.id: e.toJson()};
    }
    final prefs = payload['preferences'] as Map;
    if (group == 'miau_rewards_unlocked_v1') {
      return Map<String, dynamic>.from(
        jsonDecode(prefs[group] as String? ?? '{}') as Map,
      );
    }
    if (cloudListKeys.contains(group)) {
      return {
        for (final id in (prefs[group] as List? ?? [])) id as String: true,
      };
    }
    return {
      for (final row in (jsonDecode(prefs[group] as String? ?? '[]') as List))
        (row as Map)['id'] as String: row,
    };
  }

  static const groups = ['works', ...cloudStringKeys, ...cloudListKeys];
  String key(String group, String id) => '$group/$id';
  bool equal(Object? a, Object? b) => cloudValue(a) == cloudValue(b);
  List<String> get conflicts {
    final result = <String>[];
    for (final group in groups) {
      final l = rows(local, group),
          r = rows(remote, group),
          b = rows(base, group);
      for (final id in {...l.keys, ...r.keys, ...b.keys}) {
        if (equal(l[id], r[id])) continue;
        if (base == null && (l[id] == null || r[id] == null)) continue;
        if (base != null && (equal(l[id], b[id]) || equal(r[id], b[id]))) {
          continue;
        }
        result.add(group == 'works' ? id : key(group, id));
      }
    }
    return result;
  }

  String label(String conflict) {
    for (final group in groups) {
      final prefix = '$group/';
      if (group != 'works' && !conflict.startsWith(prefix)) continue;
      final id = group == 'works'
          ? conflict
          : conflict.substring(prefix.length);
      final l = rows(local, group), r = rows(remote, group);
      if (!l.containsKey(id) && !r.containsKey(id)) continue;
      final row = l[id] ?? r[id];
      final title = row is Map
          ? (row['title'] ?? row['name'] ?? id).toString()
          : id;
      final kind = group == 'works'
          ? 'Obra'
          : group == 'media_collections_v1'
          ? 'Coleção'
          : group == 'miau_goals_v1'
          ? 'Meta ou desafio'
          : 'Registro';
      return '$kind: $title${l[id] == null
          ? ' (excluído neste aparelho)'
          : r[id] == null
          ? ' (excluído na nuvem)'
          : ''}';
    }
    return conflict;
  }

  Map<String, dynamic> resolve(
    Set<String> preferRemote, {
    required bool remotePreferences,
  }) {
    final preferences = <String, dynamic>{};
    final entries = <MediaEntry>[];
    for (final group in groups) {
      final l = rows(local, group),
          r = rows(remote, group),
          b = rows(base, group);
      final merged = <String, dynamic>{};
      for (final id in {...l.keys, ...r.keys, ...b.keys}) {
        final a = l[id], z = r[id], old = b[id];
        final Object? chosen;
        if (equal(a, z)) {
          chosen = a;
        } else if (base != null && equal(a, old)) {
          chosen = z;
        } else if (base != null && equal(z, old)) {
          chosen = a;
        } else if (base == null && (a == null || z == null)) {
          chosen = a ?? z;
        } else {
          chosen =
              preferRemote.contains(group == 'works' ? id : key(group, id)) ||
                  (remotePreferences && group != 'works')
              ? z
              : a;
        }
        if (chosen != null) merged[id] = chosen;
      }
      if (group == 'works') {
        entries.addAll(
          merged.values.map(
            (e) => MediaEntry.fromJson(Map<String, dynamic>.from(e as Map)),
          ),
        );
      } else if (cloudListKeys.contains(group)) {
        preferences[group] = merged.keys.toList();
      } else if (group == 'miau_rewards_unlocked_v1') {
        preferences[group] = jsonEncode(merged);
      } else {
        preferences[group] = jsonEncode(merged.values.toList());
      }
    }
    final result = <String, dynamic>{
      'library': jsonDecode(LibraryBackup.encode(entries)),
      'preferences': preferences,
    };
    validateCloudPayload(result);
    return result;
  }
}
).hasMatch(id))) return null;
    final uri = Uri.tryParse(redirect);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.path.isEmpty ||
        uri.path == '/' ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return MiauOAuthClient(
      client,
      clientId: id,
      redirectUri: uri,
      projectUrl: Uri.parse(cloudUrl),
      publishableKey: cloudKey,
    );
  }

  // Injected only by a verified platform adapter after deployment checks.
  final MiauOAuthClient? oauth;
  static const oauthPendingKey = 'miauboxd_oauth_pending_v1';
  static bool _oauthCompleting = false;

  Future<Uri> beginOAuth() async {
    final configured = oauth;
    if (configured == null || _oauthCompleting) {
      throw const CloudFailure('Acesso central ainda indisponível.');
    }
    await readSession();
    if (session != null) {
      throw const CloudFailure(
        'Saia da conta atual antes de entrar novamente.',
      );
    }
    final attempt = configured.begin();
    await secure.write(
      key: oauthPendingKey,
      value: jsonEncode(configured.pendingRecord(attempt)),
    );
    return attempt.authorizationUri;
  }

  Future<void> cancelOAuth() => secure.delete(key: oauthPendingKey);

  Future<void> completeOAuth(Uri callback) async {
    final configured = oauth;
    if (configured == null || _oauthCompleting) {
      throw const CloudFailure('Solicitação de acesso indisponível.');
    }
    _oauthCompleting = true;
    try {
      await readSession();
      final raw = await secure.read(key: oauthPendingKey);
      if (session != null || raw == null) {
        throw const CloudFailure('Solicitação de acesso inválida.');
      }
      final attempt = configured.restorePending(jsonDecode(raw));
      // Remove the verifier before exchange; retain only a cancellation marker.
      final marker = jsonEncode({
        'completing': attempt.authorizationUri.queryParameters['state'],
      });
      await secure.write(key: oauthPendingKey, value: marker);
      try {
        final data = await configured.complete(attempt, callback);
        await readSession();
        if (session != null ||
            await secure.read(key: oauthPendingKey) != marker) {
          throw const CloudFailure('A solicitação de acesso mudou.');
        }
        await _save(data);
      } finally {
        if (await secure.read(key: oauthPendingKey) == marker) {
          await cancelOAuth();
        }
      }
    } on MiauOAuthFailure catch (error) {
      throw CloudFailure(error.message);
    } on FormatException {
      throw const CloudFailure('Solicitação de acesso inválida.');
    } finally {
      _oauthCompleting = false;
    }
  }

  final http.Client client;
  final FlutterSecureStorage secure;
  static const sessionKey = 'miauboxd_cloud_session_v1';
  Map<String, dynamic>? session;
  String? get userId => (session?['user'] as Map?)?['id'] as String?;
  String? get email => (session?['user'] as Map?)?['email'] as String?;
  static bool _validSession(Object? value) {
    if (value is! Map<String, dynamic>) return false;
    final user = value['user'];
    return user is Map &&
        user['id'] is String &&
        (user['id'] as String).isNotEmpty &&
        (user['email'] == null || user['email'] is String) &&
        value['access_token'] is String &&
        (value['access_token'] as String).isNotEmpty &&
        value['refresh_token'] is String &&
        (value['refresh_token'] as String).isNotEmpty;
  }

  Future<void> readSession() async {
    final raw = await secure.read(key: sessionKey);
    session = null;
    if (raw == null) return;
    try {
      final value = jsonDecode(raw);
      if (_validSession(value)) {
        session = value as Map<String, dynamic>;
      }
    } on FormatException {
      // Invalid local session requires sign-in, not access to backups.
    }
  }

  Future<String> requireAccount({String? expectedUser}) async {
    await readSession();
    final user = userId;
    if (user == null || (expectedUser != null && user != expectedUser)) {
      throw const CloudFailure(
        'A conta mudou ou foi desconectada. Entre novamente.',
      );
    }
    return user;
  }

  Future<void> _save(Map<String, dynamic> data) async {
    if (!_validSession(data)) {
      throw const CloudFailure('Confirme seu e-mail antes de entrar.');
    }
    final expiry = data['expires_in'];
    final seconds = expiry is num && expiry.isFinite && expiry > 0
        ? expiry.clamp(1, 86400).toInt()
        : 3600;
    data['local_expiry'] =
        DateTime.now().millisecondsSinceEpoch + seconds * 1000;
    await cancelOAuth();
    await secure.write(key: sessionKey, value: jsonEncode(data));
    session = data;
  }

  Future<Map<String, dynamic>> _auth(
    String path,
    Map<String, dynamic> body, {
    Map<String, String>? query,
  }) async {
    final response = await IntegrationHttp(client, const Duration(seconds: 20))
        .post(
          Uri.parse('$cloudUrl/auth/v1/$path').replace(queryParameters: query),
          headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      String? code;
      try {
        final error = jsonDecode(response.body);
        if (error is Map && error['error_code'] is String) {
          code = error['error_code'] as String;
        }
      } on FormatException {
        // Some gateways return a non-JSON error response.
      }
      throw CloudFailure(
        AppFailure.message(
          response.statusCode == 400 || response.statusCode == 422
              ? FailureKind.authentication
              : AppFailure.fromStatus(response.statusCode, account: true),
        ),
        code: code,
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> signIn(String email, String password) async => _save(
    await _auth(
      'token',
      {'email': email, 'password': password},
      query: {'grant_type': 'password'},
    ),
  );
  Future<bool> signUp(String email, String password) async {
    final data = await _auth('signup', {'email': email, 'password': password});
    if (data['access_token'] == null) return false;
    await _save(data);
    return true;
  }

  /// Confirm the initial signup, then persist only the verified session.
  Future<void> confirmSignup(String email, String code) async {
    if (!RegExp(r'^\d{6,10}$').hasMatch(code)) {
      throw const CloudFailure('Confira o código recebido por e-mail.');
    }
    final data = await _auth('verify', {
      'email': email,
      'token': code,
      'type': 'signup',
    });
    if (!_validSession(data) ||
        (data['user'] as Map)['email']?.toString().toLowerCase() !=
            email.toLowerCase()) {
      throw const CloudFailure('Código de confirmação inválido.');
    }
    await _save(data);
  }

  Future<void> resendSignup(String email) async {
    await _auth('resend', {'email': email, 'type': 'signup'});
  }

  Future<void> requestRecovery(String email) async {
    final response = await IntegrationHttp(client, const Duration(seconds: 20))
        .post(
          Uri.parse('$cloudUrl/auth/v1/recover'),
          headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
          body: jsonEncode({'email': email}),
        );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
  }

  /// Recovery credentials are transient: never replace a persisted session
  /// with the recovery token, or upload a library during password reset.
  Future<void> resetPassword(String email, String code, String password) async {
    if (password.length < 8 || !RegExp(r'^\d{6,10}$').hasMatch(code)) {
      throw const CloudFailure(
        'Confira o código e a nova senha (mínimo 8 caracteres).',
      );
    }
    final data = await _auth('verify', {
      'email': email,
      'token': code,
      'type': 'recovery',
    });
    if (!_validSession(data) ||
        (data['user'] as Map)['email']?.toString().toLowerCase() !=
            email.toLowerCase()) {
      throw const CloudFailure('Código de recuperação inválido.');
    }
    final request = http.Request('PUT', Uri.parse('$cloudUrl/auth/v1/user'))
      ..headers.addAll({
        'apikey': cloudKey,
        'Authorization': 'Bearer ${data['access_token']}',
        'Content-Type': 'application/json',
      })
      ..body = jsonEncode({'password': password});
    final transport = IntegrationHttp(client, const Duration(seconds: 20));
    final response = await transport.read(await transport.send(request));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
  }

  Future<void> signOut() async {
    await cancelOAuth();
    await secure.delete(key: sessionKey);
    session = null;
  }

  Future<Map<String, String>> headers({String? expectedUser}) async {
    final user = await requireAccount(expectedUser: expectedUser);
    final oauthId = session!['oauth_client_id'];
    final configured = oauth;
    if (oauthId != null &&
        (configured == null || oauthId != configured.clientId)) {
      throw const CloudFailure('Acesso central indisponível. Entre novamente.');
    }
    final expiry = session!['local_expiry'];
    if (expiry is! num ||
        !expiry.isFinite ||
        expiry < DateTime.now().millisecondsSinceEpoch + 60000) {
      final token = session!['refresh_token'];
      final Map<String, dynamic> refreshed;
      if (oauthId != null && configured != null) {
        try {
          refreshed = await configured.refresh(
            token as String,
            expectedUser: user,
          );
        } on MiauOAuthFailure catch (error) {
          throw CloudFailure(error.message);
        }
      } else {
        refreshed = await _auth(
          'token',
          {'refresh_token': token},
          query: {'grant_type': 'refresh_token'},
        );
      }
      // Do not restore a session that was disconnected or replaced
      // while its refresh request was in flight.
      await requireAccount(expectedUser: user);
      if (session!['refresh_token'] != token ||
          session!['oauth_client_id'] != oauthId ||
          refreshed['oauth_client_id'] != oauthId ||
          !_validSession(refreshed) ||
          (refreshed['user'] as Map)['id'] != user) {
        throw const CloudFailure('A sessão mudou. Tente novamente.');
      }
      await _save(refreshed);
    }
    return {
      'apikey': cloudKey,
      'Authorization': 'Bearer ${session!['access_token']}',
      'Content-Type': 'application/json',
      'Prefer': 'return=representation',
    };
  }

  Uri _uri(String user, {int? revision}) =>
      Uri.parse('$cloudUrl/rest/v1/miau_backups').replace(
        queryParameters: {
          'user_id': 'eq.$user',
          'app_id': 'eq.$cloudApp',
          if (revision != null) 'revision': 'eq.$revision',
        },
      );
  Future<CloudSnapshot?> fetch({String? expectedUser}) async {
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = await IntegrationHttp(
      client,
      const Duration(seconds: 25),
    ).get(_uri(user), headers: h);
    if (response.statusCode != 200) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    final rows = jsonDecode(response.body) as List;
    if (rows.isEmpty) return null;
    final row = rows.single as Map;
    return CloudSnapshot(
      row['revision'] as int,
      Map<String, dynamic>.from(row['payload'] as Map),
    );
  }

  Future<int> upload(
    Map<String, dynamic> payload, {
    required int? expectedRevision,
    String? expectedUser,
  }) async {
    validateCloudPayload(payload);
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = expectedRevision == null
        ? await IntegrationHttp(client, const Duration(seconds: 30)).post(
            Uri.parse('$cloudUrl/rest/v1/miau_backups'),
            headers: h,
            body: jsonEncode({
              'user_id': user,
              'app_id': cloudApp,
              'payload': payload,
            }),
          )
        : await IntegrationHttp(client, const Duration(seconds: 30)).patch(
            _uri(user, revision: expectedRevision),
            headers: h,
            body: jsonEncode({'payload': payload}),
          );
    if (response.statusCode == 409) {
      throw const CloudFailure(
        'Outro dispositivo alterou o backup. Consulte a nuvem novamente.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw CloudFailure(
        AppFailure.message(
          AppFailure.fromStatus(response.statusCode, account: true),
        ),
      );
    }
    final rows = jsonDecode(response.body) as List;
    if (rows.isEmpty) {
      throw const CloudFailure(
        'O backup mudou em outro dispositivo. Nenhum dado foi sobrescrito.',
      );
    }
    return (rows.single as Map)['revision'] as int;
  }

  Future<void> deleteAccount(String password, {String? expectedUser}) async {
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = await IntegrationHttp(client, const Duration(seconds: 30))
        .post(
          Uri.parse('$cloudUrl/functions/v1/delete-miau-account'),
          headers: h,
          body: jsonEncode({
            'confirm': 'EXCLUIR CONTA MIAU',
            'password': password,
          }),
        );
    if (response.statusCode != 200) {
      throw const CloudFailure(
        'Não foi possível excluir a conta. Confira sua senha e conexão.',
      );
    }
    await requireAccount(expectedUser: user);
    await signOut();
  }

  Future<void> delete(int revision, {String? expectedUser}) async {
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    final response = await IntegrationHttp(
      client,
      const Duration(seconds: 20),
    ).delete(_uri(user, revision: revision), headers: h);
    if (response.statusCode != 200 ||
        (jsonDecode(response.body) as List).isEmpty) {
      throw const CloudFailure('O backup mudou ou não pôde ser excluído.');
    }
  }
}

const cloudAutoKey = 'miauboxd_cloud_auto_v1';
const cloudStatusKey = 'miauboxd_cloud_status_v1';
String cloudDigest(Map<String, dynamic> payload) {
  final library = Map<String, dynamic>.from(payload['library'] as Map)
    ..remove('exportedAt');
  return sha256
      .convert(
        utf8.encode(
          jsonEncode(
            canonicalCloudValue({
              'library': library,
              'preferences': payload['preferences'],
            }),
          ),
        ),
      )
      .toString();
}

String cloudRevisionKey(String user) => 'miauboxd_cloud_revision_$user';
String cloudDigestKey(String user) => 'miauboxd_cloud_digest_$user';
Future<void> recordCloudSync(
  SharedPreferences prefs,
  String user,
  int revision,
  Map<String, dynamic> payload,
) async {
  await prefs.setInt(cloudRevisionKey(user), revision);
  await prefs.setString(cloudDigestKey(user), cloudDigest(payload));
  await prefs.setString(cloudBaseKey(user), jsonEncode(payload));
}

const cloudLocalOwnerKey = 'miauboxd_cloud_local_owner_v1';
String cloudFirstBackupKey(String user) => 'miauboxd_cloud_first_backup_$user';

enum FirstCloudBackup { saved, alreadySaved, remoteExists, otherOwner }

/// Called only after explicit sign-in/signup consent. Create-only protects
/// existing backups and concurrent first logins. Never restores local data.
Future<FirstCloudBackup> preserveFirstCloudBackup(
  MiauCloud cloud,
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  required String user,
}) async {
  await cloud.requireAccount(expectedUser: user);
  final owner = prefs.getString(cloudLocalOwnerKey);
  if (owner != null && owner != user) return FirstCloudBackup.otherOwner;
  if (prefs.getBool(cloudFirstBackupKey(user)) == true) {
    return FirstCloudBackup.alreadySaved;
  }
  // Bind this local library before any upload; a later login to another
  // account must not silently copy it. Failed writes remain retryable.
  if (!await prefs.setString(cloudLocalOwnerKey, user)) {
    throw const CloudFailure('Não foi possível proteger a vinculação local.');
  }
  final payload = cloudPayload(entries, prefs);
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote != null) {
    if (cloudDigest(remote.payload) == cloudDigest(payload)) {
      await recordCloudSync(prefs, user, remote.revision, payload);
      await prefs.setBool(cloudFirstBackupKey(user), true);
      return FirstCloudBackup.alreadySaved;
    }
    // No blind overwrite, including an existing backup on another device.
    return FirstCloudBackup.remoteExists;
  }
  final revision = await cloud.upload(
    payload,
    expectedRevision: null,
    expectedUser: user,
  );
  await cloud.requireAccount(expectedUser: user);
  await recordCloudSync(prefs, user, revision, payload);
  await prefs.setBool(cloudFirstBackupKey(user), true);
  return FirstCloudBackup.saved;
}

const cloudResetPendingKey = 'miauboxd_logout_reset_pending';

/// Save only when the existing revision is known, or when the cloud is empty.
/// Never overwrite a divergent backup merely because the user is signing out.
Future<void> protectBeforeLogout(
  MiauCloud cloud,
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  required String user,
}) async {
  await cloud.requireAccount(expectedUser: user);
  final owner = prefs.getString(cloudLocalOwnerKey);
  if (owner != null && owner != user) {
    throw const CloudFailure(
      'Esta biblioteca pertence a outra conta. Resolva a vinculação antes de sair.',
    );
  }
  final payload = cloudPayload(entries, prefs);
  final digest = cloudDigest(payload);
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote != null) {
    validateCloudPayload(remote.payload);
    final knownDigest = prefs.getString(cloudDigestKey(user));
    final knownRevision = prefs.getInt(cloudRevisionKey(user));
    if (cloudDigest(remote.payload) == digest ||
        (knownDigest != null && knownDigest == digest) ||
        (prefs.getBool(cloudResetPendingKey) == true && entries.isEmpty)) {
      return;
    }
    if (knownRevision != remote.revision || knownDigest == null) {
      throw const CloudFailure(
        'Existem dados diferentes na nuvem. Use Mesclar dispositivos antes de sair.',
      );
    }
  } else if (prefs.getBool(cloudResetPendingKey) == true) {
    throw const CloudFailure(
      'Não foi possível encontrar o backup protegido. Não limpe os dados restantes.',
    );
  }
  final revision = await cloud.upload(
    payload,
    expectedRevision: remote?.revision,
    expectedUser: user,
  );
  await cloud.requireAccount(expectedUser: user);
  // Confirm that the stored copy is actually readable before clearing locally.
  final saved = await cloud.fetch(expectedUser: user);
  if (saved == null ||
      saved.revision != revision ||
      cloudDigest(saved.payload) != digest) {
    throw const CloudFailure(
      'Não foi possível confirmar o backup. Os dados locais foram mantidos.',
    );
  }
}

bool emptyAccountLibrary(List<MediaEntry> entries, SharedPreferences prefs) {
  if (entries.isNotEmpty) return false;
  for (final key in cloudStringKeys) {
    final raw = prefs.getString(key);
    if (raw != null && raw != '[]' && raw != '{}' && raw.isNotEmpty) {
      return false;
    }
  }
  return cloudListKeys.every((key) => (prefs.getStringList(key) ?? []).isEmpty);
}

/// Restore only into a genuinely empty device. Existing offline data must
/// follow the explicit first-backup/merge flow.
Future<bool> restoreEmptyAccount(
  MiauCloud cloud,
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  required String user,
  required Future<bool> Function(List<MediaEntry>) restore,
}) async {
  final owner = prefs.getString(cloudLocalOwnerKey);
  if ((owner != null && owner != user) ||
      !emptyAccountLibrary(entries, prefs)) {
    return false;
  }
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote == null) return false;
  final next = validateCloudPayload(remote.payload);
  if (!emptyAccountLibrary(entries, prefs)) return false;
  if (!await prefs.setString(cloudLocalOwnerKey, user)) {
    throw const CloudFailure('Não foi possível vincular a biblioteca.');
  }
  if (!await restore(next)) {
    throw const CloudFailure(
      'Não foi possível restaurar o backup. Tente novamente.',
    );
  }
  await restoreCloudExtras(remote.payload, prefs);
  await recordCloudSync(prefs, user, remote.revision, remote.payload);
  await prefs.setBool(cloudFirstBackupKey(user), true);
  await prefs.remove(cloudResetPendingKey);
  return true;
}

/// Account-owned preferences only; preserve device theme and catalog keys.
Future<void> clearAccountPreferences(SharedPreferences prefs) async {
  final keys = prefs
      .getKeys()
      .where(
        (key) =>
            cloudStringKeys.contains(key) ||
            cloudListKeys.contains(key) ||
            const {
              'library_v1',
              'release_calendar',
              'release_muted',
              'social_local_library_version',
              'social_sync_device_owner',
              'steam_last_sync',
              'steam_achievement_pending',
              'psn_last_sync',
              'psn_last_full_sync',
              'miauboxd_cloud_local_owner_v1',
              'miauboxd_cloud_auto_v1',
              'miauboxd_cloud_status_v1',
            }.contains(key) ||
            key.startsWith('miauboxd_cloud_revision_') ||
            key.startsWith('miauboxd_cloud_digest_') ||
            key.startsWith('miauboxd_cloud_base_') ||
            key.startsWith('miauboxd_cloud_first_backup_') ||
            key.startsWith('social_sync_cursor:') ||
            key.startsWith('social_sync_conflict:') ||
            key.startsWith('social_private_withdrawal_pending:') ||
            key.startsWith('steam_full_sync:'),
      )
      .toList();
  for (final key in keys) {
    if (!await prefs.remove(key)) {
      throw const CloudFailure(
        'Não foi possível limpar todos os dados locais. Tente novamente.',
      );
    }
  }
}

bool cloudOperationBusy = false;
Future<void> automaticCloudBackup(
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  Future<bool> Function(Map<String, dynamic>, String)? applyRemote,
}) async {
  if (cloudOperationBusy ||
      prefs.getBool(cloudResetPendingKey) == true ||
      !(prefs.getBool(cloudAutoKey) ?? false)) {
    return;
  }
  cloudOperationBusy = true;
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    final user = cloud.userId;
    if (user == null) return;
    final owner = prefs.getString(cloudLocalOwnerKey);
    if (owner != null && owner != user) {
      await prefs.setBool(cloudAutoKey, false);
      return;
    }
    final payload = cloudPayload(entries, prefs);
    final localDigest = cloudDigest(payload);
    final knownRevision = prefs.getInt(cloudRevisionKey(user));
    final knownDigest = prefs.getString(cloudDigestKey(user));
    final remote = await cloud.fetch(expectedUser: user);
    await cloud.requireAccount(expectedUser: user);
    if (remote != null &&
        knownRevision != null &&
        remote.revision != knownRevision &&
        localDigest == knownDigest &&
        applyRemote != null) {
      validateCloudPayload(remote.payload);
      if (await applyRemote(remote.payload, localDigest)) {
        await recordCloudSync(prefs, user, remote.revision, remote.payload);
        await prefs.setString(cloudLocalOwnerKey, user);
        await IntegrationCredentialBackup(cloud).sync(user, prefs);
        await prefs.setString(cloudStatusKey, 'Alterações da nuvem recebidas.');
        return;
      }
    }
    if (remote?.revision != knownRevision ||
        (remote != null && knownRevision == null)) {
      await prefs.setString(
        cloudStatusKey,
        'Há alterações na nuvem. Abra Conta e backup para resolver.',
      );
      return;
    }
    if (remote == null && knownRevision == null) {
      await prefs.setString(
        cloudStatusKey,
        'Envie o primeiro backup manualmente.',
      );
      return;
    }
    if (localDigest == knownDigest) {
      await prefs.setString(cloudLocalOwnerKey, user);
      await IntegrationCredentialBackup(cloud).sync(user, prefs);
      return;
    }
    final revision = await cloud.upload(
      payload,
      expectedRevision: knownRevision,
      expectedUser: user,
    );
    await cloud.requireAccount(expectedUser: user);
    await recordCloudSync(prefs, user, revision, payload);
    await prefs.setString(cloudLocalOwnerKey, user);
    await IntegrationCredentialBackup(cloud).sync(user, prefs);
    await prefs.setString(cloudStatusKey, 'Backup automático atualizado.');
  } catch (_) {
    await prefs.setString(
      cloudStatusKey,
      'Backup pendente. Tentaremos novamente quando abrir o app.',
    );
  } finally {
    client.close();
    cloudOperationBusy = false;
  }
}

Object? canonicalCloudValue(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: canonicalCloudValue(value[key])};
  }
  if (value is List) return value.map(canonicalCloudValue).toList();
  return value;
}

String cloudBaseKey(String user) => 'miauboxd_cloud_base_$user';
String cloudValue(Object? value) => jsonEncode(canonicalCloudValue(value));

class CloudMergePlan {
  const CloudMergePlan(this.local, this.remote, {this.base});
  final Map<String, dynamic> local, remote;
  final Map<String, dynamic>? base;
  List<MediaEntry> get localEntries => validateCloudPayload(local);
  List<MediaEntry> get remoteEntries => validateCloudPayload(remote);
  Map<String, dynamic> rows(Map<String, dynamic>? payload, String group) {
    if (payload == null) return {};
    if (group == 'works') {
      return {for (final e in validateCloudPayload(payload)) e.id: e.toJson()};
    }
    final prefs = payload['preferences'] as Map;
    if (group == 'miau_rewards_unlocked_v1') {
      return Map<String, dynamic>.from(
        jsonDecode(prefs[group] as String? ?? '{}') as Map,
      );
    }
    if (cloudListKeys.contains(group)) {
      return {
        for (final id in (prefs[group] as List? ?? [])) id as String: true,
      };
    }
    return {
      for (final row in (jsonDecode(prefs[group] as String? ?? '[]') as List))
        (row as Map)['id'] as String: row,
    };
  }

  static const groups = ['works', ...cloudStringKeys, ...cloudListKeys];
  String key(String group, String id) => '$group/$id';
  bool equal(Object? a, Object? b) => cloudValue(a) == cloudValue(b);
  List<String> get conflicts {
    final result = <String>[];
    for (final group in groups) {
      final l = rows(local, group),
          r = rows(remote, group),
          b = rows(base, group);
      for (final id in {...l.keys, ...r.keys, ...b.keys}) {
        if (equal(l[id], r[id])) continue;
        if (base == null && (l[id] == null || r[id] == null)) continue;
        if (base != null && (equal(l[id], b[id]) || equal(r[id], b[id]))) {
          continue;
        }
        result.add(group == 'works' ? id : key(group, id));
      }
    }
    return result;
  }

  String label(String conflict) {
    for (final group in groups) {
      final prefix = '$group/';
      if (group != 'works' && !conflict.startsWith(prefix)) continue;
      final id = group == 'works'
          ? conflict
          : conflict.substring(prefix.length);
      final l = rows(local, group), r = rows(remote, group);
      if (!l.containsKey(id) && !r.containsKey(id)) continue;
      final row = l[id] ?? r[id];
      final title = row is Map
          ? (row['title'] ?? row['name'] ?? id).toString()
          : id;
      final kind = group == 'works'
          ? 'Obra'
          : group == 'media_collections_v1'
          ? 'Coleção'
          : group == 'miau_goals_v1'
          ? 'Meta ou desafio'
          : 'Registro';
      return '$kind: $title${l[id] == null
          ? ' (excluído neste aparelho)'
          : r[id] == null
          ? ' (excluído na nuvem)'
          : ''}';
    }
    return conflict;
  }

  Map<String, dynamic> resolve(
    Set<String> preferRemote, {
    required bool remotePreferences,
  }) {
    final preferences = <String, dynamic>{};
    final entries = <MediaEntry>[];
    for (final group in groups) {
      final l = rows(local, group),
          r = rows(remote, group),
          b = rows(base, group);
      final merged = <String, dynamic>{};
      for (final id in {...l.keys, ...r.keys, ...b.keys}) {
        final a = l[id], z = r[id], old = b[id];
        final Object? chosen;
        if (equal(a, z)) {
          chosen = a;
        } else if (base != null && equal(a, old)) {
          chosen = z;
        } else if (base != null && equal(z, old)) {
          chosen = a;
        } else if (base == null && (a == null || z == null)) {
          chosen = a ?? z;
        } else {
          chosen =
              preferRemote.contains(group == 'works' ? id : key(group, id)) ||
                  (remotePreferences && group != 'works')
              ? z
              : a;
        }
        if (chosen != null) merged[id] = chosen;
      }
      if (group == 'works') {
        entries.addAll(
          merged.values.map(
            (e) => MediaEntry.fromJson(Map<String, dynamic>.from(e as Map)),
          ),
        );
      } else if (cloudListKeys.contains(group)) {
        preferences[group] = merged.keys.toList();
      } else if (group == 'miau_rewards_unlocked_v1') {
        preferences[group] = jsonEncode(merged);
      } else {
        preferences[group] = jsonEncode(merged.values.toList());
      }
    }
    final result = <String, dynamic>{
      'library': jsonDecode(LibraryBackup.encode(entries)),
      'preferences': preferences,
    };
    validateCloudPayload(result);
    return result;
  }
}

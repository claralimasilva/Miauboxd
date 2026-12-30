import 'app_failure.dart';

import 'dart:convert';

import 'cloud_digest_cache.dart';
import 'cloud_merge.dart';
import 'cloud_sync_store.dart';
import 'integration_http.dart';
import 'integration_credential_backup.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library.dart';
import 'library_backup.dart';
import 'discover_hidden.dart';
import 'collections.dart';
import 'artist_favorites.dart';
import 'miau_rewards.dart';
import 'personal_book_catalog.dart'
    show personalBookCatalogKey, personalBookCatalogCanSync;
import 'miau_oauth_client.dart';
import 'android_social_push.dart';
import 'web_push_devices.dart';

export 'cloud_merge.dart';

const cloudUrl = 'https://gpdlrimrskohvgcanuod.supabase.co';
const cloudKey = 'sb_publishable_s_rss8MaInl5RhnhbaltRQ_ey0oqBMM';
const cloudApp = 'miauboxd';
// Shared Pages paths are not isolated browser origins. Enable web account
// storage only after the operator approves the origin trust boundary.
final webAccountEnabled =
    !kIsWeb ||
    (const bool.fromEnvironment('MIAU_OAUTH_WEB_ENABLED') &&
        Uri.base.origin == 'https://miauboxd.vercel.app');
const cloudStringKeys = [
  'media_collections_v1',
  'miau_goals_v1',
  'miau_rewards_unlocked_v1',
  discoverHiddenKey,
  artistFavoritesKey,
];
const cloudListKeys = ['miau_completed_goals_v1', 'library_pinned_ids'];
const cloudScalarKeys = [personalBookCatalogKey];
const cloudPreferenceKeys = [
  ...cloudStringKeys,
  ...cloudListKeys,
  ...cloudScalarKeys,
];

/// Marks, only in the local sync base, preferences the cloud copy lacks.
const cloudUnsentKey = 'unsentPreferences';

/// The same for optional work fields, as work id -> fields.
const cloudUnsentFieldsKey = 'unsentWorkFields';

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

String? _cloudScalarValue(SharedPreferences prefs, String key) {
  final local = prefs.getString(key);
  if (local == null || personalBookCatalogCanSync(local)) return local;
  // A previously saved sensitive device-only link must not replace the safe
  // account value or be transmitted on its own.
  final owner = prefs.getString(cloudLocalOwnerKey);
  if (owner == null) return null;
  try {
    // Before the first migration, the old preference still holds the base.
    final saved = prefs.getString(_cloudScalarsKey(owner));
    final raw = saved ?? prefs.getString(cloudBaseKey(owner));
    if (raw == null) return null;
    final previous = saved == null
        ? (jsonDecode(raw) as Map)['preferences'] as Map
        : jsonDecode(raw) as Map;
    final value = previous[key];
    return value is String && personalBookCatalogCanSync(value) ? value : null;
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> cloudPayload(
  List<MediaEntry> entries,
  SharedPreferences prefs,
) => _payloadOf(entries, _cloudPreferences(prefs));

Map<String, dynamic> _payloadOf(
  List<MediaEntry> entries,
  Map<String, dynamic> preferences,
) => {
  'library': jsonDecode(LibraryBackup.encode(entries)),
  'preferences': preferences,
};

Map<String, dynamic> _cloudPreferences(SharedPreferences prefs) => {
  for (final key in cloudStringKeys)
    if (prefs.getString(key) != null) key: prefs.getString(key),
  for (final key in cloudListKeys)
    if (prefs.getStringList(key) != null) key: prefs.getStringList(key),
  for (final key in cloudScalarKeys) key: ?_cloudScalarValue(prefs, key),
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
    } else if (key == artistFavoritesKey) {
      decodeArtistFavorites(value);
    } else if (key == discoverHiddenKey) {
      decodeHiddenDiscover(value);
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
  for (final key in cloudScalarKeys) {
    if (!extras.containsKey(key)) continue;
    final value = extras[key];
    if (value is! String || !personalBookCatalogCanSync(value)) {
      throw const FormatException('Endereço do catálogo inválido no backup.');
    }
  }
  return entries;
}

List<String> _keysMissingFrom(
  Map<String, dynamic> payload,
  Map<String, dynamic> other,
) => [
  for (final key in cloudPreferenceKeys)
    if ((payload['preferences'] as Map)[key] == null &&
        (other['preferences'] as Map)[key] != null)
      key,
];

/// What this app holds after receiving [remote]. An older app omits the
/// preferences it does not know, so absence keeps the [local] value; only an
/// explicit empty value erases it. Pass [local] only for the same account.
/// Re-encoding also ignores fields this version would not store, so receiving
/// a backup never looks like a new local edit.
Map<String, dynamic> receiveCloudPayload(
  Map<String, dynamic> remote, {
  Map<String, dynamic>? local,
}) {
  final entries = validateCloudPayload(remote);
  final theirs = remote['preferences'] as Map;
  final unsent = local == null
      ? const <String>[]
      : _keysMissingFrom(remote, local);
  return {
    'library': jsonDecode(LibraryBackup.encode(entries)),
    'preferences': {
      for (final key in cloudPreferenceKeys) key: ?theirs[key],
      for (final key in unsent) key: (local!['preferences'] as Map)[key],
    },
    if (unsent.isNotEmpty) cloudUnsentKey: unsent,
  };
}

/// An absent preference is kept unless [replaceAll] is set, which is meant for
/// a device whose current preferences do not belong to this account.
Future<void> restoreCloudExtras(
  Map<String, dynamic> payload,
  SharedPreferences prefs, {
  bool replaceAll = false,
}) async {
  validateCloudPayload(payload);
  final extras = payload['preferences'] as Map;
  for (final key in cloudStringKeys) {
    final value = extras[key];
    if (value == null && !replaceAll) continue;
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
    if (value == null && !replaceAll) continue;
    final ok = value is List
        ? await prefs.setStringList(key, value.cast<String>())
        : await prefs.remove(key);
    if (!ok) {
      throw const CloudFailure(
        'Não foi possível restaurar todas as preferências.',
      );
    }
  }
  for (final key in cloudScalarKeys) {
    // An older client might not know this preference: absence must not clear
    // the current address. An explicit empty value means the user removed it.
    if (!extras.containsKey(key)) continue;
    final local = prefs.getString(key);
    if (local != null && !personalBookCatalogCanSync(local)) continue;
    if (!await prefs.setString(key, extras[key] as String)) {
      throw const CloudFailure(
        'Não foi possível restaurar o catálogo de livros.',
      );
    }
  }
  discoverHiddenRevision.value++;
  artistFavoritesRevision.value++;
}

class MiauCloud {
  MiauCloud(
    this.client, {
    FlutterSecureStorage? secure,
    MiauOAuthClient? oauth,
    DateTime Function()? now,
    Future<void> Function(Duration)? retryDelay,
  }) : secure = secure ?? const FlutterSecureStorage(),
       oauth = oauth ?? configuredMiauOAuth(client),
       _now = now ?? DateTime.now,
       _retryDelay = retryDelay ?? Future<void>.delayed;

  final DateTime Function() _now;
  final Future<void> Function(Duration) _retryDelay;

  static MiauOAuthClient? configuredMiauOAuth(http.Client client) {
    const enabled = kIsWeb
        ? bool.fromEnvironment('MIAU_OAUTH_WEB_ENABLED')
        : bool.fromEnvironment('MIAU_OAUTH_ENABLED');
    const id = kIsWeb
        ? String.fromEnvironment(
            'MIAU_OAUTH_WEB_CLIENT_ID',
            defaultValue: '9ba73ad7-6021-4119-a689-2ab14e2b6b27',
          )
        : String.fromEnvironment(
            'MIAU_OAUTH_CLIENT_ID',
            defaultValue: '47128ba6-85fd-4eae-b1b3-fba54ce7138a',
          );
    const redirect = kIsWeb
        ? 'https://miauboxd.vercel.app/'
        : String.fromEnvironment(
            'MIAU_OAUTH_REDIRECT',
            defaultValue: 'https://miau-conta.vercel.app/callback/miauboxd',
          );
    if (!enabled || !webAccountEnabled || id.isEmpty || redirect.isEmpty) {
      return null;
    }
    if (kIsWeb &&
        (id == '47128ba6-85fd-4eae-b1b3-fba54ce7138a' ||
            !RegExp(
              r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
            ).hasMatch(id))) {
      return null;
    }
    final uri = Uri.tryParse(redirect);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.path.isEmpty ||
        (!kIsWeb && uri.path == '/') ||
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

  // All local session/pending mutations share this short queue. The browser
  // and token exchange run outside it; a cancelled or replaced transaction
  // cannot write a session after the current one has changed.
  static Future<void>? _sessionMutationQueue;

  Future<T> _mutateSession<T>(Future<T> Function() action) async {
    final previous = _sessionMutationQueue;
    final result = previous == null
        ? Future<T>.sync(action)
        : previous.then((_) => action());
    final barrier = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _sessionMutationQueue = barrier;
    try {
      return await result;
    } finally {
      if (identical(_sessionMutationQueue, barrier)) {
        _sessionMutationQueue = null;
      }
    }
  }

  static String? _sessionFingerprint(String? raw) =>
      raw == null ? null : sha256.convert(utf8.encode(raw)).toString();

  bool get canReconnectOAuth =>
      !kIsWeb &&
      oauth != null &&
      userId != null &&
      session?['oauth_client_id'] == null;

  Future<Uri> beginOAuth({String? reconnectUser}) => _mutateSession(() async {
    final configured = oauth;
    if (configured == null || _oauthCompleting) {
      throw const CloudFailure('Acesso central ainda indisponível.');
    }
    await readSession();
    final reconnect = reconnectUser != null;
    String? fingerprint;
    if (reconnect) {
      if (!canReconnectOAuth || userId != reconnectUser) {
        throw const CloudFailure('A conta atual mudou. Tente novamente.');
      }
      fingerprint = _sessionFingerprint(await secure.read(key: sessionKey));
      if (fingerprint == null) {
        throw const CloudFailure('A conta atual mudou. Tente novamente.');
      }
    } else if (session != null) {
      throw const CloudFailure(
        'Saia da conta atual antes de entrar novamente.',
      );
    }
    final attempt = configured.begin();
    final pending = configured.pendingRecord(attempt);
    if (reconnect) {
      pending['reconnect_user'] = reconnectUser;
      pending['reconnect_session'] = fingerprint;
    }
    await secure.write(key: oauthPendingKey, value: jsonEncode(pending));
    return attempt.authorizationUri;
  });

  Future<bool> hasPendingReconnection() async {
    final raw = await secure.read(key: oauthPendingKey);
    if (raw == null) return false;
    try {
      final value = jsonDecode(raw);
      return value is Map &&
          value['reconnect_user'] is String &&
          value['reconnect_session'] is String;
    } on FormatException {
      return false;
    }
  }

  Future<void> cancelOAuth() =>
      _mutateSession(() => secure.delete(key: oauthPendingKey));

  /// Returns true only for a completed same-account reconnection. This is not
  /// a first login: callers must keep local data and all backup state intact.
  Future<bool> completeOAuth(Uri callback) async {
    final configured = oauth;
    if (configured == null || _oauthCompleting) {
      throw const CloudFailure('Solicitação de acesso indisponível.');
    }
    _oauthCompleting = true;
    try {
      final transaction = await _mutateSession(() async {
        await readSession();
        final raw = await secure.read(key: oauthPendingKey);
        if (raw == null) {
          throw const CloudFailure('Solicitação de acesso inválida.');
        }
        final pending = jsonDecode(raw);
        if (pending is! Map) {
          throw const CloudFailure('Solicitação de acesso inválida.');
        }
        final owner = pending['reconnect_user'];
        final fingerprint = pending['reconnect_session'];
        final reconnect =
            pending.containsKey('reconnect_user') ||
            pending.containsKey('reconnect_session');
        if (reconnect) {
          if (!canReconnectOAuth ||
              owner is! String ||
              owner != userId ||
              fingerprint is! String ||
              fingerprint !=
                  _sessionFingerprint(await secure.read(key: sessionKey))) {
            throw const CloudFailure('A conta atual mudou. Tente novamente.');
          }
        } else if (session != null) {
          throw const CloudFailure('Solicitação de acesso inválida.');
        }
        final attempt = configured.restorePending(pending);
        // Remove the verifier before exchange; retain only a cancellation marker.
        final marker = jsonEncode({
          'completing': attempt.authorizationUri.queryParameters['state'],
        });
        await secure.write(key: oauthPendingKey, value: marker);
        return (
          attempt: attempt,
          marker: marker,
          owner: owner,
          fingerprint: fingerprint,
          reconnect: reconnect,
        );
      });
      try {
        final data = await configured.complete(transaction.attempt, callback);
        return await _mutateSession(() async {
          await readSession();
          if (await secure.read(key: oauthPendingKey) != transaction.marker) {
            throw const CloudFailure('A solicitação de acesso mudou.');
          }
          if (transaction.reconnect) {
            if (!canReconnectOAuth ||
                userId != transaction.owner ||
                transaction.fingerprint !=
                    _sessionFingerprint(await secure.read(key: sessionKey))) {
              throw const CloudFailure('A conta atual mudou. Tente novamente.');
            }
            if ((data['user'] as Map)['id'] != transaction.owner) {
              throw const CloudFailure(
                'Escolha a mesma Conta Miau. Seu acesso anterior e biblioteca foram preservados.',
              );
            }
          } else if (session != null) {
            throw const CloudFailure('A solicitação de acesso mudou.');
          }
          await _saveSession(data, reconnected: transaction.reconnect);
          return transaction.reconnect;
        });
      } finally {
        await _mutateSession(() async {
          if (await secure.read(key: oauthPendingKey) == transaction.marker) {
            await secure.delete(key: oauthPendingKey);
          }
        });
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
  static final localAccountRevision = ValueNotifier<int>(0);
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
    session = null;
    if (!webAccountEnabled) return;
    final raw = await secure.read(key: sessionKey);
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

  Future<void> _save(Map<String, dynamic> data) => _mutateSession(() async {
    await readSession();
    await _saveSession(data);
  });

  /// Must be called while holding the local session mutation queue.
  Future<void> _saveSession(
    Map<String, dynamic> data, {
    bool reconnected = false,
  }) async {
    _requireWebAccount();
    if (!_validSession(data)) {
      throw const CloudFailure('Confirme seu e-mail antes de entrar.');
    }
    final expiry = data['expires_in'];
    final seconds = expiry is num && expiry.isFinite && expiry > 0
        ? expiry.clamp(1, 86400).toInt()
        : 3600;
    data['local_expiry'] = _now().millisecondsSinceEpoch + seconds * 1000;
    await secure.delete(key: oauthPendingKey);
    final previousUser = userId;
    await secure.write(key: sessionKey, value: jsonEncode(data));
    session = data;
    if (previousUser != userId || reconnected) localAccountRevision.value++;
  }

  static void _requireWebAccount() {
    if (!webAccountEnabled) {
      throw const CloudFailure('Conta Miau Web aguardando liberação segura.');
    }
  }

  Future<Map<String, dynamic>> _auth(
    String path,
    Map<String, dynamic> body, {
    Map<String, String>? query,
  }) async {
    _requireWebAccount();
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
    _requireWebAccount();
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
    try {
      await AndroidSocialPush.revoke(this);
    } catch (_) {
      // Account sign-out must not depend on the optional push service.
    }
    if (kIsWeb && webAccountEnabled) {
      try {
        await WebPushDevices(this)
            .disableCurrent(expectedUser: userId, preserveIntent: true);
      } catch (_) {
        // The browser delivery gate was closed before remote cleanup.
      }
    }
    await _mutateSession(() async {
      await secure.delete(key: oauthPendingKey);
      await secure.delete(key: sessionKey);
      session = null;
      localAccountRevision.value++;
    });
  }

  // Multiple catalog, profile and backup clients can need a refresh at once.
  // Serialize refreshes within this runtime and re-read the persisted session
  // before using a rotating refresh token.
  static Future<void>? _headerQueue;

  Future<Map<String, String>> headers({String? expectedUser}) =>
      _enqueueHeaders(expectedUser: expectedUser);

  /// Recovers from a single post-refresh or cross-tab 401 without risking
  /// another account's session or looping on permanent authorization errors.
  Future<Map<String, String>> refreshHeadersAfterUnauthorized({
    required String expectedUser,
    required String rejectedAuthorization,
  }) => _enqueueHeaders(
    expectedUser: expectedUser,
    forceRefresh: true,
    rejectedAuthorization: rejectedAuthorization,
  );

  Future<Map<String, String>> _enqueueHeaders({
    String? expectedUser,
    bool forceRefresh = false,
    String? rejectedAuthorization,
  }) async {
    final user = await requireAccount(expectedUser: expectedUser);
    final previous = _headerQueue;
    final result = previous == null
        ? _sessionHeaders(
            user,
            forceRefresh: forceRefresh,
            rejectedAuthorization: rejectedAuthorization,
          )
        : previous.then(
            (_) => _sessionHeaders(
              user,
              forceRefresh: forceRefresh,
              rejectedAuthorization: rejectedAuthorization,
            ),
          );
    final barrier = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _headerQueue = barrier;
    try {
      return await result;
    } finally {
      if (identical(_headerQueue, barrier)) _headerQueue = null;
    }
  }

  bool _isFreshFor(
    Map<String, dynamic>? candidate,
    String expectedUser,
    Object? oauthId,
  ) {
    if (candidate == null || !_validSession(candidate)) return false;
    if ((candidate['user'] as Map)['id'] != expectedUser) return false;
    if (candidate['oauth_client_id'] != oauthId) return false;
    final expiry = candidate['local_expiry'];
    return expiry is num &&
        expiry.isFinite &&
        expiry >= _now().millisecondsSinceEpoch + 60000;
  }

  Map<String, String> _headersFromCurrentSession() => {
    'apikey': cloudKey,
    'Authorization': 'Bearer ${session!['access_token']}',
    'Content-Type': 'application/json',
    'Prefer': 'return=representation',
    'X-Client-Info': 'miauboxd-books-v1',
  };

  Future<bool> _adoptSiblingSession(
    String expectedUser,
    Object? oauthId,
    Object? previousToken, {
    String? rejectedAuthorization,
  }) async {
    await readSession();
    final currentUser = userId;
    if (currentUser == null || currentUser != expectedUser) {
      throw const CloudFailure(
        'A conta mudou ou foi desconectada. Entre novamente.',
      );
    }
    final current = session;
    if (!_isFreshFor(current, expectedUser, oauthId)) return false;
    final tokenChanged = current!['refresh_token'] != previousToken;
    final accessChanged =
        rejectedAuthorization != null &&
        'Bearer ${current['access_token']}' != rejectedAuthorization;
    return tokenChanged || accessChanged;
  }

  Future<Map<String, String>> _sessionHeaders(
    String expectedUser, {
    bool forceRefresh = false,
    String? rejectedAuthorization,
  }) async {
    final user = await requireAccount(expectedUser: expectedUser);
    final oauthId = session!['oauth_client_id'];
    final configured = oauth;
    if (oauthId != null &&
        (configured == null || oauthId != configured.clientId)) {
      throw const CloudFailure('Acesso central indisponível. Entre novamente.');
    }
    final alreadyRotated =
        rejectedAuthorization != null &&
        'Bearer ${session!['access_token']}' != rejectedAuthorization &&
        _isFreshFor(session, user, oauthId);
    final needsRefresh =
        !alreadyRotated &&
        (forceRefresh || !_isFreshFor(session, user, oauthId));
    if (needsRefresh) {
      final token = session!['refresh_token'];
      final Map<String, dynamic> refreshed;
      try {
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
      } on CloudFailure {
        // Another tab sharing secure storage may have already rotated the
        // single-use refresh token or be finishing its save right now.
        if (await _adoptSiblingSession(
          user,
          oauthId,
          token,
          rejectedAuthorization: rejectedAuthorization,
        )) {
          return _headersFromCurrentSession();
        }
        await _retryDelay(const Duration(milliseconds: 350));
        if (await _adoptSiblingSession(
          user,
          oauthId,
          token,
          rejectedAuthorization: rejectedAuthorization,
        )) {
          return _headersFromCurrentSession();
        }
        rethrow;
      }
      // Do not restore a session that was disconnected or replaced
      // while its refresh request was in flight.
      await _mutateSession(() async {
        await requireAccount(expectedUser: user);
        if (session!['oauth_client_id'] != oauthId ||
            refreshed['oauth_client_id'] != oauthId ||
            !_validSession(refreshed) ||
            (refreshed['user'] as Map)['id'] != user) {
          throw const CloudFailure('A sessão mudou. Tente novamente.');
        }
        if (session!['refresh_token'] != token) {
          if (_isFreshFor(session, user, oauthId)) return;
          throw const CloudFailure('A sessão mudou. Tente novamente.');
        }
        await _saveSession(refreshed);
      });
    }
    return _headersFromCurrentSession();
  }

  Uri _uri(String user, {int? revision}) =>
      Uri.parse('$cloudUrl/rest/v1/miau_backups').replace(
        queryParameters: {
          'user_id': 'eq.$user',
          'app_id': 'eq.$cloudApp',
          if (revision != null) 'revision': 'eq.$revision',
        },
      );

  /// The books sidecar and the base row share the same CAS revision.
  /// Idle devices read just this number, not the whole library.
  Future<int?> fetchRevision({required String expectedUser}) async {
    var h = await headers(expectedUser: expectedUser);
    final uri = _uri(expectedUser);
    final requestUri = uri.replace(
      queryParameters: {...uri.queryParameters, 'select': 'revision'},
    );
    var response = await IntegrationHttp(
      client,
      const Duration(seconds: 20),
    ).get(requestUri, headers: h);
    if (response.statusCode == 401) {
      h = await refreshHeadersAfterUnauthorized(
        expectedUser: expectedUser,
        rejectedAuthorization: h['Authorization'] ?? '',
      );
      response = await IntegrationHttp(
        client,
        const Duration(seconds: 20),
      ).get(requestUri, headers: h);
    }
    await requireAccount(expectedUser: expectedUser);
    if (response.statusCode != 200) {
      throw const CloudFailure(
        'Não foi possível consultar a revisão da biblioteca.',
      );
    }
    final rows = jsonDecode(response.body) as List;
    if (rows.isEmpty) return null;
    final revision = (rows.single as Map)['revision'];
    if (revision is! int || revision < 0) {
      throw const CloudFailure('Revisão da biblioteca inválida.');
    }
    return revision;
  }

  Future<CloudSnapshot?> fetch({String? expectedUser}) async {
    var h = await headers(expectedUser: expectedUser);
    final user = expectedUser ?? userId!;
    final requestUri = Uri.parse(
      '$cloudUrl/rest/v1/rpc/miauboxd_books_backup_fetch',
    );
    var response = await IntegrationHttp(
      client,
      const Duration(seconds: 25),
    ).get(requestUri, headers: h);
    if (response.statusCode == 401) {
      h = await refreshHeadersAfterUnauthorized(
        expectedUser: user,
        rejectedAuthorization: h['Authorization'] ?? '',
      );
      response = await IntegrationHttp(
        client,
        const Duration(seconds: 25),
      ).get(requestUri, headers: h);
    }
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

  Future<String> prepareNativeRemovals(
    int revision,
    List<Map<String, String>> records, {
    required String expectedUser,
  }) async {
    final generation = localAccountRevision.value;
    final h = await headers(expectedUser: expectedUser);
    if (generation != localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou.');
    }
    final response = await IntegrationHttp(client, const Duration(seconds: 30))
        .post(
          Uri.parse(
            '$cloudUrl/rest/v1/rpc/miauboxd_books_prepare_native_removals_v1',
          ),
          headers: h,
          body: jsonEncode({
            'p_expected_revision': revision,
            'p_records': records,
          }),
        );
    await requireAccount(expectedUser: expectedUser);
    if (generation != localAccountRevision.value ||
        response.statusCode != 200) {
      throw const CloudFailure('O backup mudou. Revise as obras a excluir.');
    }
    final receipt = jsonDecode(response.body);
    if (receipt is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(receipt)) {
      throw const CloudFailure(
        'Não foi possível confirmar a exclusão na nuvem.',
      );
    }
    return receipt;
  }

  /// Local fence only: the server independently verifies the signed OAuth
  /// token. Preserve restart authorization across ordinary token refresh,
  /// never across a new owner/client/session. Store/hash no access token.
  String? nativeSessionFence(String expectedUser) {
    try {
      final token = session?['access_token'];
      if (token is! String) return null;
      final segments = token.split('.');
      if (segments.length != 3) return null;
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(segments[1]))),
      );
      if (claims is! Map ||
          claims['sub'] != expectedUser ||
          claims['client_id'] is! String ||
          claims['session_id'] is! String) {
        return null;
      }
      final clientId = claims['client_id'] as String;
      final sessionId = claims['session_id'] as String;
      if (clientId.isEmpty || sessionId.isEmpty) return null;
      return sha256
          .convert(utf8.encode('$expectedUser|$clientId|$sessionId'))
          .toString();
    } catch (_) {
      return null;
    }
  }

  Future<String> prepareNativeAdoption(
    int? revision,
    List<Map<String, String>> records, {
    required String expectedUser,
  }) async {
    final generation = localAccountRevision.value;
    final h = await headers(expectedUser: expectedUser);
    if (generation != localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou.');
    }
    final response = await IntegrationHttp(client, const Duration(seconds: 30))
        .post(
          Uri.parse(
            '$cloudUrl/rest/v1/rpc/miauboxd_books_prepare_native_adoption_v1',
          ),
          headers: h,
          body: jsonEncode({
            'p_expected_revision': revision,
            'p_records': records,
            'p_confirm': true,
          }),
        );
    await requireAccount(expectedUser: expectedUser);
    if (generation != localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou.');
    }
    if (response.statusCode != 200) {
      throw const CloudFailure(
        'Não foi possível recriar o backup dessas obras do Miauyomi. A biblioteca local foi preservada. Revise as obras e a conta.',
        code: 'native_adoption_required',
      );
    }
    final receipt = jsonDecode(response.body);
    if (receipt is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(receipt)) {
      throw const CloudFailure(
        'Não foi possível confirmar a recriação do backup.',
      );
    }
    return receipt;
  }

  Future<int> upload(
    Map<String, dynamic> payload, {
    required int? expectedRevision,
    String? expectedUser,
    String? nativeRemovalReceipt,
    String? nativeAdoptionReceipt,
  }) async {
    final generation = localAccountRevision.value;
    validateCloudPayload(payload);
    final h = await headers(expectedUser: expectedUser);
    if (generation != localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou.');
    }
    final route = nativeAdoptionReceipt != null
        ? 'miauboxd_books_backup_upload_v62'
        : nativeRemovalReceipt == null
        ? 'miauboxd_books_backup_upload'
        : 'miauboxd_books_backup_upload_v61';
    final response = await IntegrationHttp(client, const Duration(seconds: 30))
        .post(
          Uri.parse('$cloudUrl/rest/v1/rpc/$route'),
          headers: h,
          body: jsonEncode({
            'snapshot': cloudSnapshot(payload),
            'expected_revision': expectedRevision,
            if (nativeRemovalReceipt != null)
              'p_removal_receipt': nativeRemovalReceipt,
            if (nativeAdoptionReceipt != null)
              'p_adoption_receipt': nativeAdoptionReceipt,
          }),
        );
    if (generation != localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou.');
    }
    if (response.statusCode == 409) {
      Object? error;
      try {
        error = jsonDecode(response.body);
      } catch (_) {}
      if (error is Map &&
          error['message'] == 'Protected adoption unavailable') {
        throw const CloudFailure(
          'A recriação do backup precisa de uma nova confirmação. Os dados locais foram preservados.',
          code: 'native_adoption_required',
        );
      }
      if (error is Map &&
          error['message'] ==
              'Protected Miauyomi additions require explicit removal') {
        throw const CloudFailure(
          'Há obras vinculadas pelo Miauyomi neste backup. Receba as alterações e exclua essas obras individualmente antes de substituí-lo.',
          code: 'native_removal_required',
        );
      }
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

  Future<void> delete(
    int revision, {
    String? expectedUser,
    bool protectedNativeRows = false,
  }) async {
    final generation = localAccountRevision.value;
    final h = await headers(expectedUser: expectedUser);
    final user = userId!;
    if (protectedNativeRows) {
      if (generation != localAccountRevision.value) {
        throw const CloudFailure('A Conta Miau mudou.');
      }
      final response =
          await IntegrationHttp(client, const Duration(seconds: 20)).post(
            Uri.parse('$cloudUrl/rest/v1/rpc/miauboxd_books_backup_delete_v61'),
            headers: h,
            body: jsonEncode({
              'p_expected_revision': revision,
              'p_confirm': true,
            }),
          );
      await requireAccount(expectedUser: user);
      if (generation != localAccountRevision.value ||
          response.statusCode != 200 ||
          jsonDecode(response.body) != true) {
        throw const CloudFailure('O backup mudou ou não pôde ser excluído.');
      }
      return;
    }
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

/// A confirmed backup binds the library to a signed-in account. Sync those
/// devices by default, while preserving an explicit opt-out.
bool cloudAutomaticEnabled(SharedPreferences prefs) {
  final explicit = prefs.getBool(cloudAutoKey);
  if (explicit != null) return explicit;
  final owner = prefs.getString(cloudLocalOwnerKey);
  return owner != null &&
      (prefs.getBool(cloudFirstPendingKey(owner)) == true ||
          (prefs.getInt(cloudRevisionKey(owner)) != null &&
              prefs.getString(cloudDigestKey(owner)) != null));
}

const cloudStatusKey = 'miauboxd_cloud_status_v1';
String cloudFirstPendingKey(String user) =>
    'miauboxd_cloud_pending_first_$user';
String cloudConflictKey(String user) => 'miauboxd_cloud_conflict_$user';
String cloudRetryAtKey(String user, {bool credentials = false}) =>
    'miauboxd_cloud_retry_at_${credentials ? 'credentials_' : 'library_'}$user';
String cloudRetryCountKey(String user, {bool credentials = false}) =>
    'miauboxd_cloud_retry_count_${credentials ? 'credentials_' : 'library_'}$user';
String cloudCredentialStatusKey(String user) =>
    'miauboxd_cloud_credentials_status_$user';
String cloudCredentialConflictKey(String user) =>
    'miauboxd_cloud_credentials_conflict_$user';
bool cloudNeedsDecision(SharedPreferences prefs, String user) =>
    prefs.getBool(cloudConflictKey(user)) == true ||
    (prefs.getString(cloudLocalOwnerKey) == user &&
        (prefs.getString(cloudStatusKey) ?? '').contains(
          'Use Mesclar dispositivos.',
        ));

bool cloudRetryDue(
  SharedPreferences prefs,
  String user, {
  bool credentials = false,
  DateTime? now,
}) =>
    (prefs.getInt(cloudRetryAtKey(user, credentials: credentials)) ?? 0) <=
    (now ?? DateTime.now()).millisecondsSinceEpoch;

Future<void> deferCloudRetry(
  SharedPreferences prefs,
  String user, {
  bool credentials = false,
  DateTime? now,
}) async {
  final countKey = cloudRetryCountKey(user, credentials: credentials);
  final attempt = (prefs.getInt(countKey) ?? 0).clamp(0, 4).toInt();
  final seconds = [30, 60, 120, 240, 600][attempt];
  await prefs.setInt(
    cloudRetryAtKey(user, credentials: credentials),
    (now ?? DateTime.now())
        .add(Duration(seconds: seconds))
        .millisecondsSinceEpoch,
  );
  await prefs.setInt(countKey, (attempt + 1).clamp(0, 4).toInt());
}

Future<void> clearCloudRetry(
  SharedPreferences prefs,
  String user, {
  bool credentials = false,
}) async {
  await prefs.remove(cloudRetryAtKey(user, credentials: credentials));
  await prefs.remove(cloudRetryCountKey(user, credentials: credentials));
}

Future<void> cloudConflict(SharedPreferences prefs, String user) async {
  await prefs.setBool(cloudConflictKey(user), true);
  await clearCloudRetry(prefs, user);
  await prefs.setString(
    cloudStatusKey,
    'Há alterações diferentes nos dispositivos. Use Mesclar dispositivos.',
  );
}

/// Only an explicit login or first-backup action may bind a local library and
/// authorize a later create-only retry. Ordinary sync never enrolls a device.
Future<bool> markFirstCloudBackupPending(
  SharedPreferences prefs,
  String user,
) async {
  final owner = prefs.getString(cloudLocalOwnerKey);
  if (owner != null && owner != user) return false;
  if (prefs.getBool(cloudFirstBackupKey(user)) == true ||
      prefs.getInt(cloudRevisionKey(user)) != null ||
      prefs.getString(cloudDigestKey(user)) != null) {
    return true;
  }
  if (!await prefs.setString(cloudLocalOwnerKey, user) ||
      !await prefs.setBool(cloudFirstPendingKey(user), true)) {
    throw const CloudFailure('Não foi possível proteger a vinculação local.');
  }
  return true;
}

/// Library and integration backups are independent. An integration failure
/// cannot make an already-confirmed library revision look unsaved.
Future<void> syncCredentialCompanion(
  MiauCloud cloud,
  String user,
  SharedPreferences prefs, {
  bool force = false,
}) async {
  try {
    await _syncCredentialCompanion(cloud, user, prefs, force: force);
  } catch (_) {
    // Even an unavailable local status store must not invalidate a confirmed
    // library revision. The companion can be retried explicitly.
  }
}

Future<void> _syncCredentialCompanion(
  MiauCloud cloud,
  String user,
  SharedPreferences prefs, {
  bool force = false,
}) async {
  if (prefs.getString(cloudLocalOwnerKey) != user ||
      prefs.getBool(cloudResetPendingKey) == true) {
    return;
  }
  if (!force &&
      (prefs.getBool(cloudCredentialConflictKey(user)) == true ||
          !cloudRetryDue(prefs, user, credentials: true))) {
    return;
  }
  try {
    await IntegrationCredentialBackup(cloud).sync(user, prefs);
    await prefs.remove(cloudCredentialStatusKey(user));
    await prefs.remove(cloudCredentialConflictKey(user));
    await clearCloudRetry(prefs, user, credentials: true);
  } on CloudFailure catch (error) {
    if (error.code == 'credential_conflict') {
      await prefs.setBool(cloudCredentialConflictKey(user), true);
      await clearCloudRetry(prefs, user, credentials: true);
      await prefs.setString(
        cloudCredentialStatusKey(user),
        'Integrações diferentes. Revise cada integração em Ajustes.',
      );
    } else {
      await deferCloudRetry(prefs, user, credentials: true);
      await prefs.setString(
        cloudCredentialStatusKey(user),
        'Integrações pendentes. Tentaremos novamente.',
      );
    }
  } catch (_) {
    await deferCloudRetry(prefs, user, credentials: true);
    await prefs.setString(
      cloudCredentialStatusKey(user),
      'Integrações pendentes. Tentaremos novamente.',
    );
  }
}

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

/// Set once a copy may exist in SQLite, so signing out knows it must erase it.
const _cloudStoreUsedKey = 'miauboxd_cloud_base_in_sqlite';

/// Synced values that stay readable while the full base is only in SQLite.
String _cloudScalarsKey(String user) => 'miauboxd_cloud_scalars_$user';

Future<void> _savePointer(Future<bool> write) async {
  if (!await write) {
    throw const CloudFailure(
      'Não foi possível registrar a sincronização neste aparelho.',
    );
  }
}

Future<void> _saveScalars(
  SharedPreferences prefs,
  String user,
  Map<String, dynamic> payload,
) => _savePointer(
  prefs.setString(
    _cloudScalarsKey(user),
    jsonEncode({
      for (final key in cloudScalarKeys)
        key: ?(payload['preferences'] as Map)[key],
    }),
  ),
);

Future<bool> _writeCopy(
  SharedPreferences prefs,
  String user,
  CloudCopy kind,
  String digest,
  String payload,
) async {
  try {
    await CloudSyncStore.prepare();
    if (prefs.getBool(_cloudStoreUsedKey) != true &&
        !await prefs.setBool(_cloudStoreUsedKey, true)) {
      return false;
    }
    await CloudSyncStore.write(
      user,
      kind,
      digest,
      payload,
      basis: prefs.getString(cloudDigestKey(user)) ?? '',
    );
    return true;
  } catch (_) {
    return false;
  }
}

/// Records what both sides hold. The base is stored first and found by its
/// digest, so stopping at any point leaves either the previous state or this
/// one. The revision goes last: with an older revision the cloud is compared
/// again, never overwritten.
Future<void> recordCloudSync(
  SharedPreferences prefs,
  String user,
  int revision,
  Map<String, dynamic> payload,
) async {
  final digest = cloudDigest(payload);
  final raw = jsonEncode(payload);
  final stored = await _writeCopy(prefs, user, CloudCopy.base, digest, raw);
  if (!stored) {
    try {
      await prefs.setString(cloudBaseKey(user), raw);
    } catch (_) {
      // Without a base, a later divergence asks for a manual merge.
    }
  }
  await _saveScalars(prefs, user, payload);
  await _savePointer(prefs.setString(cloudDigestKey(user), digest));
  await _savePointer(prefs.setInt(cloudRevisionKey(user), revision));
  if (stored) {
    await prefs.remove(cloudBaseKey(user));
    try {
      await CloudSyncStore.remove(user, CloudCopy.sent);
    } catch (_) {
      // Made on top of another base, so it is already ignored.
    }
  }
  await prefs.setBool(cloudFirstBackupKey(user), true);
  await prefs.remove(cloudFirstPendingKey(user));
  await prefs.remove(cloudConflictKey(user));
  if ((prefs.getString(cloudStatusKey) ?? '').contains(
    'Use Mesclar dispositivos.',
  )) {
    await prefs.setString(cloudStatusKey, 'Biblioteca sincronizada.');
  }
  await clearCloudRetry(prefs, user);
}

Map<String, dynamic>? _matchingCopy(String? raw, String? digest) {
  if (raw == null || digest == null) return null;
  try {
    final payload = jsonDecode(raw) as Map<String, dynamic>;
    return cloudDigest(payload) == digest ? payload : null;
  } catch (_) {
    return null;
  }
}

/// The last confirmed copy, only while it matches the recorded digest.
Future<Map<String, dynamic>?> readCloudBase(
  SharedPreferences prefs,
  String user,
) async {
  final digest = prefs.getString(cloudDigestKey(user));
  if (digest == null) return null;
  try {
    final base = _matchingCopy(
      await CloudSyncStore.read(user, CloudCopy.base, digest: digest),
      digest,
    );
    if (base != null) return base;
  } catch (_) {
    // The old preference below also serves as a fallback.
  }
  return _matchingCopy(prefs.getString(cloudBaseKey(user)), digest);
}

// Explicit deletion intents for native-added books are device-local and
// account-scoped. Never persisted in the backup nor inferred from omission.
bool isNativeMiauyomiRecord(String id) => RegExp(
  r'^miauyomi-native:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
).hasMatch(id);
String nativeRemovalKey(String user) => 'miauboxd_cloud_native_removal_$user';
String nativeRestartKey(String user) => 'miauboxd_cloud_native_restart_$user';
Map<String, String> nativeRemovalIntents(SharedPreferences prefs, String user) {
  final raw = prefs.getString(nativeRemovalKey(user));
  if (raw == null) return {};
  try {
    final data = Map<String, String>.from(jsonDecode(raw) as Map);
    if (data.length > 1000 ||
        data.keys.any((key) => !isNativeMiauyomiRecord(key)) ||
        data.values.any(
          (value) => !RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ).hasMatch(value),
        )) {
      throw const FormatException('Invalid removal intent');
    }
    return data;
  } catch (_) {
    throw const CloudFailure(
      'Não foi possível recuperar as exclusões pendentes.',
    );
  }
}

Future<bool> saveNativeRemovalIntents(
  SharedPreferences prefs,
  String user,
  Map<String, String> entries,
) async {
  if (entries.length > 1000) return false;
  return entries.isEmpty
      ? prefs.remove(nativeRemovalKey(user))
      : prefs.setString(nativeRemovalKey(user), jsonEncode(entries));
}

List<Map<String, String>> nativeRemovalRecords(
  SharedPreferences prefs,
  String user,
  Map<String, dynamic> outgoing,
  CloudSnapshot? remote,
) {
  if (remote == null || prefs.getString(cloudLocalOwnerKey) != user) return [];
  final explicit = nativeRemovalIntents(prefs, user);
  if (explicit.isEmpty) return [];
  final remaining = validateCloudPayload(outgoing).map((e) => e.id).toSet();
  return [
    for (final e in validateCloudPayload(remote.payload))
      if (isNativeMiauyomiRecord(e.id) &&
          e.incarnationId != null &&
          explicit[e.id] == e.incarnationId &&
          !remaining.contains(e.id))
        {'record_id': e.id, 'incarnation_id': e.incarnationId!},
  ];
}

/// Undo is a new incarnation, as before. Native-added IDs themselves are
/// tombstoned remotely, so don't restore an old link by reusing the ID.
MediaEntry restoreRemovedWorkIdentity(MediaEntry entry) {
  final data = entry.toJson()..remove(incarnationIdKey);
  if (!isNativeMiauyomiRecord(entry.id)) return MediaEntry.fromJson(data);
  final minted = MediaEntry.fromJson(data)..ensureIncarnationId();
  data['id'] = 'custom:${minted.incarnationId}';
  data[incarnationIdKey] = minted.incarnationId;
  return MediaEntry.fromJson(data);
}

/// Restore the same local record/incarnation into a new cloud lineage only
/// after explicit owner confirmation. An automatic omission is never adoption.
List<Map<String, String>> nativeAdoptionRecords(
  SharedPreferences prefs,
  String user,
  Map<String, dynamic> outgoing,
  CloudSnapshot? remote, {
  required bool explicit,
}) {
  if (!explicit || prefs.getString(cloudLocalOwnerKey) != user) return [];
  final remoteIds = remote == null
      ? <String>{}
      : validateCloudPayload(remote.payload).map((e) => e.id).toSet();
  return [
    for (final e in validateCloudPayload(outgoing))
      if (isNativeMiauyomiRecord(e.id) &&
          e.incarnationId != null &&
          !remoteIds.contains(e.id))
        {'record_id': e.id, 'incarnation_id': e.incarnationId!},
  ];
}

/// Beside an unconfirmed upload: the digest of what was really sent.
const _sentDigestKey = 'sentDigest';

/// Sends [payload] after storing what this device holds now. If the answer is
/// lost, or the result cannot be applied here, the next sync recognizes its
/// own upload. [local] is not the merged payload on purpose: that one also has
/// changes by other devices that this library may never have received.
Future<int> sendCloudBackup(
  MiauCloud cloud,
  SharedPreferences prefs,
  String user,
  Map<String, dynamic> payload, {
  required Map<String, dynamic> local,
  required CloudSnapshot? remote,
  bool allowNativeAdoption = false,
  int? expectedAccountRevision,
}) async {
  final generation = MiauCloud.localAccountRevision.value;
  if (expectedAccountRevision != null &&
      expectedAccountRevision != generation) {
    throw const CloudFailure('A Conta Miau mudou.');
  }
  await _writeCopy(
    prefs,
    user,
    CloudCopy.sent,
    cloudDigest(local),
    jsonEncode({...local, _sentDigestKey: cloudDigest(payload)}),
  );
  if (generation != MiauCloud.localAccountRevision.value) {
    throw const CloudFailure('A Conta Miau mudou.');
  }
  final removals = nativeRemovalRecords(prefs, user, payload, remote);
  final restartFence = prefs.getString(nativeRestartKey(user));
  if (remote == null && restartFence != null) {
    await cloud.requireAccount(expectedUser: user);
    if (generation != MiauCloud.localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou.');
    }
  }
  final restart =
      remote == null &&
      restartFence != null &&
      restartFence == cloud.nativeSessionFence(user);
  final adoption = nativeAdoptionRecords(
    prefs,
    user,
    payload,
    remote,
    explicit: allowNativeAdoption || restart,
  );
  final adoptionReceipt = adoption.isEmpty
      ? null
      : await cloud.prepareNativeAdoption(
          remote?.revision,
          adoption,
          expectedUser: user,
        );
  if (generation != MiauCloud.localAccountRevision.value) {
    throw const CloudFailure('A Conta Miau mudou.');
  }
  final receipt = removals.isEmpty
      ? null
      : await cloud.prepareNativeRemovals(
          remote!.revision,
          removals,
          expectedUser: user,
        );
  if (generation != MiauCloud.localAccountRevision.value) {
    throw const CloudFailure('A Conta Miau mudou.');
  }
  final revision = await cloud.upload(
    {...payload, cloudRebuiltKey: cloudRebuilt(payload, remote)},
    expectedRevision: remote?.revision,
    expectedUser: user,
    nativeRemovalReceipt: receipt,
    nativeAdoptionReceipt: adoptionReceipt,
  );
  await cloud.requireAccount(expectedUser: user);
  if (generation != MiauCloud.localAccountRevision.value) {
    throw const CloudFailure('A Conta Miau mudou.');
  }
  if (removals.isNotEmpty) {
    final latest = nativeRemovalIntents(prefs, user);
    for (final row in removals) {
      if (latest[row['record_id']] == row['incarnation_id']) {
        latest.remove(row['record_id']);
      }
    }
    await saveNativeRemovalIntents(prefs, user, latest);
  }
  if (restart || adoptionReceipt != null) {
    await prefs.remove(nativeRestartKey(user));
  }
  return revision;
}

/// The unconfirmed upload, only while the base it was made on is current.
Future<Map<String, dynamic>?> readCloudLastSent(
  SharedPreferences prefs,
  String user,
) async {
  if (prefs.getBool(_cloudStoreUsedKey) != true) return null;
  try {
    final raw = await CloudSyncStore.read(
      user,
      CloudCopy.sent,
      basis: prefs.getString(cloudDigestKey(user)) ?? '',
    );
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

/// Moves the base out of the preferences, which are loaded whole into memory.
/// The old copy is erased only after the new one is read back; until then it
/// remains in use and the move is tried again.
Future<void> migrateCloudBase(SharedPreferences prefs, String user) async {
  final raw = prefs.getString(cloudBaseKey(user));
  final digest = prefs.getString(cloudDigestKey(user));
  if (raw == null || digest == null) return;
  try {
    if (await CloudSyncStore.read(user, CloudCopy.base, digest: digest) !=
        raw) {
      if (_matchingCopy(raw, digest) == null ||
          !await _writeCopy(prefs, user, CloudCopy.base, digest, raw) ||
          await CloudSyncStore.read(user, CloudCopy.base, digest: digest) !=
              raw) {
        return;
      }
    }
    await _saveScalars(prefs, user, jsonDecode(raw) as Map<String, dynamic>);
    await prefs.remove(cloudBaseKey(user));
  } catch (_) {
    // Keep using the old copy.
  }
}

/// Forgets what was synced with [user] without touching the library.
Future<void> forgetCloudSync(SharedPreferences prefs, String user) async {
  await prefs.remove(cloudRevisionKey(user));
  await prefs.remove(cloudDigestKey(user));
  await prefs.remove(cloudBaseKey(user));
  await prefs.remove(_cloudScalarsKey(user));
  if (prefs.getBool(_cloudStoreUsedKey) == true) {
    try {
      await CloudSyncStore.remove(user);
    } catch (_) {
      // Unreachable without its digest, and erased when signing out.
    }
  }
  await prefs.remove(cloudFirstPendingKey(user));
  await prefs.remove(cloudConflictKey(user));
  await prefs.remove(cloudCredentialStatusKey(user));
  await prefs.remove(cloudCredentialConflictKey(user));
  await prefs.remove(nativeRemovalKey(user));
  await prefs.remove(nativeRestartKey(user));
  await clearCloudRetry(prefs, user);
  await clearCloudRetry(prefs, user, credentials: true);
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
  // Explicit login must bind this local library even if a previous first
  // backup was recorded. Never silently move an already-owned library.
  if (owner != user && !await prefs.setString(cloudLocalOwnerKey, user)) {
    throw const CloudFailure('Não foi possível proteger a vinculação local.');
  }
  if (prefs.getBool(cloudFirstBackupKey(user)) == true) {
    return FirstCloudBackup.alreadySaved;
  }
  // Bind this local library before any upload; a later login to another
  // account must not silently copy it. Failed writes remain retryable.
  if (!await markFirstCloudBackupPending(prefs, user)) {
    return FirstCloudBackup.otherOwner;
  }
  final payload = cloudPayload(entries, prefs);
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote != null) {
    if (cloudDigest(receiveCloudPayload(remote.payload)) ==
        cloudDigest(payload)) {
      await recordCloudSync(prefs, user, remote.revision, payload);
      await prefs.setBool(cloudFirstBackupKey(user), true);
      return FirstCloudBackup.alreadySaved;
    }
    // No blind overwrite, including an existing backup on another device.
    await cloudConflict(prefs, user);
    return FirstCloudBackup.remoteExists;
  }
  final revision = await sendCloudBackup(
    cloud,
    prefs,
    user,
    payload,
    local: payload,
    remote: null,
  );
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
  var outgoing = payload;
  final remote = await cloud.fetch(expectedUser: user);
  await cloud.requireAccount(expectedUser: user);
  if (remote != null) {
    final theirs = receiveCloudPayload(remote.payload);
    final knownDigest = prefs.getString(cloudDigestKey(user));
    final knownRevision = prefs.getInt(cloudRevisionKey(user));
    if (cloudDigest(theirs) == digest ||
        (prefs.getBool(cloudResetPendingKey) == true && entries.isEmpty)) {
      return;
    }
    if (knownDigest != null && knownDigest == digest) {
      // Nothing changed here since the last sync, but an older app may have
      // written a cloud copy without data that exists only on this device.
      final plan = CloudMergePlan(
        payload,
        remote.payload,
        base: await readCloudBase(prefs, user) ?? payload,
        baseRevision: knownRevision,
        lastSent: await readCloudLastSent(prefs, user),
      );
      if (plan.conflicts.isNotEmpty) {
        throw const CloudFailure(
          'Existem dados diferentes na nuvem. Use Mesclar dispositivos antes de sair.',
        );
      }
      outgoing = plan.resolve(const {}, remotePreferences: false);
      if (cloudDigest(outgoing) == cloudDigest(theirs)) return;
    } else if (knownRevision != remote.revision || knownDigest == null) {
      throw const CloudFailure(
        'Existem dados diferentes na nuvem. Use Mesclar dispositivos antes de sair.',
      );
    } else {
      outgoing = receiveCloudPayload(payload, local: theirs);
    }
  } else if (prefs.getBool(cloudResetPendingKey) == true) {
    throw const CloudFailure(
      'Não foi possível encontrar o backup protegido. Não limpe os dados restantes.',
    );
  }
  final revision = await sendCloudBackup(
    cloud,
    prefs,
    user,
    outgoing,
    local: payload,
    remote: remote,
  );
  // Confirm that the stored copy is actually readable before clearing locally.
  final saved = await cloud.fetch(expectedUser: user);
  if (saved == null ||
      saved.revision != revision ||
      cloudDigest(saved.payload) != cloudDigest(outgoing)) {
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
  return cloudListKeys.every(
        (key) => (prefs.getStringList(key) ?? []).isEmpty,
      ) &&
      cloudScalarKeys.every((key) {
        final value = prefs.getString(key) ?? '';
        return value.isEmpty || !personalBookCatalogCanSync(value);
      });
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
  final received = receiveCloudPayload(remote.payload);
  final next = validateCloudPayload(received);
  if (!emptyAccountLibrary(entries, prefs)) return false;
  if (!await prefs.setString(cloudLocalOwnerKey, user)) {
    throw const CloudFailure('Não foi possível vincular a biblioteca.');
  }
  if (!await restore(next)) {
    throw const CloudFailure(
      'Não foi possível restaurar o backup. Tente novamente.',
    );
  }
  await restoreCloudExtras(received, prefs, replaceAll: true);
  await recordCloudSync(prefs, user, remote.revision, received);
  await prefs.setBool(cloudFirstBackupKey(user), true);
  await prefs.remove(cloudResetPendingKey);
  return true;
}

/// Account-owned preferences only; preserve device theme and catalog keys.
Future<void> clearAccountPreferences(SharedPreferences prefs) async {
  CloudDigestCache.clear();
  if (prefs.getBool(_cloudStoreUsedKey) == true) {
    try {
      await CloudSyncStore.clear();
    } catch (_) {
      throw const CloudFailure(
        'Não foi possível limpar todos os dados locais. Tente novamente.',
      );
    }
  }
  final keys = prefs
      .getKeys()
      .where(
        (key) =>
            cloudStringKeys.contains(key) ||
            cloudListKeys.contains(key) ||
            // URLs unsuitable for backup remain device-local as before.
            (cloudScalarKeys.contains(key) &&
                personalBookCatalogCanSync(prefs.getString(key) ?? '')) ||
            const {
              'library_v1',
              'release_calendar',
              'release_muted',
              'release_inbox_v1',
              'social_local_library_version',
              'social_sync_device_owner',
              'steam_last_sync',
              'steam_achievement_pending',
              'psn_last_sync',
              'psn_last_full_sync',
              'miauboxd_cloud_local_owner_v1',
              'miauboxd_cloud_auto_v1',
              'miauboxd_cloud_status_v1',
              'web_push_opt_in_v1',
            }.contains(key) ||
            key.startsWith('miauboxd_cloud_revision_') ||
            key.startsWith('miauboxd_cloud_digest_') ||
            key.startsWith('miauboxd_cloud_base_') ||
            key.startsWith('miauboxd_cloud_scalars_') ||
            key.startsWith('miauboxd_cloud_first_backup_') ||
            key.startsWith('miauboxd_cloud_pending_first_') ||
            key.startsWith('miauboxd_cloud_conflict_') ||
            key.startsWith('miauboxd_cloud_retry_') ||
            key.startsWith('miauboxd_cloud_native_removal_') ||
            key.startsWith('miauboxd_cloud_native_restart_') ||
            key.startsWith('miauboxd_cloud_credentials_') ||
            key.startsWith('social_sync_cursor:') ||
            key.startsWith('social_synced_local:') ||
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
  discoverHiddenRevision.value++;
  artistFavoritesRevision.value++;
}

/// Null when a person has to decide, including a result that is not valid.
({CloudMergePlan plan, Map<String, dynamic> payload})? _automaticMerge(
  Map<String, dynamic> local,
  Map<String, dynamic> remote,
  Map<String, dynamic> base, {
  required int? baseRevision,
  required Map<String, dynamic>? lastSent,
}) {
  try {
    final plan = CloudMergePlan(
      local,
      remote,
      base: base,
      baseRevision: baseRevision,
      lastSent: lastSent,
    );
    if (plan.conflicts.isNotEmpty) return null;
    return (
      plan: plan,
      payload: plan.resolve(const {}, remotePreferences: false),
    );
  } on FormatException {
    return null;
  }
}

bool cloudOperationBusy = false;
Future<void> automaticCloudBackup(
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  Future<bool> Function(Map<String, dynamic>, String)? applyRemote,
  bool force = false,
  bool revisionCheckFirst = false,
  bool deferRemoteApply = false,
  bool Function()? canContinue,
  http.Client? client,
}) async {
  if (cloudOperationBusy ||
      canContinue?.call() == false ||
      prefs.getBool(cloudResetPendingKey) == true ||
      (!force && !cloudAutomaticEnabled(prefs))) {
    return;
  }
  cloudOperationBusy = true;
  final transport = client ?? http.Client();
  final accountRevision = MiauCloud.localAccountRevision.value;
  bool allowed() =>
      canContinue?.call() != false &&
      MiauCloud.localAccountRevision.value == accountRevision &&
      prefs.getBool(cloudResetPendingKey) != true;
  String? retryUser = prefs.getString(cloudLocalOwnerKey);
  try {
    final cloud = MiauCloud(transport);
    await cloud.readSession();
    if (!allowed()) return;
    final user = cloud.userId;
    if (user == null) {
      await prefs.setString(
        cloudStatusKey,
        'Entre na Conta Miau para sincronizar.',
      );
      return;
    }
    final owner = prefs.getString(cloudLocalOwnerKey);
    retryUser = owner == user ? user : null;
    if (!force &&
        (cloudNeedsDecision(prefs, user) || !cloudRetryDue(prefs, user))) {
      return;
    }
    if (owner != null && owner != user) {
      await prefs.setBool(cloudAutoKey, false);
      await prefs.setString(
        cloudStatusKey,
        'A biblioteca está vinculada a outra Conta Miau.',
      );
      return;
    }
    // First, because the payload reads a value kept beside the base.
    if (owner == user) await migrateCloudBase(prefs, user);
    if (!allowed()) return;
    final preferences = _cloudPreferences(prefs);
    Map<String, dynamic>? encoded;
    String digestNow() => CloudDigestCache.read(
      entries,
      preferences,
      () => cloudDigest(encoded = _payloadOf(entries, preferences)),
    );
    var knownRevision = prefs.getInt(cloudRevisionKey(user));
    var knownDigest = prefs.getString(cloudDigestKey(user));
    if (revisionCheckFirst &&
        knownRevision != null &&
        digestNow() == knownDigest) {
      final current = await cloud.fetchRevision(expectedUser: user);
      if (!allowed()) return;
      if (current == knownRevision) {
        await clearCloudRetry(prefs, user);
        if ((prefs.getString(cloudStatusKey) ?? '').startsWith(
          'Backup pendente.',
        )) {
          await prefs.setString(cloudStatusKey, 'Biblioteca sincronizada.');
        }
        if (prefs.getInt(cloudRetryAtKey(user, credentials: true)) != null) {
          if (allowed()) {
            await syncCredentialCompanion(cloud, user, prefs, force: force);
          }
        }
        return;
      }
    }
    // Compared again because a work may have been edited while waiting.
    final localDigest = digestNow();
    final payload = encoded ?? _payloadOf(entries, preferences);
    final remote = await cloud.fetch(expectedUser: user);
    await cloud.requireAccount(expectedUser: user);
    if (!allowed()) return;
    Future<void> finish(String status) async {
      await prefs.setString(cloudLocalOwnerKey, user);
      if (allowed()) {
        await syncCredentialCompanion(cloud, user, prefs, force: force);
      }
      await prefs.setString(cloudStatusKey, status);
    }

    final theirs = remote == null ? null : receiveCloudPayload(remote.payload);
    if (remote != null && theirs != null) {
      final theirDigest = cloudDigest(theirs);
      if (theirDigest == localDigest) {
        await recordCloudSync(prefs, user, remote.revision, theirs);
        await finish('Biblioteca sincronizada.');
        return;
      }
      var lastSent = owner == user
          ? await readCloudLastSent(prefs, user)
          : null;
      final sentDigest = lastSent?.remove(_sentDigestKey);
      if (lastSent != null && sentDigest == theirDigest) {
        // The upload arrived and only its answer was lost. What this device
        // held then is the base; when the upload also had changes by others,
        // the older revision keeps them to be received.
        final digest = cloudDigest(lastSent);
        if (digest == theirDigest) knownRevision = remote.revision;
        if (knownRevision != null) {
          await recordCloudSync(prefs, user, knownRevision, lastSent);
          knownDigest = digest;
          lastSent = null;
        }
      }
      // Only a library already synced with this account merges by itself;
      // anything else follows the explicit merge flow.
      final linked = owner == user && knownRevision != null;
      final edited = localDigest != knownDigest;
      final base = !linked
          ? null
          : await readCloudBase(prefs, user) ?? (edited ? null : payload);
      if (base != null &&
          (!edited ||
              remote.revision != knownRevision ||
              _keysMissingFrom(payload, theirs).isNotEmpty)) {
        final merged = _automaticMerge(
          payload,
          remote.payload,
          base,
          baseRevision: knownRevision,
          lastSent: lastSent,
        );
        if (merged != null) {
          final mergedDigest = cloudDigest(merged.payload);
          final receives = mergedDigest != localDigest;
          // A persisted change can upload while its editor remains open, but
          // never merge remote changes over that editor's current snapshot.
          if (receives && deferRemoteApply) {
            if (!allowed()) return;
            await prefs.setString(
              cloudStatusKey,
              'Sincronização pendente: feche a ficha para receber as alterações.',
            );
            return;
          }
          final gaps = edited || mergedDigest == theirDigest
              ? null
              : merged.plan.gaps(merged.payload);
          // What an older app left out goes with the next real change. Sending
          // it now would alternate forever with that app.
          final sends =
              mergedDigest != theirDigest && !(gaps?.onlyGaps ?? false);
          if (!receives || applyRemote != null) {
            var revision = remote.revision;
            if (sends) {
              revision = await sendCloudBackup(
                cloud,
                prefs,
                user,
                merged.payload,
                local: payload,
                remote: remote,
              );
              if (!allowed()) return;
            }
            if (receives && !await applyRemote!(merged.payload, localDigest)) {
              // Everything held here was sent, so later edits start from it.
              // The older revision keeps the rest to be received.
              if (sends && allowed()) {
                await recordCloudSync(prefs, user, knownRevision!, payload);
              }
              await prefs.setString(
                cloudStatusKey,
                'Sincronização pendente: a biblioteca local mudou. Tente novamente.',
              );
              return;
            }
            await recordCloudSync(prefs, user, revision, {
              ...merged.payload,
              if (!sends) ...?gaps?.markers,
            });
            await finish(
              !receives
                  ? 'Biblioteca sincronizada.'
                  : sends
                  ? 'Alterações dos dispositivos sincronizadas.'
                  : 'Alterações da nuvem recebidas.',
            );
            return;
          }
        }
      } else if (linked &&
          base == null &&
          cloudDigest(receiveCloudPayload(remote.payload, local: payload)) ==
              localDigest) {
        // The local edit only adds to what the cloud holds.
        final revision = await sendCloudBackup(
          cloud,
          prefs,
          user,
          payload,
          local: payload,
          remote: remote,
        );
        await recordCloudSync(prefs, user, revision, payload);
        await finish('Biblioteca sincronizada.');
        return;
      }
    }
    if (remote?.revision != knownRevision ||
        (remote != null && knownRevision == null)) {
      await cloudConflict(prefs, user);
      return;
    }
    if (remote == null && knownRevision == null) {
      if (owner != user ||
          knownDigest != null ||
          prefs.getBool(cloudFirstPendingKey(user)) != true) {
        await cloudConflict(prefs, user);
        return;
      }
      final revision = await sendCloudBackup(
        cloud,
        prefs,
        user,
        payload,
        local: payload,
        remote: null,
      );
      await recordCloudSync(prefs, user, revision, payload);
      await prefs.setString(cloudStatusKey, 'Primeiro backup protegido.');
      if (allowed()) {
        await syncCredentialCompanion(cloud, user, prefs, force: force);
      }
      return;
    }
    if (localDigest == knownDigest) {
      await cloudConflict(prefs, user);
      return;
    }
    // Never drop from the cloud a preference this device has yet to receive.
    final outgoing = theirs == null
        ? payload
        : (receiveCloudPayload(payload, local: theirs)..remove(cloudUnsentKey));
    final revision = await sendCloudBackup(
      cloud,
      prefs,
      user,
      outgoing,
      local: payload,
      remote: remote,
    );
    await recordCloudSync(prefs, user, revision, outgoing);
    await finish('Backup automático atualizado.');
  } catch (error) {
    final user = retryUser;
    if (allowed() &&
        user != null &&
        prefs.getString(cloudLocalOwnerKey) == user) {
      if (error is CloudFailure &&
          (error.code == 'native_removal_required' ||
              error.code == 'native_adoption_required')) {
        await cloudConflict(prefs, user);
        await prefs.setString(cloudStatusKey, error.message);
      } else {
        await deferCloudRetry(prefs, user);
        await prefs.setString(
          cloudStatusKey,
          'Backup pendente. Tentaremos novamente automaticamente.',
        );
      }
    }
  } finally {
    if (client == null) transport.close();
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

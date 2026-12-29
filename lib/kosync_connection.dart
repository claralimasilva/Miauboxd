import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

enum KoSyncConnectionResult {
  ok,
  invalidCredentials,
  incompatible,
  unavailable,
}

Uri? normalizeKoSyncServer(String input) {
  final raw = input.trim();
  if (raw.isEmpty || raw.length > 512 || raw.contains('\\')) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.pathSegments.any(
        (p) => p == '.' || p == '..' || p.contains('/') || p.contains('\\'),
      )) {
    return null;
  }
  final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
  return uri.replace(path: '$path/');
}

class KoSyncCredentials {
  const KoSyncCredentials({
    required this.server,
    required this.user,
    required this.key,
    this.autoResumeToken,
    this.sendOnClose = false,
  });

  final Uri server;
  final String user;
  final String key;
  final String? autoResumeToken;
  final bool sendOnClose;

  KoSyncCredentials withAutoResume(String? token, {bool? send}) =>
      KoSyncCredentials(
        server: server,
        user: user,
        key: key,
        autoResumeToken: token,
        sendOnClose: token != null && (send ?? sendOnClose),
      );

  bool sameConnection(KoSyncCredentials other) =>
      server == other.server && user == other.user && key == other.key;

  factory KoSyncCredentials.fromPassword(
    Uri server,
    String user,
    String password,
  ) => KoSyncCredentials(
    server: server,
    user: user,
    // The KOReader wire protocol uses this derived key as the credential.
    key: md5.convert(utf8.encode(password)).toString(),
  );

  Map<String, String> get headers => {
    'Accept': 'application/vnd.koreader.v1+json',
    'x-auth-user': user,
    'x-auth-key': key,
  };
}

class KoSyncConnection {
  const KoSyncConnection(this.client);

  final http.Client client;

  Future<KoSyncConnectionResult> test(KoSyncCredentials credentials) async {
    final normalized = normalizeKoSyncServer(credentials.server.toString());
    if (normalized == null ||
        credentials.user.isEmpty ||
        credentials.user.length > 128 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(credentials.user) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(credentials.key)) {
      return KoSyncConnectionResult.incompatible;
    }
    try {
      final request = http.Request('GET', normalized.resolve('users/auth'))
        ..followRedirects = false
        ..headers.addAll(credentials.headers);
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 10),
        )) {
          if (bytes.length + chunk.length > 4096) {
            return KoSyncConnectionResult.incompatible;
          }
          bytes.addAll(chunk);
        }
        try {
          final payload = jsonDecode(utf8.decode(bytes));
          return payload is Map<String, dynamic> &&
                  payload['authorized'] == 'OK'
              ? KoSyncConnectionResult.ok
              : KoSyncConnectionResult.incompatible;
        } on FormatException {
          return KoSyncConnectionResult.incompatible;
        }
      }
      await response.stream.listen(null).cancel();
      return switch (response.statusCode) {
        401 || 403 => KoSyncConnectionResult.invalidCredentials,
        >= 300 && < 400 || 404 || 405 => KoSyncConnectionResult.incompatible,
        _ => KoSyncConnectionResult.unavailable,
      };
    } on Exception {
      return KoSyncConnectionResult.unavailable;
    }
  }
}

/// This key is deliberately not in the integration-credential backup allowlist.
class KoSyncLocalSettings {
  KoSyncLocalSettings(
    String scope, {
    this.storage = const FlutterSecureStorage(),
  }) : _key = 'kosync_local_v1:${Uri.encodeComponent(scope)}';

  final FlutterSecureStorage storage;
  final String _key;

  // Dialogs and readers use different instances; serialize by owner scope.
  static final _mutations = <String, Future<void>>{};
  static final _revisions = <String, int>{};

  int get mutationRevision => _revisions[_key] ?? 0;
  bool isStableAt(int revision) =>
      mutationRevision == revision && !_mutations.containsKey(_key);

  Future<T> _mutate<T>(Future<T> Function() action) {
    // Invalidate in-flight resume eligibility synchronously, before storage IO.
    _revisions[_key] = mutationRevision + 1;
    final previous = _mutations[_key] ?? Future<void>.value();
    final result = previous.then<T>((_) => action());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _mutations[_key] = tail;
    unawaited(
      tail.whenComplete(() {
        if (identical(_mutations[_key], tail)) _mutations.remove(_key);
      }),
    );
    return result;
  }

  static bool _sameSnapshot(
    KoSyncCredentials? first,
    KoSyncCredentials? second,
  ) => first == null
      ? second == null
      : second != null &&
            first.sameConnection(second) &&
            first.autoResumeToken == second.autoResumeToken &&
            first.sendOnClose == second.sendOnClose;

  /// Random local pseudonym for this installation and owner, never a device
  /// serial, account identifier, or KOSync username.
  Future<String> deviceId() async {
    final key = '$_key:device';
    final old = await storage.read(key: key);
    final hex = RegExp(r'^[a-f0-9]{32}$');
    if (old != null && hex.hasMatch(old)) return old;
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    await storage.write(key: key, value: id);
    return id;
  }

  Future<KoSyncCredentials?> read() async {
    final raw = await storage.read(key: _key);
    if (raw == null) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic>) return null;
      final server = normalizeKoSyncServer(value['server'] as String? ?? '');
      final user = value['user'];
      final key = value['key'];
      if (server == null ||
          user is! String ||
          key is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(key)) {
        return null;
      }
      final rawToken = value['autoResumeToken'];
      final token =
          rawToken is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(rawToken)
          ? rawToken
          : null;
      return KoSyncCredentials(
        server: server,
        user: user,
        key: key,
        autoResumeToken: token,
        sendOnClose: token != null && value['sendOnClose'] == true,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> _saveUnlocked(KoSyncCredentials config) => storage.write(
    key: _key,
    value: jsonEncode({
      'server': config.server.toString(),
      'user': config.user,
      'key': config.key,
      if (config.autoResumeToken != null)
        'autoResumeToken': config.autoResumeToken,
      if (config.sendOnClose) 'sendOnClose': true,
    }),
  );

  // Explicit connection replacement cannot resurrect a revoked token.
  Future<void> save(KoSyncCredentials config) =>
      _mutate(() => _saveUnlocked(config.withAutoResume(null)));

  Future<KoSyncCredentials?> saveVerified(
    KoSyncCredentials? captured,
    KoSyncCredentials verified,
  ) => _mutate(() async {
    final fresh = await read();
    if (!_sameSnapshot(fresh, captured)) return null;
    final same = fresh != null && fresh.sameConnection(verified);
    final next = verified.withAutoResume(
      same ? fresh.autoResumeToken : null,
      send: same && fresh.sendOnClose,
    );
    await _saveUnlocked(next);
    return next;
  });

  Future<KoSyncCredentials?> setAutoResume(
    KoSyncCredentials captured,
    bool enabled,
  ) => _mutate(() async {
    final fresh = await read();
    if (fresh == null || !_sameSnapshot(fresh, captured)) return null;
    final random = Random.secure();
    final token = enabled
        ? fresh.autoResumeToken ??
              List.generate(
                16,
                (_) => random.nextInt(256),
              ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()
        : null;
    final updated = fresh.withAutoResume(token);
    await _saveUnlocked(updated);
    return updated;
  });

  Future<KoSyncCredentials?> setAutoSend(
    KoSyncCredentials captured,
    bool enabled,
  ) => _mutate(() async {
    final fresh = await read();
    if (fresh == null ||
        fresh.autoResumeToken == null ||
        !_sameSnapshot(fresh, captured)) {
      return null;
    }
    final updated = fresh.withAutoResume(fresh.autoResumeToken, send: enabled);
    await _saveUnlocked(updated);
    return updated;
  });

  Future<void> remove() => _mutate(() => storage.delete(key: _key));
}

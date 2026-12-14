import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'library.dart';
import 'library_backup.dart';
import 'collections.dart';
import 'miau_rewards.dart';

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
  const CloudFailure(this.message);
  final String message;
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
  MiauCloud(this.client, {FlutterSecureStorage? secure})
    : secure = secure ?? const FlutterSecureStorage();
  final http.Client client;
  final FlutterSecureStorage secure;
  static const sessionKey = 'miauboxd_cloud_session_v1';
  Map<String, dynamic>? session;
  String? get userId => (session?['user'] as Map?)?['id'] as String?;
  String? get email => (session?['user'] as Map?)?['email'] as String?;
  Future<void> readSession() async {
    final raw = await secure.read(key: sessionKey);
    if (raw != null) session = jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> _save(Map<String, dynamic> data) async {
    if (data['access_token'] is! String || data['refresh_token'] is! String) {
      throw const CloudFailure('Confirme seu e-mail antes de entrar.');
    }
    data['local_expiry'] =
        DateTime.now().millisecondsSinceEpoch +
        ((data['expires_in'] as num? ?? 3600) * 1000).toInt();
    await secure.write(key: sessionKey, value: jsonEncode(data));
    session = data;
  }

  Future<Map<String, dynamic>> _auth(
    String path,
    Map<String, dynamic> body, {
    Map<String, String>? query,
  }) async {
    final response = await client
        .post(
          Uri.parse('$cloudUrl/auth/v1/$path').replace(queryParameters: query),
          headers: {'apikey': cloudKey, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const CloudFailure(
        'Não foi possível autenticar. Confira os dados ou a conexão.',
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

  Future<void> signOut() async {
    await secure.delete(key: sessionKey);
    session = null;
  }

  Future<Map<String, String>> headers() async {
    if (session == null) await readSession();
    if (session == null) throw const CloudFailure('Entre na sua conta.');
    if ((session!['local_expiry'] as num? ?? 0) <
        DateTime.now().millisecondsSinceEpoch + 60000) {
      await _save(
        await _auth(
          'token',
          {'refresh_token': session!['refresh_token']},
          query: {'grant_type': 'refresh_token'},
        ),
      );
    }
    return {
      'apikey': cloudKey,
      'Authorization': 'Bearer ${session!['access_token']}',
      'Content-Type': 'application/json',
      'Prefer': 'return=representation',
    };
  }

  Uri _uri({int? revision}) =>
      Uri.parse('$cloudUrl/rest/v1/miau_backups').replace(
        queryParameters: {
          'user_id': 'eq.$userId',
          'app_id': 'eq.$cloudApp',
          if (revision != null) 'revision': 'eq.$revision',
        },
      );
  Future<CloudSnapshot?> fetch() async {
    final h = await headers();
    final response = await client
        .get(_uri(), headers: h)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) {
      throw const CloudFailure('Não foi possível consultar a nuvem.');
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
  }) async {
    validateCloudPayload(payload);
    final h = await headers();
    final response = expectedRevision == null
        ? await client
              .post(
                Uri.parse('$cloudUrl/rest/v1/miau_backups'),
                headers: h,
                body: jsonEncode({
                  'user_id': userId,
                  'app_id': cloudApp,
                  'payload': payload,
                }),
              )
              .timeout(const Duration(seconds: 30))
        : await client
              .patch(
                _uri(revision: expectedRevision),
                headers: h,
                body: jsonEncode({'payload': payload}),
              )
              .timeout(const Duration(seconds: 30));
    if (response.statusCode == 409) {
      throw const CloudFailure(
        'Outro dispositivo alterou o backup. Consulte a nuvem novamente.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const CloudFailure('Não foi possível enviar o backup.');
    }
    final rows = jsonDecode(response.body) as List;
    if (rows.isEmpty) {
      throw const CloudFailure(
        'O backup mudou em outro dispositivo. Nenhum dado foi sobrescrito.',
      );
    }
    return (rows.single as Map)['revision'] as int;
  }

  Future<void> delete(int revision) async {
    final h = await headers();
    final response = await client
        .delete(_uri(revision: revision), headers: h)
        .timeout(const Duration(seconds: 20));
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
}

bool cloudOperationBusy = false;
Future<void> automaticCloudBackup(
  List<MediaEntry> entries,
  SharedPreferences prefs, {
  Future<bool> Function(Map<String, dynamic>, String)? applyRemote,
}) async {
  if (cloudOperationBusy || !(prefs.getBool(cloudAutoKey) ?? false)) return;
  cloudOperationBusy = true;
  final client = http.Client();
  try {
    final cloud = MiauCloud(client);
    await cloud.readSession();
    final user = cloud.userId;
    if (user == null) return;
    final payload = cloudPayload(entries, prefs);
    final localDigest = cloudDigest(payload);
    final knownRevision = prefs.getInt(cloudRevisionKey(user));
    final knownDigest = prefs.getString(cloudDigestKey(user));
    final remote = await cloud.fetch();
    if (remote != null &&
        knownRevision != null &&
        remote.revision != knownRevision &&
        localDigest == knownDigest &&
        applyRemote != null) {
      validateCloudPayload(remote.payload);
      if (await applyRemote(remote.payload, localDigest)) {
        await recordCloudSync(prefs, user, remote.revision, remote.payload);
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
    if (localDigest == knownDigest) return;
    final revision = await cloud.upload(
      payload,
      expectedRevision: knownRevision,
    );
    await recordCloudSync(prefs, user, revision, payload);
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

class CloudMergePlan {
  const CloudMergePlan(this.local, this.remote);
  final Map<String, dynamic> local, remote;
  List<MediaEntry> get localEntries => validateCloudPayload(local);
  List<MediaEntry> get remoteEntries => validateCloudPayload(remote);
  List<String> get conflicts {
    final byId = {for (final e in localEntries) e.id: e};
    return [
      for (final e in remoteEntries)
        if (byId.containsKey(e.id) &&
            jsonEncode(canonicalCloudValue(byId[e.id]!.toJson())) !=
                jsonEncode(canonicalCloudValue(e.toJson())))
          e.id,
    ];
  }

  Map<String, dynamic> resolve(
    Set<String> preferRemote, {
    required bool remotePreferences,
  }) {
    final entries = {for (final e in localEntries) e.id: e};
    for (final e in remoteEntries) {
      if (!entries.containsKey(e.id) || preferRemote.contains(e.id)) {
        entries[e.id] = e;
      }
    }
    final result = <String, dynamic>{
      'library': jsonDecode(LibraryBackup.encode(entries.values.toList())),
      'preferences': (remotePreferences ? remote : local)['preferences'],
    };
    validateCloudPayload(result);
    return result;
  }
}

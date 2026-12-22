import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_backup.dart';
import 'integration_http.dart';
import 'library_backup.dart';

enum CredentialBackupChoice { automatic, local, remote }

/// A conflict preview contains only integration labels and digests; never keys
/// or tokens. Decisions are invalidated if either side changes before saving.
class CredentialConflictPreview {
  const CredentialConflictPreview(
    this.groups,
    this.localDigest,
    this.remoteDigest,
    this.revision,
  );
  final List<String> groups;
  final String localDigest, remoteDigest;
  final int revision;
}

/// Private companion backup. No Miau password/session or derived IGDB token.
class IntegrationCredentialBackup {
  IntegrationCredentialBackup(this.cloud);
  final MiauCloud cloud;
  static const groups = <String, Set<String>>{
    'OMDb': {'omdb'},
    'RAWG': {'rawg'},
    'TMDB': {'tmdb'},
    'Steam': {'steam_api_key', 'steam_id'},
    'PlayStation': {'psn_access_token', 'psn_authorization_v1'},
    'IGDB': {'igdb_client_id', 'igdb_client_secret'},
  };
  static Map<String, String> groupValues(
    Map<String, String> values,
    String group,
  ) => {
    for (final key in groups[group]!)
      if (values.containsKey(key)) key: values[key]!,
  };
  static String baselineKey(String user) =>
      'miauboxd_credential_baseline:$user';
  static Map<String, String> decode(Object? raw) {
    if (raw is! Map) {
      throw const CloudFailure('Backup de integrações inválido.');
    }
    final result = <String, String>{};
    for (final item in raw.entries) {
      final value = item.value;
      if (!LibraryBackup.credentialKeys.contains(item.key) ||
          value is! String ||
          value.isEmpty ||
          value.length > 16384) {
        throw const CloudFailure('Backup de integrações inválido.');
      }
      result[item.key as String] = value;
    }
    return result;
  }

  static String digest(Map<String, String> values) =>
      sha256.convert(utf8.encode(cloudValue(values))).toString();
  Future<Map<String, String>> readLocal() async {
    final values = <String, String>{};
    for (final key in LibraryBackup.credentialKeys) {
      final value = await cloud.secure.read(key: key);
      if (value != null && value.isNotEmpty) values[key] = value;
    }
    return decode(values);
  }

  Uri _uri(String user, {int? revision}) =>
      Uri.parse('$cloudUrl/rest/v1/miauboxd_credential_backups').replace(
        queryParameters: {
          'user_id': 'eq.$user',
          if (revision != null) 'revision': 'eq.$revision',
          'select': 'revision,payload',
        },
      );
  Future<({int revision, Map<String, String> values})?> _fetch(
    String user,
  ) async {
    final headers = await cloud.headers(expectedUser: user);
    final response = await IntegrationHttp(
      cloud.client,
      const Duration(seconds: 20),
    ).get(_uri(user), headers: headers);
    await cloud.requireAccount(expectedUser: user);
    if (response.statusCode != 200) {
      throw const CloudFailure(
        'Não foi possível consultar o backup das integrações.',
      );
    }
    final rows = jsonDecode(response.body) as List;
    if (rows.isEmpty) return null;
    final row = rows.single as Map;
    return (revision: row['revision'] as int, values: decode(row['payload']));
  }

  Future<void> _restore(
    String user,
    Map<String, String> before,
    Map<String, String> values,
  ) async {
    if (digest(await readLocal()) != digest(before)) {
      throw const CloudFailure('As integrações mudaram. Tente novamente.');
    }
    for (final key in LibraryBackup.credentialKeys) {
      await cloud.requireAccount(expectedUser: user);
      if (values[key] == before[key]) continue;
      if (values.containsKey(key)) {
        await cloud.secure.write(key: key, value: values[key]);
      } else {
        await cloud.secure.delete(key: key);
      }
    }
    if (before['igdb_client_id'] != values['igdb_client_id'] ||
        before['igdb_client_secret'] != values['igdb_client_secret']) {
      await cloud.secure.delete(key: 'igdb_access_token');
      await cloud.secure.delete(key: 'igdb_token_expiry');
    }
    if (digest(await readLocal()) != digest(values)) {
      throw const CloudFailure(
        'Não foi possível restaurar todas as integrações.',
      );
    }
  }

  Future<CredentialConflictPreview?> preview(
    String user,
    SharedPreferences prefs,
  ) async {
    await cloud.requireAccount(expectedUser: user);
    if (prefs.getString(cloudLocalOwnerKey) != user) {
      throw const CloudFailure(
        'Vincule a biblioteca à conta antes de sincronizar integrações.',
      );
    }
    final local = await readLocal();
    final remote = await _fetch(user);
    if (remote == null) return null;
    final different = [
      for (final group in groups.keys)
        if (digest(groupValues(local, group)) !=
            digest(groupValues(remote.values, group)))
          group,
    ];
    return CredentialConflictPreview(
      different,
      digest(local),
      digest(remote.values),
      remote.revision,
    );
  }

  /// First contact merges nonconflicting keys; diverging changes require choice.
  Future<void> sync(
    String user,
    SharedPreferences prefs, {
    CredentialBackupChoice choice = CredentialBackupChoice.automatic,
    CredentialConflictPreview? expectedPreview,
    Map<String, CredentialBackupChoice>? decisions,
    bool expectedAbsent = false,
  }) async {
    await cloud.requireAccount(expectedUser: user);
    if (prefs.getString(cloudLocalOwnerKey) != user) {
      throw const CloudFailure(
        'Vincule a biblioteca à conta antes de sincronizar integrações.',
      );
    }
    final local = await readLocal();
    final remote = await _fetch(user);
    final base = await cloud.secure.read(key: baselineKey(user));
    if (expectedAbsent && remote != null) {
      throw const CloudFailure('As integrações mudaram. Revise novamente.');
    }
    Map<String, String> chosen = local;
    if (expectedPreview != null || decisions != null) {
      if (expectedPreview == null ||
          decisions == null ||
          remote == null ||
          remote.revision != expectedPreview.revision ||
          digest(local) != expectedPreview.localDigest ||
          digest(remote.values) != expectedPreview.remoteDigest ||
          decisions.length != expectedPreview.groups.length ||
          !expectedPreview.groups.every(
            (group) =>
                groups.containsKey(group) &&
                decisions[group] != null &&
                decisions[group] != CredentialBackupChoice.automatic,
          )) {
        throw const CloudFailure('As integrações mudaram. Revise novamente.');
      }
      chosen = {...local};
      for (final group in expectedPreview.groups) {
        if (decisions[group] == CredentialBackupChoice.remote) {
          for (final key in groups[group]!) {
            chosen.remove(key);
          }
          chosen.addAll(groupValues(remote.values, group));
        }
      }
    } else if (remote == null) {
      if (local.isEmpty) return;
      if (base != null && choice != CredentialBackupChoice.local) {
        throw const CloudFailure(
          'Backup de integrações ausente. Revise as integrações antes de recriá-lo.',
          code: 'credential_conflict',
        );
      }
    } else {
      final other = remote.values;
      final localHash = digest(local), remoteHash = digest(other);
      if (localHash == remoteHash) {
        await cloud.secure.write(key: baselineKey(user), value: localHash);
        return;
      }
      if (choice == CredentialBackupChoice.remote ||
          (choice == CredentialBackupChoice.automatic &&
              (localHash == base || (base == null && local.isEmpty)))) {
        chosen = other;
      } else if (choice == CredentialBackupChoice.local ||
          (choice == CredentialBackupChoice.automatic && remoteHash == base)) {
        chosen = choice == CredentialBackupChoice.local && base == null
            ? {...other, ...local}
            : local;
      } else if (base == null &&
          groups.keys.every((group) {
            final here = groupValues(local, group);
            final there = groupValues(other, group);
            return here.isEmpty ||
                there.isEmpty ||
                digest(here) == digest(there);
          })) {
        chosen = {...other, ...local};
      } else {
        throw const CloudFailure(
          'Integrações diferentes nos dispositivos. Revise cada integração.',
          code: 'credential_conflict',
        );
      }
    }
    if (digest(await readLocal()) != digest(local)) {
      throw const CloudFailure('As integrações mudaram. Tente novamente.');
    }
    if (remote == null || digest(chosen) != digest(remote.values)) {
      final headers = await cloud.headers(expectedUser: user);
      final transport = IntegrationHttp(
        cloud.client,
        const Duration(seconds: 20),
      );
      final body = jsonEncode({'payload': chosen});
      final response = remote == null
          ? await transport.post(
              Uri.parse('$cloudUrl/rest/v1/miauboxd_credential_backups'),
              headers: headers,
              body: body,
            )
          : await transport.patch(
              _uri(user, revision: remote.revision),
              headers: headers,
              body: body,
            );
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          (jsonDecode(response.body) as List).isEmpty) {
        throw const CloudFailure(
          'O backup das integrações mudou ou não foi salvo. Tente novamente.',
        );
      }
      final verified = await _fetch(user);
      if (verified == null || digest(verified.values) != digest(chosen)) {
        throw const CloudFailure(
          'Não foi possível confirmar o backup das integrações.',
        );
      }
    }
    if (digest(chosen) != digest(local)) await _restore(user, local, chosen);
    await cloud.requireAccount(expectedUser: user);
    await cloud.secure.write(key: baselineKey(user), value: digest(chosen));
  }
}

Future<void> clearIntegrationCredentials(
  FlutterSecureStorage secure,
  String? user,
) async {
  for (final key in {
    ...LibraryBackup.credentialKeys,
    'igdb_access_token',
    'igdb_token_expiry',
    if (user != null) IntegrationCredentialBackup.baselineKey(user),
  }) {
    await secure.delete(key: key);
  }
}

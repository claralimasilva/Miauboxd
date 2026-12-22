import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_failure.dart';

const androidServices = MethodChannel('com.clara.miauboxd/app');

int compareVersions(String a, String b) {
  List<int> parts(String s) => s
      .replaceFirst(RegExp(r'^v'), '')
      .split('+')
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final left = parts(a);
  final right = parts(b);
  for (
    var i = 0;
    i < (left.length > right.length ? left.length : right.length);
    i++
  ) {
    final x = i < left.length ? left[i] : 0;
    final y = i < right.length ? right[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

class ReleaseUpdate {
  const ReleaseUpdate(
    this.version,
    this.notes,
    this.apk,
    this.checksum,
    this.sha256Digest,
  );
  final String version;
  final String notes;
  final Uri apk;
  final Uri checksum;
  final String sha256Digest;

  static ReleaseUpdate fromManifest(Map<String, dynamic> data) {
    final tag = data['tag'];
    if (data['schema'] != 1 ||
        data['app'] != 'miauboxd' ||
        tag is! String ||
        !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) {
      throw const FormatException('Manifesto de atualização inválido.');
    }
    final url =
        'https://github.com/claralimasilva/Miauboxd/releases/download/$tag/miauboxd.apk';
    final digest = data['sha256'];
    final notes = data['notes'];
    if (data['apkUrl'] != url ||
        data['checksumUrl'] != '$url.sha256' ||
        digest is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
        notes is! String ||
        notes.length > 16000) {
      throw const FormatException('Arquivos da atualização inválidos.');
    }
    return ReleaseUpdate(
      tag.substring(1),
      notes,
      Uri.parse(url),
      Uri.parse('$url.sha256'),
      digest,
    );
  }
}

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message);
  final String message;
}

Future<bool> verifyApkDigest(File file, String expected) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString() == expected;
}

int updateRetryAt(DateTime now, Map<String, String> headers) {
  var until = now.add(const Duration(minutes: 1)).millisecondsSinceEpoch;
  final retry = headers['retry-after'];
  if (retry != null) {
    final seconds = int.tryParse(retry);
    if (seconds != null && seconds >= 0) {
      final value = now.add(Duration(seconds: seconds)).millisecondsSinceEpoch;
      if (value > until) until = value;
    } else {
      try {
        final value = HttpDate.parse(retry).millisecondsSinceEpoch;
        if (value > until) until = value;
      } on FormatException {
        // Ignore malformed retry headers.
      } on HttpException {
        // Ignore malformed HTTP dates.
      }
    }
  }
  final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
  if (reset != null && reset * 1000 > until) until = reset * 1000;
  return until;
}

class AppUpdater {
  static final sources = [
    Uri.parse('https://claralimasilva.github.io/Miauboxd/version.json'),
    Uri.parse(
      'https://github.com/claralimasilva/Miauboxd/releases/latest/download/version.json',
    ),
  ];
  static const _cacheKey = 'miauboxd_update_manifest_v1';
  static const _timeKey = 'miauboxd_update_manifest_checked_at_v1';
  static const _ttl = Duration(minutes: 5);
  static const _intentKey = 'miauboxd_update_intent_v1';

  // Persist only an accepted release identity, never an arbitrary filesystem
  // path or APK URL. Every attempt uses the official validated manifest and
  // still opens Android's confirmation screen.
  static String intentIdentity(ReleaseUpdate release) =>
      '${release.version}:${release.sha256Digest}';

  static bool hasIntent(SharedPreferences prefs, ReleaseUpdate release) =>
      prefs.getString(_intentKey) == intentIdentity(release);

  static Future<void> rememberIntent(
    SharedPreferences prefs,
    ReleaseUpdate release,
  ) async {
    if (!await prefs.setString(_intentKey, intentIdentity(release))) {
      throw StateError('Não foi possível guardar a atualização.');
    }
  }

  static Future<void> clearIntent(SharedPreferences prefs) async {
    await prefs.remove(_intentKey);
  }

  Future<ReleaseUpdate>? _pending;
  bool _pendingForced = false;
  static bool _installing = false;
  static const _maxApkBytes = 300 * 1024 * 1024;

  Future<ReleaseUpdate?> check({
    http.Client? client,
    String? installedVersion,
    SharedPreferences? preferences,
    DateTime Function()? clock,
    bool forceRefresh = false,
  }) async {
    final installed =
        installedVersion ?? (await PackageInfo.fromPlatform()).version;
    final prefs = preferences ?? await SharedPreferences.getInstance();
    // A manual check must not reuse a cached automatic check.
    final previous = _pending;
    if (forceRefresh && previous != null && !_pendingForced) {
      try {
        await previous;
      } catch (_) {
        // The fresh check below reports its own result.
      }
      if (identical(_pending, previous)) _pending = null;
    }
    if (_pending == null) {
      _pendingForced = forceRefresh;
      _pending = _latest(
        prefs,
        client,
        clock ?? DateTime.now,
        forceRefresh: forceRefresh,
      );
    }
    final future = _pending!;
    try {
      final update = await future;
      if (compareVersions(update.version, installed) <= 0) {
        await clearIntent(prefs);
        return null;
      }
      // Never carry an earlier acceptance to another release or digest.
      if (prefs.containsKey(_intentKey) && !hasIntent(prefs, update)) {
        await clearIntent(prefs);
      }
      return update;
    } finally {
      if (identical(_pending, future)) {
        _pending = null;
        _pendingForced = false;
      }
    }
  }

  Future<ReleaseUpdate> _latest(
    SharedPreferences prefs,
    http.Client? client,
    DateTime Function() clock, {
    required bool forceRefresh,
  }) async {
    final now = clock();
    final timestamp = now.millisecondsSinceEpoch;
    final cachedAt = prefs.getInt(_timeKey);
    final cached = prefs.getString(_cacheKey);
    if (!forceRefresh &&
        cachedAt != null &&
        cached != null &&
        timestamp >= cachedAt &&
        timestamp - cachedAt < _ttl.inMilliseconds) {
      try {
        return ReleaseUpdate.fromManifest(
          jsonDecode(cached) as Map<String, dynamic>,
        );
      } catch (_) {
        // Invalid local cache: fetch the manifests again.
      }
    }

    final transport = client ?? http.Client();
    ReleaseUpdate? best;
    String? bestPayload;
    var limited = false;
    try {
      for (var i = 0; i < sources.length; i++) {
        final key = 'miauboxd_update_retry_v1_$i';
        if ((prefs.getInt(key) ?? 0) > timestamp) {
          limited = true;
          continue;
        }
        try {
          final source = forceRefresh
              ? sources[i].replace(queryParameters: {'check': '$timestamp'})
              : sources[i];
          final response = await transport
              .get(
                source,
                headers: {
                  'Accept': 'application/json',
                  'Cache-Control': forceRefresh
                      ? 'no-cache, no-store'
                      : 'no-cache',
                  'User-Agent': 'Miauboxd-Android',
                },
              )
              .timeout(const Duration(seconds: 10));
          if (response.statusCode == 403 || response.statusCode == 429) {
            limited = true;
            await prefs.setInt(key, updateRetryAt(clock(), response.headers));
            continue;
          }
          if (response.statusCode != 200 ||
              response.bodyBytes.length > 200000) {
            continue;
          }
          final payload = utf8.decode(response.bodyBytes);
          final manifest = ReleaseUpdate.fromManifest(
            jsonDecode(payload) as Map<String, dynamic>,
          );
          if (best == null ||
              compareVersions(manifest.version, best.version) > 0) {
            best = manifest;
            bestPayload = payload;
          }
          await prefs.remove(key);
        } catch (_) {
          // An unavailable or invalid source does not block the other.
        }
      }
      if (best == null || bestPayload == null) {
        throw UpdateCheckException(
          AppFailure.message(
            limited ? FailureKind.rateLimited : FailureKind.unavailable,
          ),
        );
      }
      await prefs.setString(_cacheKey, bestPayload);
      await prefs.setInt(_timeKey, clock().millisecondsSinceEpoch);
      return best;
    } finally {
      if (client == null) transport.close();
    }
  }

  Future<void> install(
    ReleaseUpdate update, {
    required void Function(double?) progress,
    required bool Function() cancelled,
    http.Client? transport,
    Directory? downloadDirectory,
  }) async {
    if (_installing) {
      throw StateError('Já existe um download de atualização em andamento.');
    }
    _installing = true;
    final client = transport ?? http.Client();
    File? file;
    try {
      if (cancelled()) throw const HttpException('Download cancelado.');
      final expected = update.sha256Digest;
      final directory = downloadDirectory ?? await getTemporaryDirectory();
      final response = await client
          .send(http.Request('GET', update.apk))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw const HttpException('Falha no download.');
      }
      final total = response.contentLength;
      if (total != null && (total <= 0 || total > _maxApkBytes)) {
        throw const FormatException('Tamanho do APK inválido.');
      }
      if (cancelled()) throw const HttpException('Download cancelado.');
      file = File('${directory.path}/miauboxd-update.apk');
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 30),
        )) {
          if (cancelled()) throw const HttpException('Download cancelado.');
          received += chunk.length;
          if (received > _maxApkBytes || (total != null && received > total)) {
            throw const FormatException('APK excede o tamanho permitido.');
          }
          sink.add(chunk);
          progress(
            total != null && total > 0
                ? (received / total).clamp(0.0, 1.0).toDouble()
                : null,
          );
        }
      } finally {
        await sink.close();
      }
      if (cancelled()) throw const HttpException('Download cancelado.');
      if (received == 0 || (total != null && received != total)) {
        throw const FormatException('Download do APK incompleto.');
      }
      if (!await verifyApkDigest(file, expected)) {
        throw const FormatException('Integridade do APK inválida.');
      }
      if (await androidServices.invokeMethod<bool>('verifyApk', {
            'path': file.path,
          }) !=
          true) {
        throw const FormatException(
          'Assinatura, pacote ou versão incompatível.',
        );
      }
      if (cancelled()) throw const HttpException('Download cancelado.');
      final result = await OpenFilex.open(
        file.path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) throw StateError(result.message);
    } catch (_) {
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {
        // Cleanup failure must not obscure the original download error.
      }
      rethrow;
    } finally {
      _installing = false;
      if (transport == null) client.close();
    }
  }
}

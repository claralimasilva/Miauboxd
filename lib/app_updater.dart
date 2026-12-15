import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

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
  const ReleaseUpdate(this.version, this.notes, this.apk, this.checksum);
  final String version;
  final String notes;
  final Uri apk;
  final Uri checksum;

  static ReleaseUpdate? parse(Map<String, dynamic> data, String installed) {
    final tag = (data['tag_name'] as String? ?? '').replaceFirst(
      RegExp(r'^v'),
      '',
    );
    if (data['draft'] == true ||
        data['prerelease'] == true ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(tag) ||
        compareVersions(tag, installed) <= 0) {
      return null;
    }
    Uri? asset(String name) {
      for (final item in (data['assets'] as List? ?? [])) {
        if (item is Map && item['name'] == name) {
          final uri = Uri.tryParse(
            item['browser_download_url'] as String? ?? '',
          );
          if (uri != null &&
              uri.scheme == 'https' &&
              uri.host == 'github.com' &&
              uri.path.startsWith(
                '/claralimasilva/Miauboxd/releases/download/',
              )) {
            return uri;
          }
        }
      }
      return null;
    }

    final apk = asset('miauboxd.apk');
    final checksum = asset('miauboxd.apk.sha256');
    if (apk == null || checksum == null) {
      throw const FormatException('Arquivos da atualização indisponíveis.');
    }
    return ReleaseUpdate(
      tag,
      (data['body'] as String? ?? '').trim(),
      apk,
      checksum,
    );
  }
}

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.message);
  final String message;
}

class AppUpdater {
  static const _repo = '/claralimasilva/Miauboxd';
  static const _headers = {
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'Miauboxd-Android',
    'X-GitHub-Api-Version': '2022-11-28',
  };

  /// Use GitHub's public release redirect if its API is unavailable or limited.
  /// Never install a release without its pinned APK, checksum and signature.
  Future<ReleaseUpdate?> check({
    http.Client? client,
    String? installedVersion,
  }) async {
    final transport = client ?? http.Client();
    try {
      final installed =
          installedVersion ?? (await PackageInfo.fromPlatform()).version;
      try {
        final response = await transport
            .get(
              Uri.https('api.github.com', '/repos$_repo/releases/latest'),
              headers: _headers,
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          return ReleaseUpdate.parse(
            jsonDecode(response.body) as Map<String, dynamic>,
            installed,
          );
        }
        throw HttpException('GitHub HTTP ${response.statusCode}');
      } catch (_) {
        return await _checkPublicRelease(transport, installed);
      }
    } on UpdateCheckException {
      rethrow;
    } on TimeoutException {
      throw const UpdateCheckException(
        'A consulta demorou demais. Verifique sua conexão e tente novamente.',
      );
    } on SocketException {
      throw const UpdateCheckException(
        'Não foi possível conectar ao GitHub. Verifique sua internet.',
      );
    } on http.ClientException {
      throw const UpdateCheckException(
        'Não foi possível conectar ao GitHub. Verifique sua internet.',
      );
    } catch (_) {
      throw const UpdateCheckException(
        'Não foi possível consultar as versões no GitHub. Tente novamente.',
      );
    } finally {
      if (client == null) transport.close();
    }
  }

  Future<http.StreamedResponse> _withoutRedirect(
    http.Client client,
    String method,
    Uri uri,
  ) {
    final request = http.Request(method, uri)
      ..followRedirects = false
      ..headers['User-Agent'] = 'Miauboxd-Android';
    return client.send(request).timeout(const Duration(seconds: 15));
  }

  bool _redirect(int status) =>
      const [301, 302, 303, 307, 308].contains(status);

  Future<ReleaseUpdate?> _checkPublicRelease(
    http.Client client,
    String installed,
  ) async {
    final latest = Uri.https('github.com', '$_repo/releases/latest');
    final response = await _withoutRedirect(client, 'GET', latest);
    final location = response.headers['location'];
    await response.stream.drain<void>().timeout(const Duration(seconds: 15));
    if (!_redirect(response.statusCode) || location == null) {
      throw UpdateCheckException(
        'Consulta ao GitHub indisponível (HTTP ${response.statusCode}). Tente novamente.',
      );
    }
    final target = latest.resolve(location);
    final prefix = '$_repo/releases/tag/';
    if (target.scheme != 'https' ||
        target.host != 'github.com' ||
        !target.path.startsWith(prefix)) {
      throw const UpdateCheckException('Endereço da versão não reconhecido.');
    }
    final tag = target.path.substring(prefix.length);
    final version = tag.replaceFirst(RegExp(r'^v'), '');
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw const UpdateCheckException('Versão publicada não reconhecida.');
    }
    if (compareVersions(version, installed) <= 0) return null;
    final apk = Uri.https(
      'github.com',
      '$_repo/releases/download/$tag/miauboxd.apk',
    );
    final checksum = Uri.https(
      'github.com',
      '$_repo/releases/download/$tag/miauboxd.apk.sha256',
    );
    // Verify that both assets are available before offering the update.
    for (final uri in [apk, checksum]) {
      final asset = await _withoutRedirect(client, 'HEAD', uri);
      await asset.stream.drain<void>().timeout(const Duration(seconds: 15));
      if (asset.statusCode != 200 && !_redirect(asset.statusCode)) {
        throw const UpdateCheckException(
          'A nova versão ainda não possui todos os arquivos. Tente novamente mais tarde.',
        );
      }
    }
    return ReleaseUpdate(
      version,
      'Consulte as novidades nas Releases do GitHub.',
      apk,
      checksum,
    );
  }

  Future<void> install(
    ReleaseUpdate update, {
    required void Function(double?) progress,
    required bool Function() cancelled,
  }) async {
    final client = http.Client();
    File? file;
    try {
      final checksum = await client
          .get(update.checksum)
          .timeout(const Duration(seconds: 20));
      final expected = checksum.body
          .trim()
          .split(RegExp(r'\s+'))
          .first
          .toLowerCase();
      if (checksum.statusCode != 200 ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(expected)) {
        throw const FormatException('Checksum inválido.');
      }
      final directory = await getTemporaryDirectory();
      file = File('${directory.path}/miauboxd-update.apk');
      final response = await client
          .send(http.Request('GET', update.apk))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw const HttpException('Falha no download.');
      }
      final sink = file.openWrite();
      var received = 0;
      try {
        await for (final chunk in response.stream.timeout(
          const Duration(seconds: 30),
        )) {
          if (cancelled()) throw const HttpException('Download cancelado.');
          received += chunk.length;
          if (received > 300 * 1024 * 1024) {
            throw const FormatException('APK excede o tamanho permitido.');
          }
          sink.add(chunk);
          final total = response.contentLength;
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
      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString() != expected) {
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
      if (file != null && await file.exists()) await file.delete();
      rethrow;
    } finally {
      client.close();
    }
  }
}

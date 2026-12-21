import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

typedef EstanteAccount = ({String owner, String bearer});
typedef EstanteEpub = ({
  String workId,
  String title,
  String? author,
  Uint8List bytes,
});

/// Explicit delivery only; not Conta Miau backup, and not configured by default.
abstract interface class MiauEstanteDelivery {
  Future<String?> linkedId(String workId);
  Future<String> send(EstanteEpub ebook, bool Function() current);
  Future<void> unlink(String id, bool Function() current);
  Future<String> confirmPairing(String code, bool Function() current);
  Future<void> revokePairing(String deviceId, bool Function() current);
}

final class MiauEstanteHttpsDelivery implements MiauEstanteDelivery {
  MiauEstanteHttpsDelivery({
    required this.endpoint,
    required this.uploadOrigin,
    required this.httpClient,
    required this.account,
  }) {
    if (!_https(endpoint) ||
        !_https(uploadOrigin) ||
        (uploadOrigin.path != '' && uploadOrigin.path != '/')) {
      throw const FormatException('Destino do Miau Estante inválido.');
    }
  }

  static const maxEpubBytes = 32 * 1024 * 1024;
  final Uri endpoint;
  final Uri uploadOrigin;
  final http.Client httpClient;
  final Future<EstanteAccount?> Function() account;

  static bool _https(Uri uri) =>
      uri.scheme == 'https' &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.port == 443;

  static String _id(Object? value) {
    if (value is String &&
        RegExp(r'^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$')
            .hasMatch(value)) {
      return value;
    }
    throw const FormatException('Resposta inválida do Miau Estante.');
  }

  Future<EstanteAccount> _authorized(bool Function() current) async {
    final scope = await account();
    if (!current() ||
        scope == null ||
        scope.owner.isEmpty ||
        scope.bearer.isEmpty ||
        RegExp(r'\s').hasMatch(scope.bearer)) {
      throw StateError('Entre na Conta Miau para usar o Miau Estante.');
    }
    return scope;
  }

  Future<void> _check(EstanteAccount scope, bool Function() current) async {
    if (!current() || (await account())?.owner != scope.owner || !current()) {
      throw StateError('O livro ou a Conta Miau mudou.');
    }
  }

  Future<Map<String, dynamic>> _post(
    EstanteAccount scope,
    String action,
    Map<String, Object?> payload, {
    int expectedStatus = 200,
  }) async {
    final request = http.Request('POST', endpoint)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..headers['Authorization'] = 'Bearer ${scope.bearer}'
      ..body = jsonEncode({...payload, 'action': action});
    final response = await httpClient
        .send(request)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != expectedStatus) {
      await response.stream.listen((_) {}).cancel();
      throw StateError('O Miau Estante não concluiu o pedido.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(
      const Duration(seconds: 20),
    )) {
      if (chunk.length + bytes.length > 96 * 1024) {
        throw const FormatException('Resposta muito grande.');
      }
      bytes.add(chunk);
    }
    final result = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (result is! Map<String, dynamic>) {
      throw const FormatException('Resposta inválida.');
    }
    return result;
  }

  @override
  Future<String?> linkedId(String workId) async {
    final scope = await _authorized(() => true);
    String? cursor;
    String? found;
    for (var page = 0; page < 8; page++) {
      final result = await _post(scope, 'list', {
        if (cursor != null) 'cursor': cursor,
      });
      await _check(scope, () => true);
      final items = result['items'];
      if (items is! List) throw const FormatException('Catálogo inválido.');
      for (final item in items) {
        if (item is Map && item['workId'] == workId) {
          if (found != null) {
            throw StateError('Mais de uma cópia foi encontrada.');
          }
          found = _id(item['id']);
        }
      }
      final next = result['nextCursor'];
      if (next == null) return found;
      if (next is! String ||
          next.isEmpty ||
          next.length > 2048 ||
          next == cursor) {
        throw const FormatException('Catálogo inválido.');
      }
      cursor = next;
    }
    throw StateError('Não foi possível confirmar uma cópia única.');
  }

  @override
  Future<String> send(EstanteEpub ebook, bool Function() current) async {
    final bytes = ebook.bytes;
    if (bytes.length < 4 ||
        bytes.length > maxEpubBytes ||
        bytes[0] != 0x50 ||
        bytes[1] != 0x4b ||
        bytes[2] != 3 ||
        bytes[3] != 4) {
      throw const FormatException('Selecione um EPUB válido de até 32 MB.');
    }
    final scope = await _authorized(current);
    final begin = await _post(scope, 'begin', {
      'bytes': bytes.length,
      'workId': ebook.workId,
      'title': ebook.title,
      'author': ebook.author ?? '',
    }, expectedStatus: 201);
    final id = _id(begin['id']);
    final upload = begin['upload'];
    final uploadUrl = upload is Map && upload['url'] is String
        ? Uri.tryParse(upload['url'] as String)
        : null;
    final fields = upload is Map ? upload['fields'] : null;
    if (uploadUrl == null ||
        !_https(uploadUrl) ||
        uploadUrl.origin != uploadOrigin.origin ||
        (uploadUrl.path.isEmpty ? '/' : uploadUrl.path) !=
            (uploadOrigin.path.isEmpty ? '/' : uploadOrigin.path) ||
        fields is! Map ||
        fields.length > 20 ||
        fields.entries.any(
          (e) =>
              e.key is! String ||
              (e.key as String).length > 100 ||
              e.value is! String ||
              (e.value as String).length > 8192,
        ) ||
        fields['Content-Type'] != 'application/epub+zip' ||
        fields.keys.any((k) => k.toString().toLowerCase() == 'file')) {
      throw const FormatException('Envio seguro não disponível.');
    }
    final form = http.MultipartRequest('POST', uploadUrl)
      ..followRedirects = false;
    form.fields.addAll(Map<String, String>.from(fields));
    form.files.add(
      http.MultipartFile.fromBytes('file', bytes, filename: 'ebook.epub'),
    );
    // No Conta Miau bearer is forwarded to the presigned S3 destination.
    await _check(scope, current);
    final response = await httpClient
        .send(form)
        .timeout(const Duration(seconds: 90));
    await response.stream.listen((_) {}).cancel();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Não foi possível enviar o EPUB.');
    }
    await _check(scope, current);
    final finalized = await _post(scope, 'finalize', {'id': id});
    if (_id(finalized['id']) != id || finalized['bytes'] != bytes.length) {
      throw const FormatException('A cópia do EPUB não foi confirmada.');
    }
    await _check(scope, current);
    return id;
  }

  @override
  Future<void> unlink(String id, bool Function() current) async {
    final scope = await _authorized(current);
    final result = await _post(scope, 'remove', {'id': _id(id)});
    if (result['removed'] != true) {
      throw StateError('Não foi possível remover a cópia.');
    }
  }

  @override
  Future<String> confirmPairing(String code, bool Function() current) async {
    final safe = code.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{6,12}$').hasMatch(safe)) {
      throw const FormatException('Confira o código exibido no Kindle.');
    }
    final scope = await _authorized(current);
    return _id(
      (await _post(scope, 'pair_confirm', {'code': safe}))['deviceId'],
    );
  }

  @override
  Future<void> revokePairing(String deviceId, bool Function() current) async {
    final scope = await _authorized(current);
    final result = await _post(scope, 'pair_revoke', {
      'deviceId': _id(deviceId),
    });
    if (result['revoked'] != true) {
      throw StateError('Não foi possível desvincular.');
    }
  }
}

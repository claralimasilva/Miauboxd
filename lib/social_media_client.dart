import 'dart:convert';

import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'cloud_backup.dart';
import 'library.dart';
import 'social_attachment_picker.dart';
import 'social_giphy.dart' show validGiphyId;
import 'social_media_endpoint.dart';

const _socialMediaFlag = bool.fromEnvironment('MIAU_SOCIAL_MEDIA_ENABLED');
final _socialMediaEndpoint = socialMediaEndpointFromOrigin(
  const String.fromEnvironment('MIAU_SOCIAL_MEDIA_ORIGIN'),
);
final socialMediaEnabled = _socialMediaFlag && _socialMediaEndpoint != null;

typedef SocialMediaTarget = ({
  String kind,
  String? id,
  String? owner,
  int? mediaKind,
  String? catalogId,
  int? episode,
});

SocialMediaTarget publicationAttachmentTarget(String id) => (
  kind: 'publication',
  id: id,
  owner: null,
  mediaKind: null,
  catalogId: null,
  episode: null,
);

SocialMediaTarget reviewAttachmentTarget(
  String owner,
  MediaKind kind,
  String catalog,
  int episode,
) => (
  kind: 'review',
  id: null,
  owner: owner,
  mediaKind: kind.index,
  catalogId: catalog,
  episode: episode,
);

Map<String, Object> _targetFields(SocialMediaTarget target) => {
  'kind': target.kind,
  'id': ?target.id,
  'owner': ?target.owner,
  'mediaKind': ?target.mediaKind,
  'catalogId': ?target.catalogId,
  'episode': ?target.episode,
};

typedef SocialMediaRef = ({String id, String type, String? giphyId});

abstract interface class SocialMediaAccess {
  Future<List<SocialMediaRef?>> presence(
    String user,
    List<SocialMediaTarget> targets,
  );
  Future<SocialMediaRef> upload(
    String user,
    SocialMediaTarget target,
    SocialAttachmentDraft draft,
  );
  Future<SocialAttachmentDraft?> read(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  );
  Future<void> remove(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  );
}

/// Optional lightweight preview endpoint. Implementations that do not
/// implement this interface fall back to [SocialMediaAccess.read].
abstract interface class SocialMediaThumbnailAccess {
  Future<SocialAttachmentDraft?> readThumbnail(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  );
}

class SocialMediaClient
    implements SocialMediaAccess, SocialMediaThumbnailAccess {
  SocialMediaClient(this.cloud);

  final MiauCloud cloud;
  static const _maxMetadata = 24 * 1024;
  static const _timeout = Duration(seconds: 18);
  static final _id = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static const _types = {'image/jpeg', 'image/png', 'image/webp', 'image/gif'};
  static const _thumbTypes = {'image/jpeg', 'image/png', 'image/webp'};

  Future<(http.StreamedResponse, int)> _send(
    String user,
    String method, {
    SocialMediaTarget? target,
    String? attachmentId,
    String? variant,
    String path = '',
    String? contentType,
    List<int>? body,
  }) async {
    final endpoint = _socialMediaEndpoint;
    if (!_socialMediaFlag || endpoint == null) {
      throw const CloudFailure('Anexos ainda não estão disponíveis.');
    }
    final revision = MiauCloud.localAccountRevision.value;
    final headers = await cloud.headers(expectedUser: user);
    if (revision != MiauCloud.localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou. Reabra esta tela.');
    }
    final uri = endpoint.replace(
      path: '${endpoint.path}$path',
      queryParameters: {
        if (target != null)
          for (final pair in _targetFields(target).entries)
            pair.key: pair.value.toString(),
        'attachmentId': ?attachmentId,
        'variant': ?variant,
      },
    );
    final request = http.Request(method, uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    if (body != null) {
      request.bodyBytes = body;
      request.headers['Content-Type'] = contentType!;
    }
    final response = await cloud.client.send(request).timeout(_timeout);
    return (response, revision);
  }

  Future<void> _confirm(String user, int revision) async {
    await cloud.requireAccount(expectedUser: user);
    if (revision != MiauCloud.localAccountRevision.value) {
      throw const CloudFailure('A Conta Miau mudou. Reabra esta tela.');
    }
  }

  Future<Uint8List> _bounded(http.StreamedResponse response, int limit) async {
    final bytes = BytesBuilder(copy: true);
    await for (final chunk in response.stream.timeout(_timeout)) {
      if (chunk.length > limit - bytes.length) {
        throw const FormatException('O anexo excede o tamanho permitido.');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<void> _discard(http.StreamedResponse response) async {
    await response.stream.listen(null).cancel();
  }

  SocialMediaRef _parseRef(Object? value) {
    if (value case {'id': final String id, 'type': final String type}
        when _id.hasMatch(id) && _types.contains(type)) {
      final providerId = (value as Map)['giphyId'];
      if (providerId != null &&
          (providerId is! String ||
              !validGiphyId.hasMatch(providerId) ||
              type != 'image/gif')) {
        throw const FormatException('Identificador GIPHY inválido.');
      }
      return (id: id, type: type, giphyId: providerId as String?);
    }
    throw const FormatException('Anexo sem identificação válida.');
  }

  @override
  Future<List<SocialMediaRef?>> presence(
    String user,
    List<SocialMediaTarget> targets,
  ) async {
    if (targets.isEmpty) return const [];
    if (targets.length > 50) throw ArgumentError.value(targets.length);
    final (response, revision) = await _send(
      user,
      'POST',
      path: '/presence',
      contentType: 'application/json',
      body: utf8.encode(
        jsonEncode({'targets': targets.map(_targetFields).toList()}),
      ),
    );
    if (response.statusCode != 200) {
      await _discard(response);
      throw const CloudFailure('Não foi possível conferir os anexos.');
    }
    final data = jsonDecode(
      utf8.decode(await _bounded(response, _maxMetadata)),
    );
    await _confirm(user, revision);
    if (data case {'items': final List<Object?> items}
        when items.length == targets.length) {
      return [for (final item in items) item == null ? null : _parseRef(item)];
    }
    throw const FormatException('Lista de anexos inválida.');
  }

  @override
  Future<SocialMediaRef> upload(
    String user,
    SocialMediaTarget target,
    SocialAttachmentDraft draft,
  ) async {
    final giphyId = draft.giphyId;
    if (giphyId != null) {
      if (!validGiphyId.hasMatch(giphyId)) {
        throw const FormatException('Identificador GIPHY inválido.');
      }
    } else if (draft.bytes.isEmpty ||
        draft.bytes.length > socialAttachmentMaxBytes ||
        !_types.contains(draft.mimeType) ||
        detectSocialAttachmentMime(draft.bytes) != draft.mimeType) {
      throw const FormatException('Use JPG, PNG, WebP ou GIF de até 3,5 MiB.');
    }
    final (response, revision) = await _send(
      user,
      'POST',
      target: target,
      contentType: giphyId == null
          ? draft.mimeType
          : 'application/vnd.miauboxd.giphy+json',
      body: giphyId == null
          ? draft.bytes
          : utf8.encode(jsonEncode({'giphyId': giphyId})),
    );
    if (response.statusCode != 201) {
      await _discard(response);
      if (response.statusCode == 413) {
        throw const CloudFailure('Escolha uma imagem ou GIF de até 3,5 MiB.');
      }
      if (response.statusCode == 422) {
        throw const CloudFailure(
          'A imagem não pôde ser processada dentro dos limites. Escolha outro arquivo.',
        );
      }
      if (response.statusCode == 409) {
        throw const CloudFailure(
          'Já existe um anexo nesta obra. Remova-o antes de trocar.',
        );
      }
      throw const CloudFailure('Não foi possível salvar o anexo.');
    }
    final value = _parseRef(
      jsonDecode(utf8.decode(await _bounded(response, _maxMetadata))),
    );
    await _confirm(user, revision);
    if (value.giphyId != giphyId || value.type != draft.mimeType) {
      throw const FormatException(
        'O anexo confirmado não corresponde ao escolhido.',
      );
    }
    return value;
  }

  Future<SocialAttachmentDraft?> _readVariant(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref, {
    required bool thumbnail,
  }) async {
    if (ref.giphyId != null) {
      return null; // Provider bytes never go through this service.
    }
    final (response, revision) = await _send(
      user,
      'GET',
      target: target,
      attachmentId: ref.id,
      variant: thumbnail ? 'thumb' : null,
    );
    if (response.statusCode == 404 || response.statusCode == 403) {
      await _discard(response);
      return null;
    }
    final headerMime = (response.headers['content-type'] ?? '')
        .split(';')
        .first
        .trim()
        .toLowerCase();
    final isServedThumb =
        thumbnail && response.headers['x-miau-media-variant'] == 'thumb';
    final allowedMime = isServedThumb
        ? _thumbTypes.contains(headerMime)
        : headerMime == ref.type;
    if (response.statusCode != 200 || !allowedMime) {
      await _discard(response);
      throw const CloudFailure('Anexo não disponível.');
    }
    final bytes = await _bounded(response, socialAttachmentMaxBytes);
    await _confirm(user, revision);
    final actualMime = detectSocialAttachmentMime(bytes);
    if (actualMime != headerMime) {
      throw const FormatException('Anexo não disponível.');
    }
    return SocialAttachmentDraft(
      bytes,
      actualMime!,
      isThumbnail: isServedThumb,
    );
  }

  @override
  Future<SocialAttachmentDraft?> read(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) => _readVariant(user, target, ref, thumbnail: false);

  @override
  Future<SocialAttachmentDraft?> readThumbnail(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) => _readVariant(user, target, ref, thumbnail: true);

  @override
  Future<void> remove(
    String user,
    SocialMediaTarget target,
    SocialMediaRef ref,
  ) async {
    final (response, revision) = await _send(
      user,
      'DELETE',
      target: target,
      attachmentId: ref.id,
    );
    await _discard(response);
    await _confirm(user, revision);
    if (response.statusCode != 204) {
      throw const CloudFailure('Não foi possível remover o anexo.');
    }
  }
}

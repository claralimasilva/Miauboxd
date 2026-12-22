import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class ArchiveEpubOffer {
  const ArchiveEpubOffer._(
    this.identifier,
    this.filename,
    this.size,
    this.title,
    this.author,
    this.license,
    this._mirrors,
  );

  final String identifier;
  final String filename;
  final int size;
  final String title;
  final String author;
  final String license;
  final Set<String> _mirrors;
}

class ArchiveCatalogMatch {
  const ArchiveCatalogMatch(this.identifier, this.title, this.author);
  final String identifier;
  final String title;
  final String author;
}

/// Unauthenticated catalog search and separately licensed EPUB lookup.
class ArchiveEpub {
  ArchiveEpub(this._client, {required this.maxBytes});

  final http.Client _client;
  final int maxBytes;
  static const _metadataLimit = 1024 * 1024;
  static const _timeout = Duration(seconds: 25);
  static final _identifier = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,99}$');
  static final _mirror = RegExp(r'^ia[0-9]+\.[a-z]{2}\.archive\.org$');
  static final _epubName = RegExp(
    r'^[^/\\\x00-\x1f\x7f]{1,195}\.epub$',
    caseSensitive: false,
  );

  static String? identifierFromSource(String source) {
    final uri = Uri.tryParse(source);
    if (uri == null || !_safe(uri) || uri.host != 'archive.org') return null;
    final path = uri.pathSegments;
    if (path.length != 2 ||
        path.first != 'details' ||
        !_identifier.hasMatch(path.last)) {
      return null;
    }
    return path.last;
  }

  static Uri source(String identifier) =>
      Uri.https('archive.org', '/details/$identifier');

  static bool isArchiveSource(String name, String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return name.trim().toLowerCase() == 'internet archive' ||
        host == 'archive.org' ||
        host.endsWith('.archive.org');
  }

  static String _normalized(String value) {
    var text = value.toLowerCase();
    for (final (variants, letter) in [
      ('áàâãä', 'a'),
      ('éèêë', 'e'),
      ('íìîï', 'i'),
      ('óòôõö', 'o'),
      ('úùûü', 'u'),
      ('ç', 'c'),
    ]) {
      text = text.replaceAll(RegExp('[$variants]'), letter);
    }
    return text
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
        .trim();
  }

  static String _authorKey(String value) {
    final names = value.trim().split(',');
    return _normalized(
      names.length == 2 ? '${names.last.trim()} ${names.first.trim()}' : value,
    );
  }

  static bool sameBook(
    String title,
    String author,
    String candidateTitle,
    String candidateAuthor,
  ) =>
      _normalized(title).isNotEmpty &&
      _authorKey(author).isNotEmpty &&
      _normalized(title) == _normalized(candidateTitle) &&
      _authorKey(author) == _authorKey(candidateAuthor);

  /// Bounded official catalog search, not a file lookup. No download occurs.
  Future<List<ArchiveCatalogMatch>> search(String title, String author) async {
    final titleKey = _normalized(title);
    final authorKey = _authorKey(author);
    if (titleKey.isEmpty ||
        authorKey.isEmpty ||
        titleKey.length > 200 ||
        authorKey.length > 200) {
      return [];
    }
    final started = Stopwatch()..start();
    // Normalized text contains only letters, digits and spaces, so it cannot
    // inject Lucene syntax. Author terms also allow surname-first metadata.
    final query =
        'mediatype:texts AND title:"$titleKey" AND creator:('
        '${authorKey.split(' ').join(' AND ')})';
    final response = await _request(
      Uri.https('archive.org', '/advancedsearch.php', {
        'q': query,
        'fl[]': ['identifier', 'title', 'creator'],
        'rows': '8',
        'page': '1',
        'output': 'json',
      }),
      started,
    );
    if (response.statusCode != 200) {
      throw const FormatException(
        'Não foi possível consultar o catálogo do Internet Archive.',
      );
    }
    final data = jsonDecode(
      utf8.decode(await _body(response, _metadataLimit, started)),
    );
    final docs = data is Map && data['response'] is Map
        ? data['response']['docs']
        : null;
    if (docs is! List) {
      throw const FormatException(
        'O Internet Archive não retornou resultados válidos.',
      );
    }
    final matches = <ArchiveCatalogMatch>[];
    final seen = <String>{};
    for (final doc in docs.take(8).whereType<Map>()) {
      final id = doc['identifier'];
      final foundTitle = _label(doc['title']);
      final foundAuthor = _label(doc['creator']);
      if (id is String &&
          _identifier.hasMatch(id) &&
          sameBook(title, author, foundTitle, foundAuthor) &&
          seen.add(id)) {
        matches.add(ArchiveCatalogMatch(id, foundTitle, foundAuthor));
      }
    }
    return matches;
  }

  Future<ArchiveEpubOffer?> lookup(String identifier) async {
    if (!_identifier.hasMatch(identifier)) return null;
    final started = Stopwatch()..start();
    final metadata = await _request(
      Uri.https('archive.org', '/metadata/$identifier'),
      started,
    );
    if (metadata.statusCode == 401 ||
        metadata.statusCode == 403 ||
        metadata.statusCode == 404) {
      return null;
    }
    if (metadata.statusCode != 200) throw _unavailable;
    final bytes = await _body(metadata, _metadataLimit, started);
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic> || _restricted(data)) return null;
    final item = data['metadata'];
    if (item is! Map<String, dynamic> ||
        item['identifier'] != identifier ||
        item['mediatype'] != 'texts' ||
        _restricted(item)) {
      return null;
    }
    final licensed = _allowedLicense(item['licenseurl']);
    if (!licensed) return null;
    final files = data['files'];
    if (files is! List) return null;
    final candidates = files.whereType<Map<String, dynamic>>().where((file) {
      final name = file['name'];
      final fileLicense = file['licenseurl'];
      return name is String &&
          _epubName.hasMatch(name) &&
          !name.contains('%') &&
          !name.toLowerCase().contains('encrypted') &&
          file['format'] == 'EPUB' &&
          !_restricted(file) &&
          (fileLicense == null || _allowedLicense(fileLicense)) &&
          int.tryParse('${file['size']}') != null;
    }).toList();
    final original = candidates.where((file) => file['source'] == 'original');
    final file = original.length == 1
        ? original.single
        : candidates.length == 1
        ? candidates.single
        : null;
    if (file == null) return null;
    final filename = file['name'] as String;
    final size = int.parse('${file['size']}');
    if (size <= 0 || size > maxBytes) {
      throw const FormatException(
        'O EPUB do Internet Archive excede o limite de 32 MiB.',
      );
    }
    final mirrors = <String>{
      for (final host in [data['d1'], data['d2'], data['server']])
        if (host is String && _mirror.hasMatch(host)) host,
    };
    final title = _label(item['title']);
    if (title.isEmpty) return null;
    return ArchiveEpubOffer._(
      identifier,
      filename,
      size,
      title,
      _label(item['creator']),
      _label(item['licenseurl']),
      mirrors,
    );
  }

  static String _label(Object? value) {
    final text = value is List ? value.whereType<String>().join(' · ') : value;
    return text is String
        ? String.fromCharCodes(text.trim().runes.take(200))
        : '';
  }

  Future<Uint8List?> download(ArchiveEpubOffer offer) async {
    final started = Stopwatch()..start();
    final identifier = offer.identifier;
    final filename = offer.filename;
    final size = offer.size;
    Uri uri = Uri(
      scheme: 'https',
      host: 'archive.org',
      pathSegments: ['download', identifier, filename],
    );
    for (var hop = 0; hop <= 3; hop++) {
      final reply = await _request(uri, started);
      if (reply.statusCode == 200) {
        final contentType = reply.headers['content-type']
            ?.split(';')
            .first
            .trim();
        if (contentType != null &&
            !const {
              'application/octet-stream',
              'application/epub+zip',
              'application/zip',
            }.contains(contentType.toLowerCase())) {
          throw _unavailable;
        }
        final epub = await _body(reply, size, started);
        if (epub.length != size ||
            epub.length < 4 ||
            epub[0] != 0x50 ||
            epub[1] != 0x4b ||
            epub[2] != 0x03 ||
            epub[3] != 0x04) {
          throw const FormatException(
            'O Internet Archive não retornou o EPUB anunciado.',
          );
        }
        return epub;
      }
      if (reply.statusCode == 401 ||
          reply.statusCode == 403 ||
          reply.statusCode == 404) {
        return null;
      }
      final target = reply.headers['location'];
      if (!const {301, 302, 303, 307, 308}.contains(reply.statusCode) ||
          target == null ||
          hop == 3) {
        throw _unavailable;
      }
      final redirect = uri.resolve(target);
      final parts = redirect.pathSegments;
      if (!_safe(redirect) ||
          !offer._mirrors.contains(redirect.host) ||
          parts.length != 4 ||
          !RegExp(r'^[0-9]+$').hasMatch(parts[0]) ||
          parts[1] != 'items' ||
          parts[2] != identifier ||
          parts[3] != filename) {
        return null;
      }
      uri = redirect;
    }
    return null;
  }

  static const _unavailable = FormatException(
    'O download está indisponível. Você pode abrir a edição no Internet Archive.',
  );

  static bool _safe(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment;

  static bool _restricted(Map<String, dynamic> record) {
    for (final flag in const [
      'access-restricted',
      'access-restricted-item',
      'private',
      'restricted',
      'is_dark',
      'dark',
      'noindex',
      'borrow',
      'lending',
      'lending-restricted',
      'lending_identifier',
      'lendable',
      'borrowable',
      'drm',
      'encrypted',
    ]) {
      final value = record[flag];
      if (value != null &&
          value != false &&
          !const {
            'false',
            '0',
            'no',
          }.contains(value.toString().toLowerCase().trim())) {
        return true;
      }
    }
    if (record['loanstatus'] != null || record['loans'] != null) return true;
    final collection = record['collection'];
    final collections = collection is List ? collection : [collection];
    if (collections.whereType<String>().any(
      (name) => RegExp(
        r'(inlibrary|printdisabled|lending|restricted|controlled.digital.lending)',
      ).hasMatch(name.toLowerCase()),
    )) {
      return true;
    }
    final rights = record['rights'];
    if (rights == null) return false;
    return !_allowedLicense(rights);
  }

  static bool _allowedLicense(Object? value) {
    final values = value is List ? value : [value];
    return values.isNotEmpty &&
        values.every((license) {
          if (license is! String) return false;
          final uri = Uri.tryParse(license.trim());
          if (uri == null ||
              !const {'http', 'https'}.contains(uri.scheme) ||
              uri.hasPort ||
              uri.userInfo.isNotEmpty ||
              uri.hasFragment ||
              uri.hasQuery ||
              !const {
                'creativecommons.org',
                'www.creativecommons.org',
              }.contains(uri.host)) {
            return false;
          }
          return RegExp(
            r'^/(?:publicdomain/(?:zero|mark)/1\.0|licenses/(?:by|by-sa)/(?:2\.0|2\.5|3\.0|4\.0))/?$',
          ).hasMatch(uri.path);
        });
  }

  Future<http.StreamedResponse> _request(Uri uri, Stopwatch started) {
    final remaining = _timeout - started.elapsed;
    if (remaining <= Duration.zero) throw _unavailable;
    return _client
        .send(http.Request('GET', uri)..followRedirects = false)
        .timeout(remaining);
  }

  Future<Uint8List> _body(
    http.StreamedResponse response,
    int max,
    Stopwatch started,
  ) async {
    if ((response.contentLength ?? 0) > max) throw _unavailable;
    final remaining = _timeout - started.elapsed;
    if (remaining <= Duration.zero) throw _unavailable;
    final data = BytesBuilder(copy: false);
    await for (final chunk in response.stream.timeout(remaining)) {
      if (chunk.length > max - data.length || started.elapsed >= _timeout) {
        throw _unavailable;
      }
      data.add(chunk);
    }
    return data.takeBytes();
  }
}

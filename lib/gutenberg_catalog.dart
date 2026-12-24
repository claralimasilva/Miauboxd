import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, visibleForTesting;
import 'package:http/http.dart' as http;

import 'gutenberg_catalog_store.dart';
import 'library.dart';

const gutenbergSource = 'Project Gutenberg';

final gutenbergCatalogDownload = Uri.https(
  'www.gutenberg.org',
  '/cache/epub/feeds/pg_catalog.csv',
);

const gutenbergRightsNotice =
    'O Project Gutenberg não garante que a obra esteja em domínio público no Brasil. Confirme os direitos aplicáveis antes de baixar.';

final _gutenbergIdPattern = RegExp(r'^gutenberg:([1-9][0-9]{0,8})$');
final _gutenbergPagePathPattern = RegExp(r'^/ebooks/([1-9][0-9]{0,8})/?$');
final _gutenbergCoverPathPattern = RegExp(
  r'^/cache/epub/([1-9][0-9]{0,8})/(?:pg\1\.cover\.(?:medium|small)\.jpg|\1-cover\.png)$',
);

String? _gutenbergEditionNumber(String id) =>
    _gutenbergIdPattern.firstMatch(id.trim())?.group(1);

Uri? gutenbergEditionPage(String id) {
  final number = _gutenbergEditionNumber(id);
  return number == null
      ? null
      : Uri.https('www.gutenberg.org', '/ebooks/$number');
}

Uri? gutenbergEditionCover(String id) {
  final number = _gutenbergEditionNumber(id);
  return number == null
      ? null
      : Uri.https(
          'www.gutenberg.org',
          '/cache/epub/$number/pg$number.cover.medium.jpg',
        );
}

/// The installed CSV wins, including an explicit empty cover. A missing
/// edition can use the official, deterministic URL without catalog I/O.
String? gutenbergCoverForEdition(String id) =>
    GutenbergLocalCatalog.installed?.posterForEdition(id) ??
    gutenbergEditionCover(id)?.toString();

/// Only a previously saved edition can gain a display-only legacy fallback.
/// An unsaved CSV result that had no cover stays that way.
String gutenbergSavedDisplayCover(MediaEntry entry, {required bool saved}) {
  if (!saved ||
      entry.kind != MediaKind.book ||
      entry.isFanfic ||
      entry.poster.trim().isNotEmpty) {
    return entry.poster;
  }
  return gutenbergCoverForEdition(entry.id) ?? entry.poster;
}

Uri? gutenbergEditionPageFromUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isEmpty == false ||
      uri.hasQuery ||
      uri.fragment.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  if (host != 'www.gutenberg.org' && host != 'gutenberg.org') return null;
  final number = _gutenbergPagePathPattern.firstMatch(uri.path)?.group(1);
  return number == null
      ? null
      : Uri.https('www.gutenberg.org', '/ebooks/$number');
}

Uri? gutenbergEditionPageForEntry(MediaEntry entry) {
  if (entry.kind != MediaKind.book || entry.isFanfic) return null;
  return gutenbergEditionPage(entry.id) ??
      entry.externalIds
          .map(gutenbergEditionPage)
          .whereType<Uri>()
          .firstOrNull ??
      gutenbergEditionPageFromUrl(entry.sourceUrl);
}

String _resolveGutenbergCatalogCover(String id, String? explicitCover) {
  if (explicitCover == null) {
    return gutenbergEditionCover(id)?.toString() ?? '';
  }
  if (explicitCover.isEmpty) return '';
  final number = _gutenbergEditionNumber(id);
  final uri = Uri.tryParse(explicitCover);
  if (number == null ||
      uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.fragment.isNotEmpty) {
    return '';
  }
  final host = uri.host.toLowerCase();
  if (host != 'www.gutenberg.org' && host != 'gutenberg.org') return '';
  final match = _gutenbergCoverPathPattern.firstMatch(uri.path);
  if (match == null || match.group(1) != number) return '';
  return Uri.https('www.gutenberg.org', uri.path).toString();
}

class GutenbergCatalogDownload {
  const GutenbergCatalogDownload(this.client);
  final http.Client client;

  Future<Uint8List> fetch() async {
    const timeout = Duration(seconds: 45);
    final request = http.Request('GET', gutenbergCatalogDownload)
      ..followRedirects = false;
    final response = await client.send(request).timeout(timeout);
    if (response.statusCode != 200 ||
        (response.contentLength ?? 0) > GutenbergCatalogStore.maxBytes) {
      await response.stream.listen(null).cancel();
      throw const FormatException(
        'O CSV oficial está indisponível ou passa de 32 MB.',
      );
    }
    return _read(response.stream).timeout(timeout);
  }

  Future<Uint8List> _read(Stream<List<int>> stream) async {
    final output = BytesBuilder(copy: false);
    await for (final part in stream) {
      if (output.length + part.length > GutenbergCatalogStore.maxBytes) {
        throw const FormatException('O catálogo passa de 32 MB.');
      }
      output.add(part);
    }
    return output.takeBytes();
  }
}

class GutenbergBrowsePage {
  const GutenbergBrowsePage({
    required this.items,
    required this.totalMatches,
    required this.page,
    required this.pageSize,
  });

  final List<MediaEntry> items;
  final int totalMatches;
  final int page;
  final int pageSize;

  int get totalPages =>
      totalMatches <= 0 ? 1 : ((totalMatches - 1) ~/ pageSize) + 1;
  bool get hasPrevious => page > 1;
  bool get hasNext => page * pageSize < totalMatches;
}

class GutenbergLocalCatalog {
  GutenbergLocalCatalog._(this._editions)
    : _byId = {for (final row in _editions) row.entry.id: row.entry},
      _byTitle = _indexTitles(_editions);

  final Map<String, MediaEntry> _byId;
  final Map<String, List<MediaEntry>> _byTitle;
  List<String>? _availableLanguages;

  static Map<String, List<MediaEntry>> _indexTitles(
    List<({MediaEntry entry, String title, String all, Set<String> languages})>
    editions,
  ) {
    final result = <String, List<MediaEntry>>{};
    for (final row in editions) {
      result.putIfAbsent(row.title, () => []).add(row.entry);
    }
    return result;
  }

  /// The empty string is an explicit missing cover; null means no edition.
  String? posterForEdition(String id) => _byId[id]?.poster;

  /// Check the installed CSV only. An exact catalog ID is authoritative.
  /// Other records require an exact normalized title and author; an explicit
  /// language mismatch, fanfic or title-only match must never qualify.
  bool containsWork(MediaEntry book) {
    if (book.kind != MediaKind.book || book.isFanfic) return false;
    final explicitIds = [
      book.id,
      ...book.externalIds,
    ].where((id) => gutenbergEditionPage(id) != null).toList();
    if (explicitIds.isNotEmpty) {
      return explicitIds.any(_byId.containsKey);
    }
    final title = _normalized(book.title);
    final author = _authorKey(book.bookAuthor);
    if (title.isEmpty || author.isEmpty) return false;
    final languages = _languageKeys(book.bookLanguage);
    return (_byTitle[title] ?? const <MediaEntry>[]).any((edition) {
      final editionLanguages = _languageKeys(edition.bookLanguage);
      return _authorKey(edition.bookAuthor) == author &&
          (languages.isEmpty ||
              (editionLanguages.isNotEmpty &&
                  languages.intersection(editionLanguages).isNotEmpty));
    });
  }

  static String _authorKey(String author) {
    // Gutenberg commonly lists names as "Surname, Given, 1800-1880".
    // Preserve multi-author names as written rather than doing fuzzy matching.
    final value = author.trim().replaceFirst(
      RegExp(r',\s*\d{3,4}\s*-\s*(?:\d{3,4})?\s*$'),
      '',
    );
    final parts = value.split(',');
    return _normalized(
      parts.length == 2 ? '${parts.last.trim()} ${parts.first.trim()}' : value,
    );
  }

  static Set<String> _languageKeys(String value) => value
      .toLowerCase()
      .split(RegExp(r'[,;\s]+'))
      .where((key) => key.isNotEmpty)
      .map((key) => key.split('-').first)
      .toSet();

  static const maxBytes = GutenbergCatalogStore.maxBytes;
  @visibleForTesting
  static GutenbergCatalogStore store = GutenbergCatalogStore();
  static GutenbergLocalCatalog? installed;
  static Future<void>? _loading;
  static int _generation = 0;

  static Future<void> restore() {
    if (installed != null) return Future.value();
    return _loading ??= _restore();
  }

  static Future<void> _restore() async {
    final generation = _generation;
    try {
      final bytes = await store.read();
      if (bytes == null || generation != _generation) return;
      final index = await compute(GutenbergLocalCatalog.parse, bytes);
      if (generation == _generation) installed = index;
    } catch (_) {
      // Local catalog must never block normal book search.
    }
  }

  static Future<void> install(
    Uint8List bytes,
    GutenbergLocalCatalog index,
  ) async {
    await store.save(bytes);
    _generation++;
    installed = index;
  }

  static Future<void> clear() async {
    _generation++;
    await store.clear();
    installed = null;
    _loading = null;
  }

  final List<
    ({MediaEntry entry, String title, String all, Set<String> languages})
  >
  _editions;
  int get length => _editions.length;

  /// Distinct normalized language codes in the installed catalog, ordered by
  /// descending frequency so the most populated languages appear first.
  List<String> get availableLanguages {
    final cached = _availableLanguages;
    if (cached != null) return cached;
    final counts = <String, int>{};
    for (final row in _editions) {
      for (final lang in row.languages) {
        counts[lang] = (counts[lang] ?? 0) + 1;
      }
    }
    final sorted = counts.keys.toList()
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : a.compareTo(b);
      });
    return _availableLanguages = List.unmodifiable(sorted);
  }

  factory GutenbergLocalCatalog.parse(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException(
        'O catálogo ultrapassa o limite de 32 MB ou está vazio.',
      );
    }
    var input = utf8.decode(bytes);
    if (input.startsWith('\uFEFF')) input = input.substring(1);
    final rows = _csv(input).iterator;
    if (!rows.moveNext()) throw const FormatException('Catálogo vazio.');
    final header = rows.current.map((v) => v.trim().toLowerCase()).toList();
    const columns = ['text#', 'type', 'title', 'language', 'authors'];
    if (header.toSet().length != header.length ||
        columns.any((value) => !header.contains(value))) {
      throw const FormatException(
        'Selecione o CSV oficial do Project Gutenberg.',
      );
    }
    final index = {for (final key in columns) key: header.indexOf(key)};
    final coverIndex = header.contains('cover')
        ? header.indexOf('cover')
        : header.indexOf('cover_url');
    final ids = <String>{};
    final editions =
        <
          ({MediaEntry entry, String title, String all, Set<String> languages})
        >[];
    while (rows.moveNext()) {
      final row = rows.current;
      if (row.length != header.length) continue;
      String cell(String key) => row[index[key]!].trim();
      if (cell('type').toLowerCase() != 'text') continue;
      final id = 'gutenberg:${cell('text#')}';
      final url = gutenbergEditionPage(id);
      final title = cell('title');
      final author = cell('authors');
      final languages = cell('language');
      if (url == null ||
          title.isEmpty ||
          title.length > 512 ||
          author.length > 512 ||
          languages.length > 64 ||
          !ids.add(id)) {
        continue;
      }
      final poster = _resolveGutenbergCatalogCover(
        id,
        coverIndex >= 0 ? row[coverIndex].trim() : null,
      );
      final key = _normalized(title);
      final langKeys = _languageKeys(languages);
      editions.add((
        entry: MediaEntry(
          id: id,
          title: title,
          kind: MediaKind.book,
          bookAuthor: author,
          bookLanguage: languages,
          poster: poster,
          source: gutenbergSource,
          sourceUrl: url.toString(),
        ),
        title: key,
        all: '$key ${_normalized(author)}',
        languages: langKeys,
      ));
    }
    if (editions.isEmpty) {
      throw const FormatException(
        'Nenhum livro encontrado no catálogo oficial.',
      );
    }
    return GutenbergLocalCatalog._(List.unmodifiable(editions));
  }

  static bool _matchesTokens(
    ({MediaEntry entry, String title, String all, Set<String> languages}) row,
    List<String> tokens,
  ) => tokens.every(
    (token) => row.all.contains(token) || row.languages.contains(token),
  );

  /// Paginated local browsing over the installed CSV index without loading or
  /// cloning the full catalog into memory or making any network requests.
  GutenbergBrowsePage browse({
    String query = '',
    String language = '',
    int page = 1,
    int pageSize = 24,
  }) {
    final limit = pageSize.clamp(1, 60).toInt();
    final requestedPage = page < 1 ? 1 : page;
    final langFilter = _languageKeys(language).firstOrNull ?? '';
    final normalizedQuery = query.length > 160 ? '' : _normalized(query);
    final tokens = normalizedQuery.isEmpty
        ? const <String>[]
        : normalizedQuery.split(' ');

    GutenbergBrowsePage sliceForPage(int targetPage) {
      final start = (targetPage - 1) * limit;
      final end = start + limit;
      var matched = 0;
      final items = <MediaEntry>[];
      for (final row in _editions) {
        if (langFilter.isNotEmpty && !row.languages.contains(langFilter)) {
          continue;
        }
        if (tokens.isNotEmpty && !_matchesTokens(row, tokens)) continue;
        if (matched >= start && matched < end) {
          items.add(MediaEntry.fromJson(row.entry.toJson()));
        }
        matched++;
      }
      return GutenbergBrowsePage(
        items: List.unmodifiable(items),
        totalMatches: matched,
        page: targetPage,
        pageSize: limit,
      );
    }

    final result = sliceForPage(requestedPage);
    if (result.items.isEmpty && result.totalMatches > 0 && requestedPage > 1) {
      return sliceForPage(result.totalPages);
    }
    return result;
  }

  List<MediaEntry> search(String query, {int limit = 12}) {
    if (query.length > 160 || limit <= 0) return const [];
    final key = _normalized(query);
    if (key.length < 2) return const [];
    final tokens = key.split(' ');
    final exact = <MediaEntry>[];
    final nearby = <MediaEntry>[];
    for (final row in _editions) {
      if (row.title == key) {
        if (exact.length < limit) exact.add(row.entry);
      } else if (nearby.length < limit && _matchesTokens(row, tokens)) {
        nearby.add(row.entry);
      }
      if (exact.length == limit) break;
    }
    return [
      for (final entry in [...exact, ...nearby].take(limit))
        MediaEntry.fromJson(entry.toJson()),
    ];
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

  // Reads one bounded RFC-style record at a time; quoted commas/newlines
  // and doubled quotes are allowed. The raw CSV is not retained.
  static Iterable<List<String>> _csv(String text) sync* {
    var cells = <String>[];
    var field = StringBuffer();
    var quoted = false, afterQuote = false;
    var count = 0;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (quoted) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            quoted = false;
            afterQuote = true;
          }
        } else {
          field.write(ch);
        }
      } else if (ch == ',' || ch == '\n' || ch == '\r') {
        cells.add(field.toString());
        if (cells.length > 32) {
          throw const FormatException('Colunas demais no catálogo.');
        }
        field = StringBuffer();
        afterQuote = false;
        if (ch != ',') {
          if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
          if (++count > 150000) {
            throw const FormatException('Catálogo com linhas demais.');
          }
          yield cells;
          cells = <String>[];
        }
      } else if (ch == '"' && field.isEmpty && !afterQuote) {
        quoted = true;
      } else {
        if (ch == '"' || afterQuote) {
          throw const FormatException('CSV inválido.');
        }
        field.write(ch);
      }
      if (field.length > 8192) {
        throw const FormatException('Campo muito longo no catálogo.');
      }
    }
    if (quoted) throw const FormatException('Campo incompleto no catálogo.');
    if (cells.isNotEmpty || field.isNotEmpty || afterQuote) {
      yield [...cells, field.toString()];
    }
  }
}

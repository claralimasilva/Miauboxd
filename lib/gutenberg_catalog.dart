import 'dart:convert';
import 'dart:typed_data';

import 'library.dart';

const gutenbergSource = 'Project Gutenberg';

final gutenbergCatalogDownload = Uri.https(
  'www.gutenberg.org',
  '/cache/epub/feeds/pg_catalog.csv',
);

const gutenbergRightsNotice =
    'O Project Gutenberg não garante que a obra esteja em domínio público no Brasil. Confirme os direitos aplicáveis antes de baixar.';

Uri? gutenbergEditionPage(String id) {
  final number = RegExp(r'^gutenberg:([1-9][0-9]{0,8})$')
      .firstMatch(id)
      ?.group(1);
  return number == null
      ? null
      : Uri.https('www.gutenberg.org', '/ebooks/$number');
}

class GutenbergLocalCatalog {
  GutenbergLocalCatalog._(this._editions);

  static const maxBytes = 32 * 1024 * 1024;
  static GutenbergLocalCatalog? installed;
  final List<({MediaEntry entry, String title, String all})> _editions;
  int get length => _editions.length;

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
    final ids = <String>{};
    final editions = <({MediaEntry entry, String title, String all})>[];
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
      final key = _normalized(title);
      editions.add((
        entry: MediaEntry(
          id: id,
          title: title,
          kind: MediaKind.book,
          bookAuthor: author,
          bookLanguage: languages,
          source: gutenbergSource,
          sourceUrl: url.toString(),
        ),
        title: key,
        all: '$key ${_normalized(author)}',
      ));
    }
    if (editions.isEmpty)
      throw const FormatException(
        'Nenhum livro encontrado no catálogo oficial.',
      );
    return GutenbergLocalCatalog._(List.unmodifiable(editions));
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
      } else if (nearby.length < limit && tokens.every(row.all.contains)) {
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
        if (cells.length > 32)
          throw const FormatException('Colunas demais no catálogo.');
        field = StringBuffer();
        afterQuote = false;
        if (ch != ',') {
          if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
          if (++count > 150000)
            throw const FormatException('Catálogo com linhas demais.');
          yield cells;
          cells = <String>[];
        }
      } else if (ch == '"' && field.isEmpty && !afterQuote) {
        quoted = true;
      } else {
        if (ch == '"' || afterQuote)
          throw const FormatException('CSV inválido.');
        field.write(ch);
      }
      if (field.length > 8192)
        throw const FormatException('Campo muito longo no catálogo.');
    }
    if (quoted) throw const FormatException('Campo incompleto no catálogo.');
    if (cells.isNotEmpty || field.isNotEmpty || afterQuote) {
      yield [...cells, field.toString()];
    }
  }
}

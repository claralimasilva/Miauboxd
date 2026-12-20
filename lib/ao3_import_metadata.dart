import 'dart:convert';
import 'dart:typed_data';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

class Ao3ImportMetadata {
  const Ao3ImportMetadata({
    required this.workId,
    required this.title,
    required this.authors,
    required this.fandoms,
    required this.tags,
    required this.ratings,
    required this.warnings,
    required this.chapterHeadings,
  });

  static const maxFileBytes = 2 * 1024 * 1024;
  final int workId;
  final String title;
  final List<String> authors;
  final List<String> fandoms;
  final List<String> tags;
  final List<String> ratings;
  final List<String> warnings;
  final List<String> chapterHeadings;

  Uri get workUrl => Uri.https('archiveofourown.org', '/works/$workId');

  /// Returns null for non-AO3 HTML, malformed UTF-8 or an oversized file.
  /// Parsing is inert; it does not execute markup or make requests.
  static Ao3ImportMetadata? tryParse(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxFileBytes) return null;
    final String source;
    try {
      source = utf8.decode(bytes);
    } on FormatException {
      return null;
    }

    final doc = html.parse(source);
    // Never treat scripts, styling, forms or template markup as metadata text.
    for (final skipped in doc.querySelectorAll(
      'script, style, iframe, object, embed, template, noscript, form, svg',
    )) {
      skipped.remove();
    }
    final preface = doc.querySelector('#preface');
    if (preface == null) return null;
    final meta = preface.querySelector('.meta');
    final taxonomy = meta?.querySelector('dl.tags');
    final title = _clean(meta?.querySelector('h1, h2.title')?.text, 300);
    if (meta == null || taxonomy == null || title.isEmpty) return null;

    // The export identifies the originating work in its prefatory paragraph.
    // Do not use links in the work body, byline or tag list as work identity.
    final ids = <int>{};
    for (final p in preface.querySelectorAll('p')) {
      final phrase = _clean(p.text, 500).toLowerCase();
      if (!phrase.startsWith(
        'posted originally on the archive of our own at',
      )) {
        continue;
      }
      for (final link in p.querySelectorAll('a[href]')) {
        final id = _id(link.attributes['href'] ?? '');
        if (id != null) ids.add(id);
      }
    }
    if (ids.length != 1) return null;

    final byline = meta.querySelector('.byline') ?? meta.querySelector('h2');
    final linkedAuthors = _distinct(
      (byline?.querySelectorAll('a[rel~="author"]') ?? const <Element>[])
          .map((a) => a.text),
      30,
    );
    final plainAuthor = _clean(byline?.text, 240)
        .replaceFirst(RegExp(r'^by +', caseSensitive: false), '');
    final authors = linkedAuthors.isNotEmpty
        ? linkedAuthors
        : _distinct([plainAuthor], 30);
    final termValues = <String, List<String>>{};
    String? term;
    for (final node in taxonomy.children) {
      if (node.localName == 'dt') {
        term = _clean(node.text, 90).toLowerCase().replaceFirst(
          RegExp(r':$'),
          '',
        );
      } else if (node.localName == 'dd' && term != null) {
        final links = node.querySelectorAll('a');
        termValues.putIfAbsent(term, () => []).addAll(
          links.isEmpty ? [node.text] : links.map((a) => a.text),
        );
        term = null;
      }
    }
    List<String> values(List<String> keys, int limit) => _distinct(
      keys.expand((key) => termValues[key] ?? const <String>[]),
      limit,
    );

    return Ao3ImportMetadata(
      workId: ids.single,
      title: title,
      authors: authors,
      fandoms: values(['fandom', 'fandoms'], 50),
      tags: values(['relationships', 'characters', 'additional tags'], 150),
      ratings: values(['rating', 'ratings'], 8),
      warnings: values(['archive warning', 'archive warnings', 'warnings'], 20),
      chapterHeadings: _distinct(
        doc.querySelectorAll(
          '#chapters .chapter .meta h2, #chapters .chapter .meta h3',
        ).map((element) => element.text),
        2000,
      ),
    );
  }

  static int? _id(String raw) {
    if (raw.length > 400) return null;
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'archiveofourown.org' ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443) ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    final match = RegExp(r'^/works/([1-9][0-9]{0,14})/?$').firstMatch(uri.path);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  static String _clean(String? input, int length) {
    final cleaned = (input ?? '')
        .replaceAll(RegExp(r'[\x00-\x1F\x7F\s]+'), ' ')
        .trim();
    return cleaned.length <= length ? cleaned : cleaned.substring(0, length);
  }

  static List<String> _distinct(Iterable<String> raw, int limit) {
    final out = <String>[];
    final seen = <String>{};
    for (final value in raw) {
      final name = _clean(value, 240);
      if (name.isEmpty || !seen.add(name.toLowerCase())) continue;
      out.add(name);
      if (out.length == limit) break;
    }
    return List.unmodifiable(out);
  }
}

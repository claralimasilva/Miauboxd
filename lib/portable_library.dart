import 'dart:convert';

import 'library.dart';
import 'library_backup.dart';
import 'papel_amassado_csv.dart';

enum ImportFormat { miauboxdCsv, letterboxd, trakt, myAnimeList, papelAmassado }

enum ConflictPolicy { keepLocal, preferImported }

String _field(String value) => '"${value.replaceAll('"', '""')}"';

String exportLibraryCsv(Iterable<MediaEntry> entries) {
  final rows = <List<String>>[
    [
      'id',
      'title',
      'kind',
      'status',
      'rating',
      'year',
      'progress',
      'total',
      'review',
      'record_json',
    ],
    for (final entry in entries)
      [
        entry.id,
        entry.title,
        entry.kind.name,
        entry.status.name,
        '${entry.rating}',
        entry.releaseYear,
        '${entry.progress}',
        '${entry.total}',
        entry.review,
        jsonEncode(entry.toJson()),
      ],
  ];
  return rows.map((row) => row.map(_field).join(',')).join('\r\n');
}

/// Sheets accepted by Papel Amassado's "CSV compatível" importer.
String exportPapelAmassadoCsv(Iterable<MediaEntry> entries) {
  String safeText(String value) {
    final text = value.trim();
    return RegExp(r'^[=+@-]').hasMatch(text) ? "'$text" : text;
  }

  final isbnPattern = RegExp(r'^(?:[0-9]{13}|[0-9]{9}[0-9X])$');
  String isbn(MediaEntry entry) {
    for (final candidate in [
      entry.bookIsbn,
      if (entry.id.startsWith('isbn:')) entry.id.substring(5),
    ]) {
      final value = candidate.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
      if (isbnPattern.hasMatch(value)) return value;
    }
    return '';
  }

  final rows = <List<String>>[
    ['Título', 'Autor', 'ISBN', 'Status', 'Avaliação'],
    for (final entry in entries)
      if (entry.kind == MediaKind.book && entry.title.trim().isNotEmpty)
        [
          safeText(entry.title),
          safeText(entry.bookAuthor),
          isbn(entry),
          switch (entry.status) {
            MediaStatus.completed => 'lido',
            MediaStatus.active => 'lendo',
            MediaStatus.planned => 'quero ler',
            MediaStatus.paused => 'pausado',
            MediaStatus.dropped => 'abandonado',
            MediaStatus.notGame => '',
          },
          if (entry.rating.isFinite && entry.rating > 0)
            '${entry.rating.round().clamp(1, 5)}'
          else
            '',
        ],
  ];
  return rows.map((row) => row.map(_field).join(',')).join('\r\n');
}

List<List<String>> parseImportCsv(String raw) {
  if (raw.startsWith('\uFEFF')) raw = raw.substring(1);
  final rows = <List<String>>[];
  var row = <String>[];
  var cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (ch == '"') {
      if (quoted && i + 1 < raw.length && raw[i + 1] == '"') {
        cell.write('"');
        i++;
      } else if (quoted || cell.isEmpty) {
        quoted = !quoted;
      } else {
        throw const FormatException('Aspas inválidas.');
      }
    } else if (!quoted && ch == ',') {
      row.add(cell.toString());
      cell = StringBuffer();
    } else if (!quoted && (ch == '\n' || ch == '\r')) {
      if (ch == '\r' && i + 1 < raw.length && raw[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell = StringBuffer();
      if (row.any((value) => value.isNotEmpty)) rows.add(row);
      row = [];
    } else {
      cell.write(ch);
    }
  }
  if (quoted) throw const FormatException('CSV incompleto.');
  row.add(cell.toString());
  if (row.any((value) => value.isNotEmpty)) rows.add(row);
  return rows;
}

double _rating(Object? value, double divisor) {
  final parsed = double.tryParse(value?.toString() ?? '');
  if (parsed == null || !parsed.isFinite) return 0;
  return ((parsed / divisor * 2).round() / 2).clamp(0.0, 5.0).toDouble();
}

String _normalized(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
String _manualId(
  ImportFormat format,
  MediaKind kind,
  String title,
  String year,
) =>
    'import:${format.name}:${kind.name}:${Uri.encodeComponent(_normalized(title))}:$year';
MediaStatus _status(String raw) => switch (_normalized(raw)) {
  'completed' || 'watched' || 'finished' => MediaStatus.completed,
  'watching' || 'playing' || 'active' => MediaStatus.active,
  'on-hold' || 'on hold' || 'paused' => MediaStatus.paused,
  'dropped' => MediaStatus.dropped,
  _ => MediaStatus.planned,
};
String _xmlText(String raw, String tag) {
  final value =
      RegExp(
        '<$tag(?:\\s[^>]*)?>([\\s\\S]*?)</$tag>',
        caseSensitive: false,
      ).firstMatch(raw)?.group(1)?.trim() ??
      '';
  if (value.startsWith('<![CDATA[') && value.endsWith(']]>')) {
    return value.substring(9, value.length - 3);
  }
  return value
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

class ImportPreview {
  const ImportPreview(this.entries, this.skipped);
  final List<MediaEntry> entries;
  final int skipped;
}

ImportPreview decodePapelAmassado(String raw) {
  final file = PapelAmassadoCsv.parse(raw);
  final entries = <MediaEntry>[];
  for (final row in file.books) {
    final status = switch (row.shelf) {
      'read' => MediaStatus.completed,
      'currently-reading' => MediaStatus.active,
      'abandoned' || 'dnf' => MediaStatus.dropped,
      'paused' => MediaStatus.paused,
      _ => MediaStatus.planned,
    };
    final total = row.pages ?? 0;
    final year = row.publishedYear?.toString() ?? '';
    final id = row.isbn.isEmpty
        ? 'import:papelAmassado:book:${Uri.encodeComponent([row.title, row.author, row.publisher, year, '$total'].map(_normalized).join('|'))}'
        : 'isbn:${row.isbn}';
    entries.add(
      MediaEntry(
        id: id,
        title: row.title,
        kind: MediaKind.book,
        status: status,
        total: total,
        progress: status == MediaStatus.completed ? total : 0,
        bookPercent: status == MediaStatus.completed && total == 0 ? 100 : null,
        bookAuthor: row.author,
        bookPublisher: row.publisher,
        bookIsbn: row.isbn,
        bookImportDetails: {
          for (final field in row.details.entries)
            if (field.value.length <=
                (field.key == 'privateNotes' ? 16384 : 4096))
              field.key: field.value,
          if (row.spoiler) 'spoiler': 'true',
        },
        releaseYear: year,
        rating: row.rating?.toDouble() ?? 0,
        review: row.review,
        privateReview: true,
        history: [
          if (row.dateStarted != null)
            ActivityRecord(row.dateStarted!, null, 'Leitura iniciada'),
          if (status == MediaStatus.completed && row.dateRead != null)
            ActivityRecord(row.dateRead!, null, 'Livro lido'),
        ],
      ),
    );
  }
  return ImportPreview(entries, file.skippedRows);
}

ImportPreview decodePortableLibrary(
  String raw,
  ImportFormat format, {
  String letterboxdList = 'watched',
}) {
  if (raw.length > 10 * 1024 * 1024) {
    throw const FormatException('Arquivo muito grande.');
  }
  if (format == ImportFormat.papelAmassado) return decodePapelAmassado(raw);
  final entries = <MediaEntry>[];
  var skipped = 0;
  if (format == ImportFormat.myAnimeList) {
    if (!raw.contains('<myanimelist')) {
      throw const FormatException('XML MyAnimeList não reconhecido.');
    }
    for (final match in RegExp(r'<anime>([\s\S]*?)</anime>').allMatches(raw)) {
      final row = match.group(1)!;
      final title = _xmlText(row, 'series_title');
      final id = int.tryParse(_xmlText(row, 'series_animedb_id'));
      if (title.isEmpty || id == null || id <= 0) {
        skipped++;
        continue;
      }
      final total = int.tryParse(_xmlText(row, 'series_episodes')) ?? 0;
      final progress = int.tryParse(_xmlText(row, 'my_watched_episodes')) ?? 0;
      if (total < 0 ||
          progress < 0 ||
          (total > 0 && progress > total) ||
          progress > 100000) {
        skipped++;
        continue;
      }
      final status = _status(_xmlText(row, 'my_status'));
      entries.add(
        MediaEntry(
          id: 'mal:$id',
          title: title,
          kind: MediaKind.anime,
          source: 'MyAnimeList',
          total: total,
          progress: progress,
          status: status,
          rating: _rating(_xmlText(row, 'my_score'), 2),
          review: _xmlText(row, 'my_comments'),
        ),
      );
    }
  } else if (format == ImportFormat.trakt) {
    final data = jsonDecode(raw);
    final rows = data is List
        ? data
        : data is Map
        ? (data['items'] ??
              data['history'] ??
              data['watchlist'] ??
              data['ratings'])
        : null;
    if (rows is! List) {
      throw const FormatException('JSON Trakt não reconhecido.');
    }
    for (final value in rows) {
      if (value is! Map) {
        skipped++;
        continue;
      }
      final movie = value['movie'];
      final show = value['show'];
      final work = movie is Map
          ? movie
          : show is Map
          ? show
          : null;
      if (work == null) {
        skipped++;
        continue;
      }
      final title = work['title']?.toString().trim() ?? '';
      final year = work['year']?.toString() ?? '';
      final kind = movie is Map ? MediaKind.film : MediaKind.series;
      final ids = work['ids'];
      final imdb = ids is Map ? ids['imdb']?.toString() : null;
      final tmdb = ids is Map ? ids['tmdb'] : null;
      final trakt = ids is Map ? ids['trakt'] : null;
      final aliases = <String>[
        if (imdb != null && RegExp(r'^tt[0-9]+$').hasMatch(imdb)) 'imdb:$imdb',
        if (tmdb is int && tmdb > 0)
          'tmdb:${kind == MediaKind.film ? "movie" : "tv"}:$tmdb',
        if (trakt is int && trakt > 0)
          'trakt:${kind == MediaKind.film ? "movie" : "show"}:$trakt',
      ];
      if (title.isEmpty) {
        skipped++;
        continue;
      }
      final date = DateTime.tryParse(value['watched_at']?.toString() ?? '');
      final status = date != null && kind == MediaKind.film
          ? MediaStatus.completed
          : date != null
          ? MediaStatus.active
          : MediaStatus.planned;
      // Trakt season-relative episode numbers cannot safely be mapped to absolute numbers without metadata.
      entries.add(
        MediaEntry(
          id: aliases.isEmpty
              ? _manualId(format, kind, title, year)
              : aliases.first,
          title: title,
          kind: kind,
          releaseYear: year,
          externalIds: aliases,
          status: status,
          rating: _rating(value['rating'], 2),
          source: 'Trakt',
          history: date != null && kind == MediaKind.film
              ? [ActivityRecord(date, null, 'Filme assistido')]
              : null,
        ),
      );
    }
  } else {
    final rows = parseImportCsv(raw);
    if (rows.isEmpty) throw const FormatException('CSV vazio.');
    final headers = rows.first.map(_normalized).toList();
    final required = format == ImportFormat.letterboxd ? 'name' : 'record_json';
    if (!headers.contains(required)) {
      throw const FormatException('Cabeçalho incompatível.');
    }
    for (final row in rows.skip(1)) {
      String get(String name) {
        final index = headers.indexOf(name);
        return index >= 0 && index < row.length ? row[index] : '';
      }

      try {
        if (format == ImportFormat.miauboxdCsv) {
          final entry = LibraryBackup.decodeEntry(
            jsonDecode(get('record_json')) as Map<String, dynamic>,
          );
          entries.add(entry);
        } else {
          final title = get('name').trim();
          if (title.isEmpty) throw const FormatException('Título ausente.');
          final year = get('year');
          final uri = Uri.tryParse(get('letterboxd uri'));
          final source =
              uri != null &&
                  uri.scheme == 'https' &&
                  (uri.host == 'letterboxd.com' || uri.host == 'boxd.it')
              ? uri.toString()
              : '';
          final watched = letterboxdList != 'watchlist';
          final date = DateTime.tryParse(get('watched date'));
          entries.add(
            MediaEntry(
              id: source.isNotEmpty
                  ? 'letterboxd:$source'
                  : _manualId(format, MediaKind.film, title, year),
              title: title,
              kind: MediaKind.film,
              releaseYear: year,
              source: 'Letterboxd',
              sourceUrl: source,
              status: watched ? MediaStatus.completed : MediaStatus.planned,
              rating: _rating(get('rating'), 1),
              review: get('review'),
              history: watched && date != null
                  ? [ActivityRecord(date, null, 'Filme assistido')]
                  : null,
            ),
          );
        }
      } catch (_) {
        skipped++;
      }
    }
  }
  return ImportPreview(entries, skipped);
}

bool portableMatch(MediaEntry a, MediaEntry b) {
  if (conflictingCatalogIdentity(a, b)) return false;
  if (sameCatalogWork(a, b)) return true;
  // A title/year fallback is reserved for imports lacking verified IDs.
  // Never override two independent provider identities or infer game platforms.
  return a.kind != MediaKind.game &&
      (catalogIdentifiers(a).isEmpty || catalogIdentifiers(b).isEmpty) &&
      RegExp(r'^\d{4}$').hasMatch(a.releaseYear) &&
      a.releaseYear == b.releaseYear &&
      _normalized(a.title) == _normalized(b.title);
}

class PortableMerge {
  const PortableMerge(this.entries, this.added, this.duplicates);
  final List<MediaEntry> entries;
  final int added;
  final int duplicates;
}

PortableMerge mergePortableLibrary(
  Iterable<MediaEntry> current,
  Iterable<MediaEntry> imported,
  ConflictPolicy policy,
) {
  final result = current
      .map((entry) => MediaEntry.fromJson(entry.toJson()))
      .toList();
  var added = 0;
  var duplicates = 0;
  for (final incoming in imported) {
    final matches = result.indexed
        .where((pair) => portableMatch(pair.$2, incoming))
        .toList();
    if (matches.isEmpty) {
      if (result.any((entry) => entry.id == incoming.id)) {
        duplicates++;
        continue;
      }
      result.add(MediaEntry.fromJson(incoming.toJson()));
      added++;
    } else {
      duplicates++;
      if (matches.length != 1) continue;
      final index = matches.single.$1;
      final local = result[index];
      if (policy == ConflictPolicy.keepLocal) {
        if (sameCatalogWork(local, incoming)) {
          result[index] = withCatalogAliases(local, incoming);
        }
        continue;
      }
      final data = sameCatalogWork(local, incoming)
          ? withCatalogAliases(local, incoming).toJson()
          : local.toJson();
      // Only replace explicitly supported personal fields; retain integrations and metadata.
      data['status'] = incoming.status.name;
      if (incoming.rating > 0) data['rating'] = incoming.rating;
      if (incoming.review.isNotEmpty) {
        data['review'] = incoming.review;
        if (incoming.privateReview) data['privateReview'] = true;
      }
      if (local.kind == MediaKind.book && incoming.kind == MediaKind.book) {
        if (incoming.bookImportDetails.isNotEmpty) {
          data['bookImportDetails'] = {
            ...local.bookImportDetails,
            ...incoming.bookImportDetails,
          };
        }
        if (local.bookAuthor.isEmpty && incoming.bookAuthor.isNotEmpty) {
          data['bookAuthor'] = incoming.bookAuthor;
        }
        if (local.bookPublisher.isEmpty && incoming.bookPublisher.isNotEmpty) {
          data['bookPublisher'] = incoming.bookPublisher;
        }
        if (local.bookIsbn.isEmpty && incoming.bookIsbn.isNotEmpty) {
          data['bookIsbn'] = incoming.bookIsbn;
        }
        if (local.total == 0 &&
            incoming.total > 0 &&
            local.bookProgressPercent == null) {
          data['total'] = incoming.total;
        }
        if (incoming.status == MediaStatus.completed) {
          final total = data['total'] as int;
          data['progress'] = total;
          if (total == 0) data['bookPercent'] = 100;
        }
      }
      if (local.episodic &&
          (local.total == 0 || incoming.progress <= local.total) &&
          incoming.progress > local.progress) {
        final watched = {...local.watchedEpisodes, ...incoming.watchedEpisodes};
        if (local.total == 0 || watched.every((n) => n <= local.total)) {
          data['watchedEpisodes'] = watched.toList();
          data['progress'] = watched.length;
        }
      }
      final history = {
        for (final record in [...local.history, ...incoming.history])
          '${record.at.toUtc()}|${record.episode}|${record.label}': record,
      };
      data['history'] = history.values
          .map((record) => record.toJson())
          .toList();
      result[index] = MediaEntry.fromJson(data);
    }
  }
  return PortableMerge(result, added, duplicates);
}

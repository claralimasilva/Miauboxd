import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'discover_comics.dart';
import 'library.dart';

/// A chapter already accepted by the confirmed-link contract in PR #238.
class MiauyomiChapterRead extends ActivityRecord {
  const MiauyomiChapterRead({
    required this.ownerId,
    required this.linkId,
    required this.chapterKey,
    required String label,
    required DateTime recordedAt,
    this.chapterNumber,
  }) : super(recordedAt, null, label);

  final String ownerId;
  final String linkId;
  final String chapterKey;
  final double? chapterNumber;
}

/// In-memory display of chapter receipts for one confirmed work link.
/// Receipts stay separate from editable library records and page progress.
class MiauyomiChapterHistory extends ChangeNotifier {
  MiauyomiChapterHistory({
    required this.ownerId,
    required this.linkId,
    required MediaEntry confirmedEdition,
  }) : recordId = confirmedEdition.id,
       _edition = editionIdentity(confirmedEdition);

  final String ownerId;
  final String linkId;
  final String recordId;
  final String _edition;
  final _reads = <String, MiauyomiChapterRead>{};

  static final _chapterKey = RegExp(r'^[0-9a-f]{64}$');
  static final _catalogId = RegExp(
    r'^(anilist:manga|mal:manga|kitsu:manga):[1-9][0-9]{0,11}$',
  );
  static const _comicFormats = {
    'Mangá',
    'Manhwa',
    'Manhua',
    'Webtoon',
    'HQ',
    'Quadrinhos',
  };

  static List<String> _aliases(MediaEntry entry) =>
      ({entry.id, ...entry.externalIds}.where(_catalogId.hasMatch).toList()
        ..sort());

  // Same ordered raw fields as the hosted writer generation signature.
  // Never send the rest of the library entry.
  static List<Object?> identity(MediaEntry entry) {
    final json = entry.toJson();
    return [
      json['id'],
      json['incarnation_id'],
      json['kind'],
      json['title'],
      json['bookAuthor'],
      json['source'],
      json['bookPublisher'],
      json['bookLanguage'],
      json['releaseYear'],
      json['externalIds'],
      json['bookIsbn'],
      json['bookFanfic'],
      json['platforms'],
    ];
  }

  static String editionIdentity(MediaEntry entry) =>
      jsonEncode(identity(entry));

  static bool supports(MediaEntry entry) =>
      entry.incarnationId != null &&
      entry.kind == MediaKind.book &&
      !entry.isFanfic &&
      (_aliases(entry).isNotEmpty ||
          entry.platforms.any(_comicFormats.contains) ||
          isDiscoverComic(entry));

  void receive(MiauyomiChapterRead read) {
    if (read.ownerId != ownerId ||
        read.linkId != linkId ||
        !_chapterKey.hasMatch(read.chapterKey) ||
        read.label.trim().isEmpty ||
        read.label.runes.length > 160 ||
        (read.chapterNumber != null &&
            (!read.chapterNumber!.isFinite || read.chapterNumber! < 0)) ||
        _reads.containsKey(read.chapterKey)) {
      return;
    }
    _reads[read.chapterKey] = read;
    notifyListeners();
  }

  List<MiauyomiChapterRead> forWork(
    Iterable<MediaEntry> library, {
    required String? activeOwner,
    required String id,
  }) {
    if (activeOwner != ownerId || id != recordId || _reads.isEmpty) {
      return const [];
    }
    final matches = library.where((entry) => entry.id == recordId).take(2);
    if (matches.length != 1) return const [];
    final entry = matches.single;
    if (!supports(entry) || editionIdentity(entry) != _edition) {
      return const [];
    }
    return _reads.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  }
}

double? _chapterNumber(Object? value) {
  if (value == null) return null;
  if (value is! num || !value.isFinite || value < 0) {
    throw const FormatException('Número de capítulo inválido.');
  }
  return value.toDouble();
}

final _verifiableCatalogIdPattern = RegExp(
  r'^(anilist|mal|kitsu):manga:([1-9][0-9]{0,11})$',
);
final _anilistMangaPath = RegExp(r'^/manga/[1-9][0-9]{0,11}(?:/[^/]+)?/?$');
final _malMangaPath = RegExp(r'^/manga/[1-9][0-9]{0,11}(?:/[^/]+)?/?$');
final _kitsuMangaPath = RegExp(r'^/manga/[a-zA-Z0-9][a-zA-Z0-9_-]{0,120}/?$');

/// Returns a verifiable public manga catalog URL (AniList, MyAnimeList or
/// Kitsu) for menu actions like "Abrir no navegador" and "Copiar link".
/// Private reader URLs, arbitrary hosts, HTTP URLs and credential-bearing URLs
/// always return null.
Uri? verifiablePublicMangaUrl(MediaEntry entry) {
  if (entry.kind != MediaKind.book || entry.isFanfic) return null;
  final raw = entry.sourceUrl.trim();
  if (raw.isNotEmpty) {
    final uri = Uri.tryParse(raw);
    if (uri != null &&
        uri.scheme == 'https' &&
        uri.userInfo.isEmpty &&
        !uri.hasFragment &&
        !uri.hasQuery &&
        (uri.port == 443 || !uri.hasPort)) {
      final host = uri.host.toLowerCase();
      final ok =
          (host == 'anilist.co' && _anilistMangaPath.hasMatch(uri.path)) ||
          (host == 'myanimelist.net' && _malMangaPath.hasMatch(uri.path)) ||
          ((host == 'kitsu.app' || host == 'kitsu.io') &&
              _kitsuMangaPath.hasMatch(uri.path));
      if (ok) return uri;
    }
  }
  final ids = <String>{entry.id, ...entry.externalIds}.toList()..sort();
  for (final id in ids) {
    final match = _verifiableCatalogIdPattern.firstMatch(id);
    if (match == null) continue;
    final provider = match.group(1)!;
    final value = match.group(2)!;
    return switch (provider) {
      'anilist' => Uri.https('anilist.co', '/manga/$value'),
      'mal' => Uri.https('myanimelist.net', '/manga/$value'),
      'kitsu' => Uri.https('kitsu.app', '/manga/$value'),
      _ => null,
    };
  }
  return null;
}

/// Explicit receipt high-water mark, independent of manual book/page progress.
class MiauyomiMonitorProgress {
  const MiauyomiMonitorProgress(this.maxChapterNumber, this.latestChapterLabel);

  final double? maxChapterNumber;
  final String? latestChapterLabel;
}

class MiauyomiHistoryResult {
  MiauyomiHistoryResult(
    this.history,
    this.truncated, [
    this.progress = const MiauyomiMonitorProgress(null, null),
  ]);
  final MiauyomiChapterHistory history;
  final bool truncated;
  final MiauyomiMonitorProgress progress;

  static MiauyomiHistoryResult parse(
    Object? payload, {
    required String ownerId,
    required MediaEntry entry,
  }) {
    const malformed = FormatException('Histórico do monitor inválido.');
    if (payload is! Map ||
        payload['record_id'] != entry.id ||
        payload['incarnation_id'] != entry.incarnationId ||
        payload['link_id'] is! String ||
        payload['truncated'] is! bool ||
        payload['chapters'] is! List ||
        !MiauyomiChapterHistory.supports(entry)) {
      throw malformed;
    }
    final link = payload['link_id'] as String;
    if (!RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    ).hasMatch(link)) {
      throw malformed;
    }
    final chapters = payload['chapters'] as List;
    if (chapters.length > 100) throw malformed;
    final seen = <String>{};
    final reads = <MiauyomiChapterRead>[];
    for (final item in chapters) {
      if (item is! Map ||
          item['chapter_key'] is! String ||
          item['chapter_label'] is! String ||
          item['recorded_at'] is! String) {
        throw malformed;
      }
      final key = item['chapter_key'] as String;
      final label = item['chapter_label'] as String;
      final date = DateTime.tryParse(item['recorded_at'] as String);
      if (!MiauyomiChapterHistory._chapterKey.hasMatch(key) ||
          !seen.add(key) ||
          label.trim().isEmpty ||
          label.runes.length > 160 ||
          date == null ||
          !date.isUtc) {
        throw malformed;
      }
      reads.add(
        MiauyomiChapterRead(
          ownerId: ownerId,
          linkId: link,
          chapterKey: key,
          label: label,
          recordedAt: date,
          chapterNumber: _chapterNumber(item['chapter_number']),
        ),
      );
    }
    // The max comes from ALL accepted receipts, not the 100 visible rows.
    // Older servers omit progress; never infer a number from a label.
    final rawProgress = payload['progress'];
    final latest = reads.isEmpty ? null : reads.first.label;
    double? maximum;
    if (rawProgress != null) {
      if (rawProgress is! Map ||
          !rawProgress.containsKey('max_chapter_number') ||
          !rawProgress.containsKey('latest_chapter_label')) {
        throw malformed;
      }
      final maxNumber = _chapterNumber(rawProgress['max_chapter_number']);
      if (rawProgress['latest_chapter_label'] != latest ||
          (reads.isEmpty && maxNumber != null) ||
          reads.any((read) {
            final number = read.chapterNumber;
            return number != null && (maxNumber == null || number > maxNumber);
          })) {
        throw malformed;
      }
      maximum = maxNumber;
    }
    final history = MiauyomiChapterHistory(
      ownerId: ownerId,
      linkId: link,
      confirmedEdition: entry,
    );
    for (final read in reads) {
      history.receive(read);
    }
    return MiauyomiHistoryResult(
      history,
      payload['truncated'] as bool,
      MiauyomiMonitorProgress(maximum, latest),
    );
  }
}

enum MiauyomiChapterReadSource { unread, imported, event }

class MiauyomiCatalogChapter {
  const MiauyomiCatalogChapter({
    required this.position,
    required this.chapterKey,
    required this.label,
    required this.isRead,
    required this.readSource,
    this.chapterNumber,
    this.recordedAt,
    this.groupKey,
    this.grouping,
    this.variantCount = 1,
  });

  final int position;
  final String chapterKey;
  final String label;
  final double? chapterNumber;
  final bool isRead;
  final MiauyomiChapterReadSource readSource;
  final DateTime? recordedAt;
  // The group key is presentation-only; chapterKey is the raw representative.
  final String? groupKey;
  final String? grouping;
  final int variantCount;
  String get displayKey => groupKey ?? chapterKey;
}

class MiauyomiCatalogProgress {
  const MiauyomiCatalogProgress({
    required this.totalChapters,
    required this.readChapters,
    required this.unreadChapters,
    this.maxChapterNumber,
    this.latestChapterLabel,
    this.extraReadCount = 0,
    this.rawVariantCount,
  });

  final int totalChapters;
  final int readChapters;
  final int unreadChapters;
  final double? maxChapterNumber;
  final String? latestChapterLabel;
  final int extraReadCount;
  final int? rawVariantCount;
}

class MiauyomiChaptersPage {
  const MiauyomiChaptersPage({
    required this.recordId,
    required this.incarnationId,
    required this.linkId,
    required this.linkActive,
    required this.catalogRevision,
    required this.updatedAt,
    required this.progress,
    required this.chapters,
    required this.offset,
    required this.hasMore,
    required this.nextOffset,
    this.progressDigest,
  });

  final String recordId;
  final String incarnationId;
  final String linkId;
  final bool linkActive;
  final int catalogRevision;
  final DateTime? updatedAt;
  final MiauyomiCatalogProgress progress;
  final List<MiauyomiCatalogChapter> chapters;
  final int offset;
  final bool hasMore;
  final int? nextOffset;
  final String? progressDigest;
  bool get isLogical => progressDigest != null;

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static MiauyomiChaptersPage fromLegacyHistory(
    MiauyomiHistoryResult legacy, {
    required MediaEntry entry,
    required String ownerId,
    required bool linkActive,
  }) {
    final reads = legacy.history.forWork(
      [entry],
      activeOwner: ownerId,
      id: entry.id,
    );
    final chapters = [
      for (var i = 0; i < reads.length; i++)
        MiauyomiCatalogChapter(
          position: i,
          chapterKey: reads[i].chapterKey,
          label: reads[i].label,
          chapterNumber: reads[i].chapterNumber,
          isRead: true,
          readSource: MiauyomiChapterReadSource.event,
          recordedAt: reads[i].at,
        ),
    ];
    return MiauyomiChaptersPage(
      recordId: entry.id,
      incarnationId: entry.incarnationId ?? '',
      linkId: legacy.history.linkId,
      linkActive: linkActive,
      catalogRevision: 0,
      updatedAt: null,
      progress: MiauyomiCatalogProgress(
        totalChapters: chapters.length,
        readChapters: chapters.length,
        unreadChapters: 0,
        maxChapterNumber: legacy.progress.maxChapterNumber,
        latestChapterLabel: legacy.progress.latestChapterLabel,
      ),
      chapters: List.unmodifiable(chapters),
      offset: 0,
      hasMore: false,
      nextOffset: null,
    );
  }

  static MiauyomiChaptersPage parse(
    Object? payload, {
    required String ownerId,
    required MediaEntry entry,
  }) {
    const malformed = FormatException('Catálogo de capítulos inválido.');
    if (payload is! Map ||
        ownerId.trim().isEmpty ||
        !MiauyomiChapterHistory.supports(entry) ||
        payload['record_id'] != entry.id ||
        payload['incarnation_id'] != entry.incarnationId ||
        payload['link_id'] is! String ||
        payload['link_active'] is! bool ||
        payload['catalog_revision'] is! int ||
        payload['offset'] is! int ||
        payload['has_more'] is! bool ||
        payload['progress'] is! Map ||
        payload['chapters'] is! List) {
      throw malformed;
    }
    final linkId = payload['link_id'] as String;
    final catalogRevision = payload['catalog_revision'] as int;
    final offset = payload['offset'] as int;
    final hasMore = payload['has_more'] as bool;
    final rawNextOffset = payload['next_offset'];
    if (!_uuid.hasMatch(linkId) || catalogRevision < 0 || offset < 0) {
      throw malformed;
    }
    DateTime? updatedAt;
    final rawUpdated = payload['updated_at'];
    if (rawUpdated != null) {
      if (rawUpdated is! String) throw malformed;
      updatedAt = DateTime.tryParse(rawUpdated);
      if (updatedAt == null || !updatedAt.isUtc) throw malformed;
    }
    final rawProgress = payload['progress'] as Map;
    final totalChapters = rawProgress['total_chapters'];
    final readChapters = rawProgress['read_chapters'];
    final unreadChapters = rawProgress['unread_chapters'];
    final extraReadCount = rawProgress['extra_read_count'] ?? 0;
    final latestLabel = rawProgress['latest_chapter_label'];
    if (totalChapters is! int ||
        readChapters is! int ||
        unreadChapters is! int ||
        extraReadCount is! int ||
        totalChapters < 0 ||
        readChapters < 0 ||
        unreadChapters < 0 ||
        extraReadCount < 0 ||
        readChapters + unreadChapters != totalChapters ||
        (latestLabel != null &&
            (latestLabel is! String ||
                latestLabel.trim().isEmpty ||
                latestLabel.runes.length > 160))) {
      throw malformed;
    }
    final maxChapterNumber = _chapterNumber(rawProgress['max_chapter_number']);

    final rawChapters = payload['chapters'] as List;
    if (rawChapters.length > 100) throw malformed;
    final seenKeys = <String>{};
    final chapters = <MiauyomiCatalogChapter>[];
    for (var i = 0; i < rawChapters.length; i++) {
      final item = rawChapters[i];
      if (item is! Map ||
          item['position'] is! int ||
          item['chapter_key'] is! String ||
          item['chapter_label'] is! String ||
          item['is_read'] is! bool ||
          item['read_source'] is! String) {
        throw malformed;
      }
      final position = item['position'] as int;
      final key = item['chapter_key'] as String;
      final label = item['chapter_label'] as String;
      final isRead = item['is_read'] as bool;
      final source = switch (item['read_source']) {
        'unread' => MiauyomiChapterReadSource.unread,
        'imported' => MiauyomiChapterReadSource.imported,
        'event' => MiauyomiChapterReadSource.event,
        _ => throw malformed,
      };
      if (position != offset + i ||
          !MiauyomiChapterHistory._chapterKey.hasMatch(key) ||
          !seenKeys.add(key) ||
          label.trim().isEmpty ||
          label.runes.length > 160) {
        throw malformed;
      }
      final rawRecordedAt = item['recorded_at'];
      DateTime? recordedAt;
      if (source == MiauyomiChapterReadSource.event) {
        if (!isRead || rawRecordedAt is! String) throw malformed;
        recordedAt = DateTime.tryParse(rawRecordedAt);
        if (recordedAt == null || !recordedAt.isUtc) throw malformed;
      } else if (source == MiauyomiChapterReadSource.imported) {
        // Imported read state must never carry a fabricated date.
        if (!isRead || rawRecordedAt != null) throw malformed;
      } else {
        if (isRead || rawRecordedAt != null) throw malformed;
      }
      chapters.add(
        MiauyomiCatalogChapter(
          position: position,
          chapterKey: key,
          label: label,
          chapterNumber: _chapterNumber(item['chapter_number']),
          isRead: isRead,
          readSource: source,
          recordedAt: recordedAt,
        ),
      );
    }

    int? nextOffset;
    if (hasMore) {
      if (rawNextOffset is! int ||
          rawNextOffset != offset + chapters.length ||
          rawNextOffset >= totalChapters) {
        throw malformed;
      }
      nextOffset = rawNextOffset;
    } else if (rawNextOffset != null) {
      throw malformed;
    }

    return MiauyomiChaptersPage(
      recordId: entry.id,
      incarnationId: entry.incarnationId!,
      linkId: linkId,
      linkActive: payload['link_active'] as bool,
      catalogRevision: catalogRevision,
      updatedAt: updatedAt,
      progress: MiauyomiCatalogProgress(
        totalChapters: totalChapters,
        readChapters: readChapters,
        unreadChapters: unreadChapters,
        maxChapterNumber: maxChapterNumber,
        latestChapterLabel: latestLabel as String?,
        extraReadCount: extraReadCount,
      ),
      chapters: List.unmodifiable(chapters),
      offset: offset,
      hasMore: hasMore,
      nextOffset: nextOffset,
    );
  }

  /// Parse v2 separately so a v1 response cannot be mistaken for grouped data.
  static MiauyomiChaptersPage parseLogical(
    Object? payload, {
    required String ownerId,
    required MediaEntry entry,
  }) {
    const malformed = FormatException('Projeção lógica de capítulos inválida.');
    bool exact(Map value, Set<String> keys) =>
        value.length == keys.length && value.keys.every(keys.contains);
    if (payload is! Map ||
        !exact(payload, const {
          'record_id',
          'incarnation_id',
          'link_id',
          'link_active',
          'catalog_revision',
          'progress_digest',
          'updated_at',
          'offset',
          'has_more',
          'next_offset',
          'progress',
          'chapters',
        })) {
      throw malformed;
    }
    final digest = payload['progress_digest'];
    if (digest is! String ||
        !MiauyomiChapterHistory._chapterKey.hasMatch(digest)) {
      throw malformed;
    }
    // Reuse strict identity, typed number, order and date validation.
    final raw = parse(payload, ownerId: ownerId, entry: entry);
    final progress = payload['progress'] as Map;
    final rawCount = progress['raw_variant_count'];
    if (!exact(progress, const {
          'total_chapters',
          'raw_variant_count',
          'read_chapters',
          'unread_chapters',
          'max_chapter_number',
          'latest_chapter_label',
          'extra_read_count',
        }) ||
        progress['extra_read_count'] is! int ||
        rawCount is! int ||
        rawCount < raw.progress.totalChapters ||
        (raw.catalogRevision > 0 && rawCount > 50000) ||
        ((raw.catalogRevision == 0) != (raw.updatedAt == null)) ||
        (raw.catalogRevision == 0 &&
            (rawCount != raw.progress.totalChapters ||
                raw.progress.unreadChapters != 0 ||
                raw.progress.extraReadCount != 0))) {
      throw malformed;
    }
    final groups = <String>{};
    final numbers = <double>{};
    final chapters = <MiauyomiCatalogChapter>[];
    for (var i = 0; i < raw.chapters.length; i++) {
      final row = raw.chapters[i];
      final item = (payload['chapters'] as List)[i] as Map;
      final key = item['group_key'];
      final grouping = item['grouping'];
      final count = item['variant_count'];
      if (!exact(item, const {
            'position',
            'group_key',
            'grouping',
            'variant_count',
            'chapter_key',
            'chapter_label',
            'chapter_number',
            'is_read',
            'read_source',
            'recorded_at',
          }) ||
          key is! String ||
          !MiauyomiChapterHistory._chapterKey.hasMatch(key) ||
          !groups.add(key) ||
          (grouping != 'number' && grouping != 'raw') ||
          count is! int ||
          count < 1 ||
          count > rawCount ||
          (grouping == 'raw' && count != 1) ||
          (grouping == 'number' &&
              (row.chapterNumber == null ||
                  row.chapterNumber! > 1000000000 ||
                  !numbers.add(row.chapterNumber!))) ||
          (raw.catalogRevision == 0 &&
              (grouping != 'raw' ||
                  row.readSource != MiauyomiChapterReadSource.event))) {
        throw malformed;
      }
      chapters.add(
        MiauyomiCatalogChapter(
          position: row.position,
          chapterKey: row.chapterKey,
          label: row.label,
          chapterNumber: row.chapterNumber,
          isRead: row.isRead,
          readSource: row.readSource,
          recordedAt: row.recordedAt,
          groupKey: key,
          grouping: grouping as String,
          variantCount: count,
        ),
      );
    }
    final total = raw.progress.totalChapters;
    if (raw.offset > total ||
        raw.offset + chapters.length > total ||
        raw.hasMore != (raw.offset + chapters.length < total) ||
        (raw.hasMore && chapters.isEmpty)) {
      throw malformed;
    }
    final result = MiauyomiChaptersPage(
      recordId: raw.recordId,
      incarnationId: raw.incarnationId,
      linkId: raw.linkId,
      linkActive: raw.linkActive,
      catalogRevision: raw.catalogRevision,
      updatedAt: raw.updatedAt,
      progressDigest: digest,
      progress: MiauyomiCatalogProgress(
        totalChapters: total,
        readChapters: raw.progress.readChapters,
        unreadChapters: raw.progress.unreadChapters,
        maxChapterNumber: raw.progress.maxChapterNumber,
        latestChapterLabel: raw.progress.latestChapterLabel,
        extraReadCount: raw.progress.extraReadCount,
        rawVariantCount: rawCount,
      ),
      chapters: List.unmodifiable(chapters),
      offset: raw.offset,
      hasMore: raw.hasMore,
      nextOffset: raw.nextOffset,
    );
    _validateLogicalRows(
      result,
      chapters,
      complete: raw.offset == 0 && !raw.hasMore,
    );
    return result;
  }

  static void _validateLogicalRows(
    MiauyomiChaptersPage page,
    List<MiauyomiCatalogChapter> rows, {
    required bool complete,
  }) {
    const malformed = FormatException('Grupos de capítulos inválidos.');
    final groups = <String>{};
    final keys = <String>{};
    final numbers = <double>{};
    var variants = 0;
    var read = 0;
    for (final row in rows) {
      if (row.groupKey == null ||
          !groups.add(row.groupKey!) ||
          !keys.add(row.chapterKey) ||
          (row.grouping == 'number' &&
              (row.chapterNumber == null ||
                  !numbers.add(row.chapterNumber!)))) {
        throw malformed;
      }
      variants += row.variantCount;
      if (row.isRead) read++;
    }
    final progress = page.progress;
    if (variants > progress.rawVariantCount! ||
        read > progress.readChapters ||
        rows.length - read > progress.unreadChapters ||
        (complete &&
            (rows.length != progress.totalChapters ||
                variants != progress.rawVariantCount ||
                read != progress.readChapters))) {
      throw malformed;
    }
  }

  static List<MiauyomiCatalogChapter> mergeContinuation(
    MiauyomiChaptersPage previous,
    List<MiauyomiCatalogChapter> loaded,
    MiauyomiChaptersPage next,
  ) {
    const malformed = FormatException('Continuação de capítulos inválida.');
    if (!previous.hasMore ||
        previous.nextOffset != next.offset ||
        loaded.length != next.offset ||
        previous.recordId != next.recordId ||
        previous.incarnationId != next.incarnationId ||
        previous.linkId != next.linkId ||
        previous.linkActive != next.linkActive ||
        previous.catalogRevision != next.catalogRevision ||
        previous.progressDigest != next.progressDigest) {
      throw malformed;
    }
    final merged = [...loaded, ...next.chapters];
    if (previous.isLogical) {
      final old = previous.progress;
      final fresh = next.progress;
      if (previous.updatedAt != next.updatedAt ||
          old.totalChapters != fresh.totalChapters ||
          old.readChapters != fresh.readChapters ||
          old.unreadChapters != fresh.unreadChapters ||
          old.rawVariantCount != fresh.rawVariantCount ||
          old.maxChapterNumber != fresh.maxChapterNumber ||
          old.latestChapterLabel != fresh.latestChapterLabel ||
          old.extraReadCount != fresh.extraReadCount) {
        throw malformed;
      }
      for (var i = 0; i < merged.length; i++) {
        if (merged[i].position != i) throw malformed;
      }
      _validateLogicalRows(next, merged, complete: !next.hasMore);
    }
    return List.unmodifiable(merged);
  }
}

/// The saved writer hashes PostgreSQL JSONB's textual scalar/array format.
/// Reject maps, doubles and any unsupported shapes rather than guessing.
String? miauyomiDiaryEditionSignature(MediaEntry entry) {
  String encode(Object? value) {
    if (value is List) return '[${value.map(encode).join(', ')}]';
    if (value == null || value is bool || value is String || value is int) {
      return jsonEncode(value);
    }
    throw const FormatException('Unsupported identity');
  }

  try {
    return sha256
        .convert(utf8.encode(encode(MiauyomiChapterHistory.identity(entry))))
        .toString();
  } on FormatException {
    return null;
  }
}

class MiauyomiDiaryReceipt {
  const MiauyomiDiaryReceipt(
    this.recordId,
    this.incarnation,
    this.signature,
    this.read,
  );
  final String recordId;
  final String incarnation;
  final String signature;
  final MiauyomiChapterRead read;

  bool matches(MediaEntry entry, String? owner) =>
      owner == read.ownerId &&
      entry.id == recordId &&
      entry.incarnationId == incarnation &&
      MiauyomiChapterHistory.supports(entry) &&
      miauyomiDiaryEditionSignature(entry) == signature;
}

class MiauyomiDiaryPage {
  const MiauyomiDiaryPage(this.receipts, this.cursor);
  final List<MiauyomiDiaryReceipt> receipts;
  final Map<String, Object?>? cursor;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _hash = RegExp(r'^[0-9a-f]{64}$');

  static MiauyomiDiaryPage parse(Object? payload, String owner) {
    const malformed = FormatException('Histórico do Diário inválido.');
    if (payload is! Map ||
        payload['chapters'] is! List ||
        payload['as_of'] is! String ||
        !payload.containsKey('next_cursor')) {
      throw malformed;
    }
    final asOf = DateTime.tryParse(payload['as_of'] as String);
    if (asOf == null || !asOf.isUtc) throw malformed;
    final rows = payload['chapters'] as List;
    if (rows.length > 50) throw malformed;
    final receipts = <MiauyomiDiaryReceipt>[];
    final seen = <(String, String)>{};
    for (final row in rows) {
      if (row is! Map) throw malformed;
      final record = row['record_id'];
      final incarnation = row['incarnation_id'];
      final signature = row['edition_signature'];
      final link = row['link_id'];
      final key = row['chapter_key'];
      final label = row['chapter_label'];
      final date = row['recorded_at'];
      if (record is! String ||
          record.isEmpty ||
          record.runes.length > 256 ||
          incarnation is! String ||
          !_uuid.hasMatch(incarnation) ||
          signature is! String ||
          !_hash.hasMatch(signature) ||
          link is! String ||
          !_uuid.hasMatch(link) ||
          key is! String ||
          !_hash.hasMatch(key) ||
          !seen.add((record, key)) ||
          label is! String ||
          label.trim().isEmpty ||
          label.runes.length > 160 ||
          date is! String) {
        throw malformed;
      }
      final at = DateTime.tryParse(date);
      if (at == null ||
          !at.isUtc ||
          at.isAfter(asOf) ||
          (receipts.isNotEmpty && at.isAfter(receipts.last.read.at))) {
        throw malformed;
      }
      receipts.add(
        MiauyomiDiaryReceipt(
          record,
          incarnation,
          signature,
          MiauyomiChapterRead(
            ownerId: owner,
            linkId: link,
            chapterKey: key,
            label: label,
            recordedAt: at,
            chapterNumber: _chapterNumber(row['chapter_number']),
          ),
        ),
      );
    }
    final rawCursor = payload['next_cursor'];
    Map<String, Object?>? cursor;
    if (rawCursor != null) {
      if (rawCursor is! Map ||
          rows.length != 50 ||
          rawCursor['as_of'] != payload['as_of'] ||
          rawCursor['recorded_at'] != rows.last['recorded_at'] ||
          rawCursor['record_id'] != receipts.last.recordId ||
          rawCursor['chapter_key'] != receipts.last.read.chapterKey) {
        throw malformed;
      }
      cursor = {
        'as_of': rawCursor['as_of'],
        'recorded_at': rawCursor['recorded_at'],
        'record_id': rawCursor['record_id'],
        'chapter_key': rawCursor['chapter_key'],
      };
    }
    return MiauyomiDiaryPage(List.unmodifiable(receipts), cursor);
  }
}

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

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
          entry.platforms.any(_comicFormats.contains));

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

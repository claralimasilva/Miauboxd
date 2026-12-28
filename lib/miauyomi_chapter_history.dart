import 'dart:convert';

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
  }) : super(recordedAt, null, label);

  final String ownerId;
  final String linkId;
  final String chapterKey;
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

class MiauyomiHistoryResult {
  MiauyomiHistoryResult(this.history, this.truncated);
  final MiauyomiChapterHistory history;
  final bool truncated;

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
        ),
      );
    }
    final history = MiauyomiChapterHistory(
      ownerId: ownerId,
      linkId: link,
      confirmedEdition: entry,
    );
    for (final read in reads) {
      history.receive(read);
    }
    return MiauyomiHistoryResult(history, payload['truncated'] as bool);
  }
}

/// In-session copies of explicitly consulted, validated per-work receipts.
/// No network, serialization, library-wide lookup, or inferred completions.
class MiauyomiDiaryHistory {
  static const _maxWorks = 20;
  int _generation = 0;
  int get generation => _generation;
  final _works = <String, ({
    String owner,
    int accountRevision,
    String edition,
    List<MiauyomiChapterRead> reads,
  })>{};

  void remember(
    MediaEntry entry,
    MiauyomiHistoryResult? result, {
    required String owner,
    required int accountRevision,
  }) {
    _works.remove(entry.id);
    if (result == null) return;
    final reads = result.history.forWork([entry], activeOwner: owner, id: entry.id);
    if (reads.isEmpty) return;
    if (_works.length >= _maxWorks) _works.remove(_works.keys.first);
    _works[entry.id] = (
      owner: owner, accountRevision: accountRevision,
      edition: MiauyomiChapterHistory.editionIdentity(entry),
      reads: List.unmodifiable(reads),
    );
  }

  List<MiauyomiChapterRead> forWork(
    MediaEntry entry, {
    required String? owner,
    required int accountRevision,
  }) {
    final saved = _works[entry.id];
    if (saved == null || owner != saved.owner ||
        saved.accountRevision != accountRevision ||
        saved.edition != MiauyomiChapterHistory.editionIdentity(entry)) {
      return const [];
    }
    return saved.reads;
  }

  void clear() {
    _generation++;
    _works.clear();
  }
}

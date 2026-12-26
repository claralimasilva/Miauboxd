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
       _edition = _editionIdentity(confirmedEdition);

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

  // Use the confirmed edition snapshot, never a title or catalog alias lookup.
  // Include the local edition year even when the release year stays the same.
  static String _editionIdentity(MediaEntry entry) => jsonEncode([
    entry.id,
    entry.title,
    entry.bookAuthor,
    entry.source,
    entry.bookPublisher,
    entry.bookLanguage,
    entry.releaseYear,
    entry.bookIsbn,
    entry.bookEditionYear,
    _aliases(entry),
  ]);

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
    if (entry.kind != MediaKind.book ||
        entry.isFanfic ||
        (_aliases(entry).isEmpty &&
            !entry.platforms.any(_comicFormats.contains)) ||
        _editionIdentity(entry) != _edition) {
      return const [];
    }
    return _reads.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  }
}

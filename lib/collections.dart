import 'dart:convert';

import 'library.dart';

class MediaCollection {
  MediaCollection({
    required this.id,
    required this.title,
    this.cover = '',
    this.franchise = false,
    this.recommended = false,
    Iterable<String> ids = const [],
  }) : ids = ids.toSet().toList();

  final String id;
  final String title;
  final String cover;
  final bool franchise;
  final bool recommended;
  final List<String> ids;

  List<MediaEntry> works(Iterable<MediaEntry> entries) {
    final index = {for (final entry in entries) entry.id: entry};
    return [
      for (final id in ids)
        if (index.containsKey(id)) index[id]!,
    ];
  }

  void move(int from, int to) {
    if (to > from) to--;
    ids.insert(to, ids.removeAt(from));
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'cover': cover,
    'franchise': franchise,
    'recommended': recommended,
    'ids': ids,
  };

  factory MediaCollection.fromJson(Map<String, dynamic> json) =>
      MediaCollection(
        id: json['id'] as String,
        title: json['title'] as String,
        cover: json['cover'] as String? ?? '',
        franchise: json['franchise'] == true,
        recommended: json['recommended'] == true,
        ids: (json['ids'] as List).cast<String>(),
      );
}

String encodeCollections(List<MediaCollection> collections) =>
    jsonEncode(collections.map((collection) => collection.toJson()).toList());

List<MediaCollection> decodeCollections(String raw) => (jsonDecode(raw) as List)
    .map((row) => MediaCollection.fromJson(row as Map<String, dynamic>))
    .toList();

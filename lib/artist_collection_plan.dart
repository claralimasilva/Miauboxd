import 'collections.dart';
import 'library.dart';

typedef ArtistCollectionSave =
    Future<bool> Function(
      List<MediaEntry> works,
      String? collectionId,
      String? newTitle,
    );

class ArtistCollectionPlan {
  const ArtistCollectionPlan(this.entries, this.collections, this.addedWorks);
  final List<MediaEntry> entries;
  final List<MediaCollection> collections;
  final int addedWorks;
}

/// Reuse canonical IDs already saved. New entries start as planned and only
/// carry public metadata; existing personal history/ratings are untouched.
ArtistCollectionPlan planArtistCollection({
  required List<MediaEntry> library,
  required List<MediaCollection> collections,
  required List<MediaEntry> works,
  required String collectionId,
  String? newTitle,
}) {
  if (works.isEmpty || works.length > 200) {
    throw const FormatException('Seleção inválida.');
  }
  final entries = List<MediaEntry>.of(library);
  final ids = <String>{};
  for (final work in works) {
    final matches = entries.where((e) => sameCatalogWork(e, work)).toList();
    if (matches.length > 1) {
      throw const FormatException('Obra duplicada na biblioteca.');
    }
    if (matches.isNotEmpty) {
      ids.add(matches.single.id);
      continue;
    }
    if (catalogIdentifiers(work).isEmpty) {
      throw const FormatException('Obra sem identificação de catálogo.');
    }
    if (entries.any((e) => e.id == work.id)) {
      throw const FormatException('Identificador conflitante.');
    }
    final entry = MediaEntry(
      id: work.id,
      title: work.title,
      kind: work.kind,
      synopsis: work.synopsis,
      poster: work.poster,
      source: work.source,
      sourceUrl: work.sourceUrl,
      externalIds: List.of(work.externalIds),
      releaseYear: work.releaseYear,
      runtimeMinutes: work.runtimeMinutes,
      externalRating: work.externalRating,
      total: work.total,
      genres: List.of(work.genres),
      platforms: List.of(work.platforms),
    );
    entries.add(entry);
    ids.add(entry.id);
  }
  final existing = collections.where((c) => c.id == collectionId).toList();
  final title = newTitle?.trim();
  if (existing.length > 1 ||
      (existing.isEmpty &&
          (title == null || title.isEmpty || title.length > 120)) ||
      (existing.isNotEmpty && newTitle != null)) {
    throw const FormatException('Coleção inválida ou alterada.');
  }
  final next = [
    for (final c in collections)
      if (c.id == collectionId)
        MediaCollection(
          id: c.id,
          title: c.title,
          cover: c.cover,
          franchise: c.franchise,
          recommended: c.recommended,
          ids: [...c.ids, ...ids],
        )
      else
        c,
    if (existing.isEmpty)
      MediaCollection(id: collectionId, title: title!, ids: ids),
  ];
  return ArtistCollectionPlan(entries, next, entries.length - library.length);
}

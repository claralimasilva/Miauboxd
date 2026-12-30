import 'library.dart';
import 'mal_catalog_api.dart' show isTenraiSource;

final _catalogId = RegExp(r'^(anilist|mal|kitsu):manga:([1-9][0-9]{0,9})$');
final _linkId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Only an exact catalog identity is eligible for automatic lookup. Do not
/// infer an identity from a title, custom source URL, or a conflicting ID.
String? missingMiauyomiCoverIdentity(MediaEntry entry) {
  if (entry.kind != MediaKind.book ||
      entry.isFanfic ||
      entry.incarnationId == null ||
      entry.poster.trim().isNotEmpty) {
    return null;
  }
  final byProvider = <String, Set<String>>{};
  for (final value in {entry.id, ...entry.externalIds}) {
    final match = _catalogId.firstMatch(value);
    if (match == null &&
        RegExp(r'^(anilist|mal|kitsu):manga:').hasMatch(value)) {
      return null;
    }
    if (match != null) {
      byProvider.putIfAbsent(match.group(1)!, () => <String>{}).add(value);
    }
  }
  if (byProvider.values.any((ids) => ids.length != 1)) return null;
  for (final provider in ['anilist', 'mal', 'kitsu']) {
    final ids = byProvider[provider];
    if (ids != null) return ids.single;
  }
  return null;
}

class VerifiedMiauyomiPoster {
  const VerifiedMiauyomiPoster._(this.catalogId, this.url);

  final String catalogId;
  final String url;
}

/// Use the existing exact-ID catalog details method. The query carries only
/// the public ID (the placeholder title is never sent upstream). The same
/// provider CDN constraints as the new native-add cover are applied locally.
Future<VerifiedMiauyomiPoster?> lookupMissingMiauyomiCover(
  MediaEntry entry, {
  required Future<MediaEntry> Function(MediaEntry) details,
  required bool Function() current,
}) async {
  final id = missingMiauyomiCoverIdentity(entry);
  if (id == null || !current()) return null;
  final request = MediaEntry(
    id: id,
    title: 'Quadrinho',
    kind: MediaKind.book,
  );
  final fetched = await details(request);
  if (!current() ||
      fetched.kind != MediaKind.book ||
      fetched.isFanfic ||
      !fetched.externalIds.contains(id) ||
      !sameCatalogWork(entry, fetched)) {
    return null;
  }
  final raw = fetched.poster;
  if (raw.isEmpty || raw.length > 512) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.toString() != raw) {
    return null;
  }
  final identities = {
    for (final value in fetched.externalIds)
      if (_catalogId.hasMatch(value)) value,
  };
  for (final provider in ['anilist', 'mal', 'kitsu']) {
    if (identities.where((id) => id.startsWith('$provider:manga:')).length > 1) {
      return null;
    }
  }
  bool hasOneProviderId(String provider, String number) {
    final values = identities
        .where((value) => value.startsWith('$provider:manga:'))
        .toList();
    return values.length == 1 && values.single == '$provider:manga:$number';
  }

  var valid = false;
  if (fetched.source == 'AniList' && uri.host == 's4.anilist.co') {
    final match = RegExp(
      r'^/file/anilistcdn/media/manga/cover/(?:large|medium|extraLarge)/(?:b|bx|n|nx)?([1-9][0-9]{0,9})(?:-[A-Za-z0-9_-]{1,128})?\.(?:jpg|jpeg|png|webp)$',
    ).firstMatch(uri.path);
    valid = match != null && hasOneProviderId('anilist', match.group(1)!);
  } else if (isTenraiSource(fetched.source) &&
      uri.host == 'cdn.myanimelist.net' &&
      id.startsWith('mal:manga:')) {
    valid = RegExp(
      r'^/images/manga/[1-9][0-9]{0,9}/[1-9][0-9]{0,9}\.(?:jpg|jpeg|png|webp)$',
    ).hasMatch(uri.path);
  } else if (fetched.source == 'Kitsu' &&
      (uri.host == 'media.kitsu.app' || uri.host == 'media.kitsu.io')) {
    final match = RegExp(
      r'^/manga/(?:poster_images/)?([1-9][0-9]{0,9})/(?:large|medium)\.(?:jpg|jpeg|png|webp)$',
    ).firstMatch(uri.path);
    valid = match != null && hasOneProviderId('kitsu', match.group(1)!);
  }
  return valid ? VerifiedMiauyomiPoster._(id, raw) : null;
}

enum MiauyomiCoverRepairResult { saved, cancelled, unavailable, stale, failed }

/// No mutation unless the same local record/account/edition remains current,
/// the active link has been rechecked, the gallery has proven no cover and
/// the user approves the exact preview. The caller must commit with its
/// existing full-record CAS; this flow never changes status or monitoring.
Future<MiauyomiCoverRepairResult> repairMissingMiauyomiCover({
  required MediaEntry entry,
  required bool Function() current,
  required Future<String?> Function() activeLink,
  required Future<bool?> Function() galleryPresence,
  required Future<VerifiedMiauyomiPoster?> Function() lookup,
  required Future<bool> Function(VerifiedMiauyomiPoster) confirm,
  required Future<bool> Function(MediaEntry previous, MediaEntry next) save,
  void Function(MediaEntry next)? onSavedCurrent,
}) async {
  final id = missingMiauyomiCoverIdentity(entry);
  if (id == null) return MiauyomiCoverRepairResult.unavailable;
  if (!current()) return MiauyomiCoverRepairResult.stale;
  var committed = false;
  try {
    final link = await activeLink();
    if (!current()) return MiauyomiCoverRepairResult.stale;
    if (link == null || !_linkId.hasMatch(link)) {
      return MiauyomiCoverRepairResult.unavailable;
    }
    final hasGallery = await galleryPresence();
    if (!current()) return MiauyomiCoverRepairResult.stale;
    if (hasGallery != false) return MiauyomiCoverRepairResult.unavailable;
    final poster = await lookup();
    if (!current()) return MiauyomiCoverRepairResult.stale;
    if (poster == null || poster.catalogId != id) {
      return MiauyomiCoverRepairResult.unavailable;
    }
    final approved = await confirm(poster);
    if (!current()) return MiauyomiCoverRepairResult.stale;
    if (!approved) return MiauyomiCoverRepairResult.cancelled;
    final afterGallery = await galleryPresence();
    if (!current()) return MiauyomiCoverRepairResult.stale;
    if (afterGallery != false) return MiauyomiCoverRepairResult.unavailable;
    final afterLink = await activeLink();
    if (!current() || afterLink != link) {
      return MiauyomiCoverRepairResult.stale;
    }
    final next = MediaEntry.fromJson({
      ...entry.toJson(),
      'poster': poster.url,
    });
    committed = await save(entry, next);
    if (!committed) return MiauyomiCoverRepairResult.failed;
    // A confirmed save can rebuild the parent or close the original panel.
    // Do not overwrite the new presentation or report a false failure.
    if (current()) onSavedCurrent?.call(next);
    return MiauyomiCoverRepairResult.saved;
  } catch (_) {
    if (committed) return MiauyomiCoverRepairResult.saved;
    return current()
        ? MiauyomiCoverRepairResult.unavailable
        : MiauyomiCoverRepairResult.stale;
  }
}

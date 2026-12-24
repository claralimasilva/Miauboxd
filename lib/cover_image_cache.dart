import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Resolves deduplicated cache keys and authorized on-demand HD cover URLs
/// without changing the canonical `poster` URL persisted in user libraries
/// or backups (preserving compatibility with older APKs).
class CoverImageUrls {
  CoverImageUrls._();

  static final _tmdbSize = RegExp(
    r'^(/t/p/)(?:w92|w154|w185|w300|w342|w500)(/[^?#]+)$',
  );
  static final _openLibrarySize = RegExp(
    r'^(/b/(?:id|isbn)/[A-Za-z0-9_-]+)-(?:S|M)(\.jpg)$',
  );
  static final _mangaDexThumb = RegExp(
    r'^(/covers/[a-f0-9-]{36}/[a-f0-9-]{36}\.(?:jpg|jpeg|png|webp))\.256\.jpg$',
    caseSensitive: false,
  );
  static final _igdbSize = RegExp(
    r'^(/igdb/image/upload/)(?:t_thumb|t_cover_small|t_cover_big)(/[^?#]+)$',
  );
  static final _aniListSize = RegExp(
    r'^(/file/anilistcdn/media/(?:anime|manga)/cover/)(?:small|medium)(/[^?#]+)$',
  );
  static final _appleStoreSize = RegExp(
    r'^(.*)/(\d{2,4})x(\d{2,4})bb(\.(?:jpg|jpeg|png|webp))$',
    caseSensitive: false,
  );
  static final _appleHost = RegExp(r'^is[1-5]-ssl\.mzstatic\.com$');

  /// Returns an official higher-resolution CDN variant only for providers
  /// whose public CDN permits direct size presets, or `null` when the source
  /// has no distinct authorized HD variant (so no extra request is issued).
  static String? hdVariant(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    final host = uri.host.toLowerCase();
    final path = uri.path;

    if (host == 'image.tmdb.org') {
      final m = _tmdbSize.firstMatch(path);
      if (m != null) {
        return uri.replace(path: '${m.group(1)}w780${m.group(2)}').toString();
      }
      return null;
    }

    if (host == 'covers.openlibrary.org') {
      final m = _openLibrarySize.firstMatch(path);
      if (m != null) {
        return uri.replace(path: '${m.group(1)}-L${m.group(2)}').toString();
      }
      return null;
    }

    if (host == 'uploads.mangadex.org') {
      final m = _mangaDexThumb.firstMatch(path);
      if (m != null) {
        return uri.replace(path: '${m.group(1)}.512.jpg').toString();
      }
      return null;
    }

    if (host == 'images.igdb.com') {
      final m = _igdbSize.firstMatch(path);
      if (m != null) {
        return uri
            .replace(path: '${m.group(1)}t_cover_big_2x${m.group(2)}')
            .toString();
      }
      return null;
    }

    if (host == 's4.anilist.co') {
      final m = _aniListSize.firstMatch(path);
      if (m != null) {
        return uri.replace(path: '${m.group(1)}large${m.group(2)}').toString();
      }
      return null;
    }

    if (_appleHost.hasMatch(host)) {
      final m = _appleStoreSize.firstMatch(path);
      if (m != null) {
        final w = int.tryParse(m.group(2)!) ?? 0;
        final h = int.tryParse(m.group(3)!) ?? 0;
        if (w > 0 && h > 0 && w < 600 && h < 600) {
          return uri
              .replace(path: '${m.group(1)}/600x600bb${m.group(4)}')
              .toString();
        }
      }
      return null;
    }

    return null;
  }

  /// Stable deduplicated cache key so identical covers across library, diary,
  /// discover, and social screens share one cached file.
  static String cacheKey(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return trimmed;
    }
    final filtered = <String, List<String>>{};
    final keys = uri.queryParametersAll.keys.toList()..sort();
    for (final key in keys) {
      final lower = key.toLowerCase();
      if (lower.startsWith('utm_') || lower == 'fbclid' || lower == 'gclid') {
        continue;
      }
      filtered[key] = uri.queryParametersAll[key]!;
    }
    final host = uri.host.toLowerCase();
    final canonicalHost =
        host == 'gutenberg.org' && uri.path.startsWith('/cache/epub/')
        ? 'www.gutenberg.org'
        : host;
    final normalized = uri
        .replace(
          scheme: 'https',
          host: canonicalHost,
          queryParameters: filtered,
          fragment: '',
        )
        .toString()
        .replaceFirst(RegExp(r'#$'), '');
    return filtered.isEmpty
        ? normalized.replaceFirst(RegExp(r'\?$'), '')
        : normalized;
  }
}

/// Separate disposable disk caches for lightweight cover thumbnails and
/// on-demand HD covers. Never touches `miauboxd.db` or user data.
class CoverImageCache {
  CoverImageCache._();

  static const thumbnailCacheKey = 'miauboxd_cover_thumbs_v1';
  static const hdCacheKey = 'miauboxd_cover_hd_v1';

  static const maxThumbnailObjects = 600;
  static const thumbnailStalePeriod = Duration(days: 30);

  static const maxHdObjects = 100;
  static const hdStalePeriod = Duration(days: 7);

  static const maxUnavailableObjects = 2000;
  static const unavailableStalePeriod = Duration(hours: 6);

  static BaseCacheManager? _thumbnails;
  static BaseCacheManager? _hd;
  static final _unavailableUntil = <String, DateTime>{};

  @visibleForTesting
  static set thumbnailsOverride(BaseCacheManager? manager) =>
      _thumbnails = manager;

  static BaseCacheManager? get thumbnails {
    if (kIsWeb) return null;
    return _thumbnails ??= CacheManager(
      Config(
        thumbnailCacheKey,
        stalePeriod: thumbnailStalePeriod,
        maxNrOfCacheObjects: maxThumbnailObjects,
      ),
    );
  }

  static BaseCacheManager? get hd {
    if (kIsWeb) return null;
    return _hd ??= CacheManager(
      Config(
        hdCacheKey,
        stalePeriod: hdStalePeriod,
        maxNrOfCacheObjects: maxHdObjects,
      ),
    );
  }

  static bool isNotFoundError(Object error) =>
      (error is HttpExceptionWithStatus &&
          (error.statusCode == 404 || error.statusCode == 410)) ||
      (error is NetworkImageLoadException &&
          (error.statusCode == 404 || error.statusCode == 410));

  static bool isUnavailable(String cacheKey, {DateTime? now}) {
    final until = _unavailableUntil[cacheKey];
    if (until == null) return false;
    final current = now ?? DateTime.now();
    if (!current.isBefore(until)) {
      _unavailableUntil.remove(cacheKey);
      return false;
    }
    _unavailableUntil.remove(cacheKey);
    _unavailableUntil[cacheKey] = until;
    return true;
  }

  static void rememberUnavailable(
    String cacheKey,
    Object error, {
    DateTime? now,
  }) {
    if (cacheKey.isEmpty || !isNotFoundError(error)) return;
    _unavailableUntil.remove(cacheKey);
    while (_unavailableUntil.length >= maxUnavailableObjects) {
      _unavailableUntil.remove(_unavailableUntil.keys.first);
    }
    _unavailableUntil[cacheKey] = (now ?? DateTime.now()).add(
      unavailableStalePeriod,
    );
  }

  static void _clearMemory() {
    _unavailableUntil.clear();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  @visibleForTesting
  static void clearMemoryForTesting() => _clearMemory();

  static Future<void> clearAll() async {
    _clearMemory();
    if (kIsWeb) return;
    for (final manager in [thumbnails, hd]) {
      try {
        await manager?.emptyCache();
      } catch (_) {
        // Cache cleanup is best-effort and never blocks the app.
      }
    }
  }
}

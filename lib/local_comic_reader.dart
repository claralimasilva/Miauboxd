// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderImage, RenderBox;

import 'package:flutter/material.dart';

import 'miau_spacing.dart';

/// Reading layout mode for the local comic chapter reader.
enum ComicReadingMode {
  /// One page fitted to the real viewport with horizontal swipe navigation
  /// and no accidental vertical scrolling.
  paged,

  /// Continuous vertical scroll with aspect ratio preserved across pages.
  verticalScroll,
}

/// Metadata describing an already-validated comic page entry.
class ComicPageDescriptor {
  const ComicPageDescriptor({
    required this.index,
    this.label,
    required this.width,
    required this.height,
    this.mimeType,
  });

  /// Zero-based page position within the chapter.
  final int index;

  /// Optional display label for the page (e.g. file name or page title).
  final String? label;

  /// Validated original raster dimensions, independently rechecked at decode.
  final int width;
  final int height;
  double get aspectRatio => width / height;

  /// Optional MIME type reported by the validated page source.
  final String? mimeType;
}

/// Injectable source of an already-validated sequence of comic image pages.
///
/// Implementations supply decoded-ready image bytes on demand. This interface
/// intentionally does not open ZIP/CBZ archives or talk to remote storage.
typedef ComicChapterIdentity = ({
  String ownerScope,
  String workId,
  String editionId,
  String chapterId,
  String attachmentToken,
});

abstract interface class ComicChapterPageSource {
  /// Fully scoped immutable identity; reattaching a different archive must
  /// supply a new attachment token. Do not use a display label or file name.
  ComicChapterIdentity get identity;
  String get title;
  int get pageCount;

  ComicPageDescriptor descriptorAt(int index);

  /// Loads image bytes for [index] on demand.
  Future<Uint8List> loadPage(int index);
}

/// Local reading position marker for a comic chapter.
class ComicReadingMarker {
  const ComicReadingMarker({
    required this.identity,
    required this.pageIndex,
    required this.mode,
    required this.updatedAt,
    this.pageFraction = 0,
  });

  final ComicChapterIdentity identity;
  final int pageIndex;
  final ComicReadingMode mode;
  final DateTime updatedAt;
  final double pageFraction;

  ComicReadingMarker copyWith({
    int? pageIndex,
    ComicReadingMode? mode,
    DateTime? updatedAt,
    double? pageFraction,
  }) => ComicReadingMarker(
    identity: identity,
    pageIndex: pageIndex ?? this.pageIndex,
    mode: mode ?? this.mode,
    updatedAt: updatedAt ?? this.updatedAt,
    pageFraction: pageFraction ?? this.pageFraction,
  );
}

/// Injectable persistence store for local reading markers.
abstract interface class ComicReadingMarkerStore {
  /// Fence previous readers of this immutable attachment. The eventual
  /// durable adapter must enforce the lease at commit, not just before I/O.
  Object begin(ComicChapterIdentity identity);
  bool isCurrent(ComicChapterIdentity identity, Object lease);
  Future<ComicReadingMarker?> load(ComicChapterIdentity identity, Object lease);
  Future<void> save(ComicReadingMarker marker, Object lease);
}

/// In-memory marker store suitable for local previews and tests.
class InMemoryComicReadingMarkerStore implements ComicReadingMarkerStore {
  final Map<ComicChapterIdentity, ComicReadingMarker> _markers = {};
  final Map<ComicChapterIdentity, Object> _leases = {};

  @override
  Object begin(ComicChapterIdentity identity) {
    final lease = Object();
    _leases[identity] = lease;
    return lease;
  }

  @override
  bool isCurrent(ComicChapterIdentity identity, Object lease) =>
      identical(_leases[identity], lease);

  @override
  Future<ComicReadingMarker?> load(
    ComicChapterIdentity identity,
    Object lease,
  ) async => identical(_leases[identity], lease) ? _markers[identity] : null;

  @override
  Future<void> save(ComicReadingMarker marker, Object lease) async {
    if (identical(_leases[marker.identity], lease)) {
      _markers[marker.identity] = marker;
    }
  }

  ComicReadingMarker? peek(ComicChapterIdentity identity) => _markers[identity];
}

/// Error details for a page that failed validation, loading, or decoding.
class ComicPageError {
  const ComicPageError({required this.pageIndex, required this.message});

  final int pageIndex;
  final String message;
}

/// Returns true if [bytes] begins with a supported raster image signature.
bool hasSupportedComicImageHeader(Uint8List bytes) {
  if (bytes.length < 4) return false;
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return true;
  }
  // JPEG: FF D8 FF
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
    return true;
  }
  // WebP: RIFF....WEBP
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return true;
  }
  return false;
}

/// Visual crop only: all pixels in a side column must be opaque, neutral and
/// near-white. No sampling, background averaging, or vertical cropping.
typedef ComicSideMargins = ({int left, int right});

ComicSideMargins? detectComicSideMargins(
  Uint8List rgba,
  int width,
  int height,
) {
  final scan = _ComicMarginScan(rgba, width, height);
  while (!scan.step()) {}
  return scan.result;
}

/// Scans every pixel in a column, with at most one column per step. The
/// asynchronous reader yields after a bounded number of pixels, while this
/// state machine is shared by the synchronous synthetic detector tests.
class _ComicMarginScan {
  _ComicMarginScan(this.rgba, this.width, this.height) {
    // Avoid guessing on landscape spreads, thumbnails or oversized rasters.
    done =
        width < 64 ||
        height <= width ||
        width > ComicPageMemoryCache.maxSourceDimension ||
        height > ComicPageMemoryCache.maxSourceDimension ||
        width * height > ComicPageMemoryCache.maxDecodePixels ||
        rgba.length != width * height * 4;
  }

  final Uint8List rgba;
  final int width;
  final int height;
  late bool done;
  var _left = 0;
  var _right = 0;
  var _scanRight = false;
  ComicSideMargins? result;

  bool _blankColumn(int x, int edge) {
    final reference = edge * 4;
    for (var y = 0; y < height; y++) {
      final i = (y * width + x) * 4;
      final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
      if (rgba[i + 3] != 255 ||
          math.min(r, math.min(g, b)) < 250 ||
          math.max(r, math.max(g, b)) - math.min(r, math.min(g, b)) > 2 ||
          (r - rgba[reference]).abs() > 1 ||
          (g - rgba[reference + 1]).abs() > 1 ||
          (b - rgba[reference + 2]).abs() > 1) {
        return false;
      }
    }
    return true;
  }

  bool step() {
    if (done) return true;
    final limit = width ~/ 4;
    if (!_scanRight) {
      if (_blankColumn(_left, 0)) {
        // No inner boundary within the conservative cap: no crop.
        if (++_left == limit) done = true;
      } else {
        _scanRight = true;
      }
      return done;
    }
    if (_blankColumn(width - _right - 1, width - 1)) {
      if (++_right == limit) done = true;
      return done;
    }
    final guard = math.max(4, width ~/ 100);
    final minimum = math.max(8, width ~/ 50);
    final left = _left < minimum ? 0 : math.max(0, _left - guard);
    final right = _right < minimum ? 0 : math.max(0, _right - guard);
    result = left == 0 && right == 0 ? null : (left: left, right: right);
    return done = true;
  }
}

class _CachedComicPage {
  _CachedComicPage({required this.bytes, required this.image});

  final Uint8List bytes;
  final ui.Image image;
  int get decodedBytes => image.width * image.height * 4;
  ComicSideMargins? margins;
  bool marginsChecked = false;
  int? marginFailureEnableEpoch;
}

/// One decoder worker, an active-window queue and explicit encoded/decoded
/// budgets. RawImage only clones the live handle into its render object;
/// decoded images never enter Flutter's global ImageCache.
class ComicPageMemoryCache extends ChangeNotifier {
  ComicPageMemoryCache({
    required this.source,
    this.maxCachedPages = 5,
    this.prefetchRadius = 1,
    this.maxCachedBytes = 24 * 1024 * 1024,
    this.maxDecodedBytes = 48 * 1024 * 1024,
    this.onEvict,
  }) {
    if (maxCachedPages < 1 ||
        maxCachedPages > 5 ||
        prefetchRadius < 0 ||
        prefetchRadius > 2 ||
        maxCachedBytes < 1 ||
        maxCachedBytes > 24 * 1024 * 1024 ||
        maxDecodedBytes < 4 ||
        maxDecodedBytes > 48 * 1024 * 1024 ||
        source.pageCount < 0 ||
        source.pageCount > 250) {
      throw ArgumentError('Limites de leitura inválidos.');
    }
    _identity = source.identity;
    if ([
      _identity.ownerScope,
      _identity.workId,
      _identity.editionId,
      _identity.chapterId,
      _identity.attachmentToken,
    ].any((part) => part.isEmpty || part.length > 256)) {
      throw ArgumentError('Identidade de capítulo inválida.');
    }
    descriptors = List.unmodifiable(
      List.generate(source.pageCount, (index) {
        final d = source.descriptorAt(index);
        if (d.index != index ||
            d.width <= 0 ||
            d.height <= 0 ||
            d.width > maxSourceDimension ||
            d.height > maxSourceDimension ||
            d.width * d.height > maxSourcePixels) {
          throw ArgumentError('Dimensões declaradas inválidas.');
        }
        return d;
      }),
    );
  }

  static const maxEncodedPageBytes = 12 * 1024 * 1024;
  static const maxSourcePixels = 16000000;
  static const maxSourceDimension = 16384;
  static const maxDecodePixels = 4000000;

  final ComicChapterPageSource source;
  late final List<ComicPageDescriptor> descriptors;
  late final ComicChapterIdentity _identity;
  final int maxCachedPages;
  final int prefetchRadius;
  final int maxCachedBytes;
  final int maxDecodedBytes;
  final void Function(int pageIndex, Uint8List bytes)? onEvict;

  final Map<int, _CachedComicPage> _entries = {};
  final Map<int, Completer<void>> _pending = {};
  final Map<int, ComicPageError> _errors = {};
  int _totalBytes = 0;
  int _totalDecodedBytes = 0;
  int _activeCenter = 0;
  int? _running;
  bool _trimMargins = false;
  bool _scanningMargins = false;
  int _marginGeneration = 0;
  int _trimEnableEpoch = 0;
  bool _disposed = false;
  bool _revoked = false;

  bool _wanted(int index) =>
      !_disposed &&
      !_revoked &&
      source.identity == _identity &&
      source.pageCount == descriptors.length &&
      (index - _activeCenter).abs() <= prefetchRadius;

  List<int> get cachedIndices => List.unmodifiable(_entries.keys);
  int get cachedByteCount => _totalBytes;
  int get cachedDecodedByteCount => _totalDecodedBytes;
  int get pendingCount => _pending.length;
  Set<int> get failedIndices => Set.unmodifiable(_errors.keys);
  bool get hasAnyFailure => _errors.isNotEmpty;
  bool isLoading(int index) => _pending.containsKey(index);
  Uint8List? bytesFor(int index) => _entries[index]?.bytes;
  ui.Image? imageFor(int index) => _entries[index]?.image;
  ComicPageError? errorFor(int index) => _errors[index];
  ComicSideMargins? marginsFor(int index) =>
      _trimMargins ? _entries[index]?.margins : null;

  void setTrimMargins(bool enabled) {
    if (_disposed || _revoked || _trimMargins == enabled) return;
    _trimMargins = enabled;
    _marginGeneration++;
    if (enabled) _trimEnableEpoch++;
    _safeNotify();
    if (enabled) _work();
  }

  void focusOn(int centerIndex) {
    if (_disposed || source.pageCount <= 0) return;
    final nextCenter = centerIndex.clamp(0, source.pageCount - 1);
    if (nextCenter != _activeCenter) _marginGeneration++;
    _activeCenter = nextCenter;
    for (final key in _entries.keys.toList()) {
      if (!_wanted(key)) _removeEntry(key);
    }
    for (final key in _pending.keys.toList()) {
      if (key != _running && !_wanted(key)) {
        _pending.remove(key)?.complete();
      }
    }
    unawaited(ensureLoaded(_activeCenter));
    for (var delta = 1; delta <= prefetchRadius; delta++) {
      final next = _activeCenter + delta;
      if (next < source.pageCount) unawaited(ensureLoaded(next));
      final prev = _activeCenter - delta;
      if (prev >= 0) unawaited(ensureLoaded(prev));
    }
    _safeNotify();
    _work();
  }

  Future<void> ensureLoaded(int index, {bool forceRetry = false}) async {
    if (_disposed) return;
    if (index < 0 || index >= source.pageCount) {
      _setError(index, 'Índice de página inválido (${index + 1}).');
      return;
    }
    if (!_wanted(index)) return;
    if (!forceRetry &&
        (_entries.containsKey(index) || _errors.containsKey(index))) {
      return;
    }
    final existing = _pending[index];
    if (existing != null) return existing.future;
    if (forceRetry) _errors.remove(index);
    final request = Completer<void>();
    _pending[index] = request;
    _safeNotify();
    _work();
    return request.future;
  }

  void _work() {
    if (_disposed || _revoked || _running != null) return;
    if (_pending.isEmpty) {
      _scanCurrentMargins();
      return;
    }
    final next = _pending.keys.reduce(
      (a, b) => (a - _activeCenter).abs() <= (b - _activeCenter).abs() ? a : b,
    );
    final request = _pending[next]!;
    _running = next;
    unawaited(
      _loadInternal(next).whenComplete(() {
        if (identical(_pending[next], request)) _pending.remove(next);
        if (!request.isCompleted) request.complete();
        _running = null;
        _safeNotify();
        _work();
      }),
    );
  }

  void _scanCurrentMargins() {
    if (!_trimMargins || _disposed || _revoked || _scanningMargins) return;
    // Never scan speculative pages. Decode requests retain their own worker
    // and may run as soon as navigation changes, even as readback drains.
    final index = _activeCenter;
    final entry = _entries[index];
    if (entry == null ||
        !_wanted(index) ||
        entry.marginsChecked ||
        entry.marginFailureEnableEpoch == _trimEnableEpoch) {
      return;
    }
    final image = entry.image;
    final declared = descriptors[index];
    // Downscaled rasters can hide fine edge text; verified no crop.
    if (image.width != declared.width ||
        image.height != declared.height ||
        image.height <= image.width ||
        image.width < 64) {
      entry.marginsChecked = true;
      return;
    }
    final generation = _marginGeneration;
    bool current() =>
        _trimMargins &&
        generation == _marginGeneration &&
        index == _activeCenter &&
        _wanted(index) &&
        identical(_entries[index], entry);

    _scanningMargins = true;
    unawaited(() async {
      try {
        // One bounded scratch RGBA buffer (<=16 MB), no extra raster.
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (!current()) return;
        if (data == null) {
          entry.marginFailureEnableEpoch = _trimEnableEpoch;
          return;
        }
        final scan = _ComicMarginScan(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          image.width,
          image.height,
        );
        // Each slice tests no more than 8192 pixels (or one column, with
        // decoded dimensions <=4096). Yield to frames, gestures and decoding.
        final columnsPerSlice = math.max(1, 8192 ~/ image.height);
        while (!scan.done) {
          if (!current()) return;
          for (var i = 0; i < columnsPerSlice && !scan.done; i++) {
            scan.step();
          }
          if (!scan.done) await Future<void>.delayed(Duration.zero);
        }
        if (!current()) return;
        entry.margins = scan.result;
        entry.marginsChecked = true;
      } catch (_) {
        // Cancellation is not a checked result. A real failure is not retried
        // repeatedly while enabled; explicitly toggling on permits one retry.
        if (current()) entry.marginFailureEnableEpoch = _trimEnableEpoch;
      } finally {
        _scanningMargins = false;
        _safeNotify();
        _work();
      }
    }());
  }

  Future<void> _loadInternal(int index) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      final sourceBytes = await source.loadPage(index);
      // A late result and its error cannot change another active window.
      if (!_wanted(index)) return;
      if (sourceBytes.isEmpty) {
        throw const FormatException('A página está vazia ou inválida.');
      }
      if (sourceBytes.lengthInBytes > maxEncodedPageBytes ||
          sourceBytes.lengthInBytes > maxCachedBytes) {
        throw const FormatException('A página excede o limite de memória.');
      }
      if (!hasSupportedComicImageHeader(sourceBytes)) {
        throw const FormatException('A página não contém uma imagem válida.');
      }
      final bytes = Uint8List.fromList(sourceBytes).asUnmodifiableView();
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      if (!_wanted(index)) return;
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (!_wanted(index)) return;
      final width = descriptor.width, height = descriptor.height;
      final declared = descriptors[index];
      if (declared.width != width || declared.height != height) {
        throw const FormatException('Dimensões divergentes da página.');
      }
      if (width <= 0 ||
          height <= 0 ||
          width > maxSourceDimension ||
          height > maxSourceDimension ||
          width * height > maxSourcePixels) {
        throw const FormatException('Dimensões de imagem acima do limite.');
      }
      final allowedPixels = math.min(maxDecodePixels, maxDecodedBytes ~/ 4);
      final scale = math.min(
        1.0,
        math.min(
          math.sqrt(allowedPixels / (width * height)),
          4096 / math.max(width, height),
        ),
      );
      final targetWidth = math.max(1, (width * scale).floor());
      final targetHeight = math.max(1, (height * scale).floor());
      if (targetWidth * targetHeight > allowedPixels) {
        throw const FormatException('Imagem excede o limite decodificado.');
      }
      if ((targetWidth / targetHeight - width / height).abs() >
          (width / height) * .05) {
        throw const FormatException(
          'Orçamento insuficiente para preservar a proporção.',
        );
      }
      if (!_reserve(
        index,
        bytes.lengthInBytes,
        targetWidth * targetHeight * 4,
      )) {
        return; // Prefetch must never evict the current page to fit.
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      if (!_wanted(index)) return;
      if (codec.frameCount != 1) {
        throw const FormatException('Apenas imagens estáticas são aceitas.');
      }
      image = (await codec.getNextFrame()).image;
      if (!_wanted(index)) return;
      final decodedBytes = image.width * image.height * 4;
      if (decodedBytes > maxDecodedBytes ||
          image.width > targetWidth ||
          image.height > targetHeight) {
        throw const FormatException('Imagem excede o limite decodificado.');
      }
      if (!_reserve(index, bytes.lengthInBytes, decodedBytes)) return;
      _entries[index] = _CachedComicPage(bytes: bytes, image: image);
      _totalBytes += bytes.lengthInBytes;
      _totalDecodedBytes += decodedBytes;
      image = null; // cache owns the accepted handle
      _errors.remove(index);
    } catch (error) {
      if (_wanted(index)) {
        _setError(
          index,
          error is FormatException
              ? error.message
              : 'Não foi possível decodificar a página.',
        );
      }
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  bool _reserve(int incoming, int encoded, int decoded) {
    _removeEntry(incoming);
    while (_entries.length + 1 > maxCachedPages ||
        _totalBytes + encoded > maxCachedBytes ||
        _totalDecodedBytes + decoded > maxDecodedBytes) {
      if (_entries.isEmpty) return false;
      final farthest = _entries.keys.reduce(
        (a, b) =>
            (a - _activeCenter).abs() >= (b - _activeCenter).abs() ? a : b,
      );
      if (farthest == _activeCenter && incoming != _activeCenter) return false;
      _removeEntry(farthest);
    }
    return true;
  }

  void _setError(int index, String message) {
    _errors[index] = ComicPageError(pageIndex: index, message: message);
    _safeNotify();
  }

  void _removeEntry(int index) {
    final removed = _entries.remove(index);
    if (removed == null) return;
    _totalBytes -= removed.bytes.lengthInBytes;
    _totalDecodedBytes -= removed.decodedBytes;
    removed.image.dispose();
    onEvict?.call(index, removed.bytes);
  }

  // Defer notification out of a child initState/render call.
  bool _notificationPending = false;
  void _safeNotify() {
    if (_disposed || _notificationPending) return;
    _notificationPending = true;
    scheduleMicrotask(() {
      _notificationPending = false;
      if (!_disposed) notifyListeners();
    });
  }

  /// Drop the active window immediately and discard any decode in flight.
  void invalidate() {
    _revoked = true;
    for (final key in _entries.keys.toList()) {
      _removeEntry(key);
    }
    for (final request in _pending.values) {
      if (!request.isCompleted) request.complete();
    }
    _pending.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    invalidate();
    super.dispose();
  }
}

/// Standalone local reading screen for a validated sequence of comic pages.
class ComicChapterReadingPage extends StatefulWidget {
  const ComicChapterReadingPage({
    super.key,
    required this.source,
    this.markerStore,
    this.initialMarker,
    this.initialMode = ComicReadingMode.paged,
    this.maxCachedPages = 5,
    this.prefetchRadius = 1,
    this.maxCachedBytes = 24 * 1024 * 1024,
    this.cache,
    this.onMarkerFlushed,
  });

  final ComicChapterPageSource source;
  final ComicReadingMarkerStore? markerStore;
  final ComicReadingMarker? initialMarker;
  final ComicReadingMode initialMode;
  final int maxCachedPages;
  final int prefetchRadius;
  final int maxCachedBytes;

  /// Optional externally owned cache (useful for diagnostics/tests).
  final ComicPageMemoryCache? cache;
  final VoidCallback? onMarkerFlushed;

  @override
  State<ComicChapterReadingPage> createState() =>
      _ComicChapterReadingPageState();
}

class _ComicChapterReadingPageState extends State<ComicChapterReadingPage> {
  static const double _verticalPageGap = 4;

  late final ComicPageMemoryCache _cache;
  late final bool _ownsCache;
  late ComicReadingMode _mode;
  late int _currentPageIndex;
  late final AppLifecycleListener _lifecycle;

  PageController? _pageController;
  ScrollController? _scrollController;

  double _pageFraction = 0;
  Timer? _markerTimer;
  bool _showChrome = true;
  bool _isZoomed = false;
  final _readingPointers = <int>{};

  bool get _pinching => _readingPointers.length >= 2;

  void _trackReadingPointer(int pointer, bool down) {
    final wasPinching = _pinching;
    if (down) {
      _readingPointers.add(pointer);
    } else {
      _readingPointers.remove(pointer);
    }
    if (wasPinching != _pinching && mounted) {
      setState(() {});
      if (!_pinching) _scheduleDisplayProof();
    }
  }

  bool _trimMargins = false;
  bool _completed = false;
  bool _isProgrammaticJump = false;
  int _jumpGeneration = 0;
  Size? _lastViewportSize;
  int _zoomResetToken = 0;
  int _trimResetToken = 0;
  late final ComicChapterIdentity _identity;
  late final ComicChapterPageSource _source;
  late final ComicReadingMarkerStore? _store;
  late final Object? _storeLease;
  bool _sourceChanged = false;
  int _interactionRevision = 0;
  Future<void> _saveChain = Future.value();
  final _displayedPages = <int>{};
  final _imageKeys = <int, GlobalKey>{};
  final _cropKeys = <int, GlobalKey>{};
  bool _displayProofPending = false;
  bool _canFinishAtBuild = false;
  final _viewportKey = GlobalKey();
  ModalRoute<dynamic>? _route;
  bool _restorePending = false;

  bool get _hasCurrentLease =>
      _store == null ||
      (_storeLease != null && _store.isCurrent(_identity, _storeLease));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void initState() {
    super.initState();
    _source = widget.source;
    _identity = _source.identity;
    _store = widget.markerStore;
    _storeLease = _store?.begin(_identity);
    if (widget.cache != null && !identical(widget.cache!.source, _source)) {
      throw ArgumentError('Cache de outro capítulo.');
    }
    _ownsCache = widget.cache == null;
    _cache =
        widget.cache ??
        ComicPageMemoryCache(
          source: widget.source,
          maxCachedPages: widget.maxCachedPages,
          prefetchRadius: widget.prefetchRadius,
          maxCachedBytes: widget.maxCachedBytes,
        );
    _cache.setTrimMargins(false);
    _cache.addListener(_handleCacheChanged);

    final marker = widget.initialMarker?.identity == _identity
        ? widget.initialMarker
        : null;
    _mode = marker?.mode ?? widget.initialMode;
    _currentPageIndex = _clampPageIndex(marker?.pageIndex ?? 0);
    _pageFraction = _validFraction(marker?.pageFraction);

    _initControllersForMode();
    if (widget.source.pageCount > 0) {
      _cache.focusOn(_currentPageIndex);
    }

    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed && mounted) {
          setState(() {});
          _scheduleDisplayProof();
        }
        if (state == AppLifecycleState.paused) unawaited(_persistMarker());
      },
    );

    if (marker == null && _store != null) {
      _restorePending = true;
      unawaited(_restoreMarkerFromStore());
    }
  }

  double _validFraction(double? value) =>
      value != null && value.isFinite ? value.clamp(0.0, 1.0) : 0;

  int _clampPageIndex(int index) {
    final count = widget.source.pageCount;
    if (count <= 0) return 0;
    return index.clamp(0, count - 1);
  }

  void _initControllersForMode() {
    if (_mode == ComicReadingMode.paged) {
      _pageController = PageController(initialPage: _currentPageIndex);
      _scrollController?.dispose();
      _scrollController = null;
    } else {
      _pageController?.dispose();
      _pageController = null;
      _scrollController = ScrollController()
        ..addListener(_handleVerticalScroll);
    }
  }

  Future<void> _restoreMarkerFromStore() async {
    try {
      final revision = _interactionRevision;
      final restored = await _store!.load(_identity, _storeLease!);
      if (!mounted ||
          _sourceChanged ||
          !_hasCurrentLease ||
          revision != _interactionRevision ||
          restored == null ||
          restored.identity != _identity) {
        return;
      }
      final targetPage = _clampPageIndex(restored.pageIndex);
      final targetMode = restored.mode;
      final fraction = _validFraction(restored.pageFraction);
      if (targetPage == _currentPageIndex &&
          targetMode == _mode &&
          fraction == _pageFraction) {
        return;
      }
      setState(() {
        _currentPageIndex = targetPage;
        _pageFraction = fraction;
        if (targetMode != _mode) {
          _mode = targetMode;
          _isZoomed = false;
          _zoomResetToken++;
          _initControllersForMode();
        }
      });
      _cache.focusOn(_currentPageIndex);
      _scheduleJumpToCurrentPage();
    } catch (_) {
      // Failing to load a local test marker must never block reading.
    } finally {
      _restorePending = false;
    }
  }

  @override
  void didUpdateWidget(covariant ComicChapterReadingPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different validated attachment requires a fresh reader route/state.
    // Never render or save the old source under the new widget's identity.
    if (!identical(widget.source, _source) ||
        widget.source.identity != _identity ||
        !identical(widget.cache, oldWidget.cache) ||
        !identical(widget.markerStore, _store)) {
      _sourceChanged = true;
      _interactionRevision++;
    }
  }

  void _handleCacheChanged() {
    if (!mounted || _sourceChanged) return;
    setState(() {});
    _scheduleDisplayProof();
  }

  bool get _canFinish =>
      !_sourceChanged &&
      _hasCurrentLease &&
      _mode == ComicReadingMode.paged &&
      _currentPageIndex == _source.pageCount - 1 &&
      _source.pageCount > 0 &&
      _displayedPages.length == _source.pageCount &&
      !_cache.hasAnyFailure &&
      _pageIsDisplayed(_currentPageIndex);

  bool _pageIsDisplayed(int index) {
    if (_sourceChanged ||
        !_hasCurrentLease ||
        _source.identity != _identity ||
        (_isZoomed || _pinching) ||
        _route?.isCurrent != true ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        _mode != ComicReadingMode.paged ||
        !_pagedPositionReached(index)) {
      return false;
    }
    final image = _cache.imageFor(index);
    final render = _imageKeys[index]?.currentContext?.findRenderObject();
    final viewport = _viewportKey.currentContext?.findRenderObject();
    if (image == null ||
        render is! RenderImage ||
        viewport is! RenderBox ||
        render.image?.isCloneOf(image) != true) {
      return false;
    }
    final margin = _cache.marginsFor(index);
    final crop = _cropKeys[index]?.currentContext?.findRenderObject();
    final bounds = _globalRect(render);
    final visible = _globalRect(viewport);
    if (bounds == null || visible == null) return false;
    if (margin != null) {
      // The render image must still be the verified live cache handle. Only
      // the proven white columns are omitted from the visible raster.
      if (crop is! RenderBox) return false;
      final raster = _globalRect(crop);
      if (raster == null) return false;
      final scale = bounds.height / image.height;
      if (scale <= 0 ||
          (raster.width - (image.width - margin.left - margin.right) * scale)
                  .abs() >
              .5 ||
          (raster.height - bounds.height).abs() > .5 ||
          (raster.left - bounds.left - margin.left * scale).abs() > .5 ||
          (raster.top - bounds.top).abs() > .5) {
        return false;
      }
      return visible.inflate(.5).contains(raster.topLeft) &&
          raster.right <= visible.right + .5 &&
          raster.bottom <= visible.bottom + .5;
    }
    // Verify the whole fitted raster, not merely that a RenderImage was built.
    final fitted = applyBoxFit(
      BoxFit.contain,
      Size(image.width.toDouble(), image.height.toDouble()),
      bounds.size,
    );
    final raster = Alignment.center.inscribe(fitted.destination, bounds);
    return raster.width > 0 &&
        raster.height > 0 &&
        visible.inflate(.5).contains(raster.topLeft) &&
        raster.right <= visible.right + .5 &&
        raster.bottom <= visible.bottom + .5;
  }

  Rect? _globalRect(RenderBox box) {
    if (!box.attached ||
        !box.hasSize ||
        box.size.isEmpty ||
        !box.size.isFinite) {
      return null;
    }
    final topLeft = box.localToGlobal(Offset.zero);
    final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero));
    final rect = Rect.fromPoints(topLeft, bottomRight);
    if ((rect.width - box.size.width).abs() > .5 ||
        (rect.height - box.size.height).abs() > .5) {
      return null;
    }
    return rect.isFinite && !rect.isEmpty ? rect : null;
  }

  bool _pagedPositionReached(int index) {
    final controller = _pageController;
    return !_isProgrammaticJump &&
        controller != null &&
        controller.hasClients &&
        controller.position.hasContentDimensions &&
        !controller.position.isScrollingNotifier.value &&
        ((controller.page ?? -1) - index).abs() <= .01;
  }

  bool _verticalPositionReached() {
    final controller = _scrollController;
    final size = _lastViewportSize;
    if (_isProgrammaticJump ||
        controller == null ||
        !controller.hasClients ||
        !controller.position.hasContentDimensions ||
        size == null ||
        size.isEmpty ||
        !size.isFinite) {
      return false;
    }
    final target =
        _offsetForPage(_currentPageIndex, size.width) +
        _pageFraction * _pageHeight(_currentPageIndex, size.width);
    return (controller.offset - target).abs() <= .5;
  }

  void _scheduleDisplayProof() {
    if (_displayProofPending || _sourceChanged) return;
    _displayProofPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _displayProofPending = false;
      if (!mounted || _sourceChanged) return;
      final displayed =
          _pageIsDisplayed(_currentPageIndex) &&
          _displayedPages.add(_currentPageIndex);
      // Crop changes can replace render geometry for an already proven page.
      // Reconcile the finish button with the new post-layout proof even if
      // the displayed-page set did not change.
      if (displayed || _canFinish != _canFinishAtBuild) {
        setState(() {});
      }
    });
  }

  void _finish() {
    if (!_canFinish || _completed) return;
    setState(() => _completed = true);
    // Local pilot status only. No external completion callback bypasses lease.
  }

  Future<void> _persistMarker() {
    if (_sourceChanged ||
        !_hasCurrentLease ||
        _restorePending ||
        _source.identity != _identity ||
        _source.pageCount <= 0 ||
        (_mode == ComicReadingMode.paged
            ? !_pagedPositionReached(_currentPageIndex)
            : !_verticalPositionReached())) {
      return Future.value();
    }
    final marker = ComicReadingMarker(
      identity: _identity,
      pageIndex: _currentPageIndex,
      pageFraction: _mode == ComicReadingMode.verticalScroll
          ? _pageFraction
          : 0,
      mode: _mode,
      updatedAt: DateTime.now().toUtc(),
    );
    // Serialize writes for this immutable reader scope, preserving order.
    _saveChain = _saveChain.catchError((Object _) {}).then((_) async {
      if (!_sourceChanged &&
          _hasCurrentLease &&
          _store != null &&
          _storeLease != null) {
        await _store.save(marker, _storeLease);
      }
    });
    return _saveChain.catchError((Object _) {});
  }

  void _onPageIndexChanged(int index, {bool persist = true}) {
    final clamped = _clampPageIndex(index);
    if (clamped == _currentPageIndex) return;
    _interactionRevision++;
    setState(() {
      _currentPageIndex = clamped;
      _pageFraction = 0;
      _isZoomed = false;
      _zoomResetToken++;
    });
    _cache.focusOn(clamped);
    _scheduleDisplayProof();
    if (persist) {
      _markerTimer?.cancel();
      _markerTimer = Timer(const Duration(milliseconds: 200), () {
        if (mounted && !_sourceChanged) unawaited(_persistMarker());
      });
    }
  }

  void _toggleTrimMargins() {
    setState(() {
      _trimMargins = !_trimMargins;
      // A change of fitted geometry resets the optional magnification, not
      // the current page, scroll marker or reading progress.
      _isZoomed = false;
      _zoomResetToken++;
      _trimResetToken++;
    });
    _cache.setTrimMargins(_trimMargins);
    _scheduleDisplayProof();
  }

  void _toggleMode() {
    _interactionRevision++;
    final nextMode = _mode == ComicReadingMode.paged
        ? ComicReadingMode.verticalScroll
        : ComicReadingMode.paged;
    setState(() {
      _mode = nextMode;
      _pageFraction = 0;
      _isZoomed = false;
      _zoomResetToken++;
      _initControllersForMode();
    });
    _scheduleJumpToCurrentPage();
  }

  void _goToPage(int index) {
    final target = _clampPageIndex(index);
    if (target == _currentPageIndex && widget.source.pageCount > 0) return;
    _onPageIndexChanged(target);
    _scheduleJumpToCurrentPage();
  }

  void _scheduleJumpToCurrentPage() {
    if (_sourceChanged || _source.pageCount <= 0) return;
    final generation = ++_jumpGeneration;
    final page = _currentPageIndex;
    final fraction = _pageFraction;
    final mode = _mode;
    _isProgrammaticJump = true;

    void attempt(int count) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _sourceChanged || generation != _jumpGeneration) return;
        var aligned = false;
        if (mode == ComicReadingMode.paged) {
          final controller = _pageController;
          if (controller != null && controller.hasClients) {
            controller.jumpToPage(page);
            aligned = ((controller.page ?? -1) - page).abs() <= .01;
          }
        } else {
          final controller = _scrollController;
          final size = _lastViewportSize;
          if (controller != null &&
              controller.hasClients &&
              size != null &&
              controller.position.hasContentDimensions) {
            final target =
                _offsetForPage(page, size.width) +
                fraction * _pageHeight(page, size.width);
            controller.jumpTo(
              target.clamp(0.0, controller.position.maxScrollExtent),
            );
            aligned = (controller.offset - target).abs() <= .01;
          }
        }
        if (!aligned && count < 3) {
          attempt(count + 1);
          WidgetsBinding.instance.ensureVisualUpdate();
          return;
        }
        _isProgrammaticJump = false;
        // A clamped or corrected sliver extent is not the requested marker.
        // Report the actually reached page rather than a fictitious counter.
        if (!aligned && mode == ComicReadingMode.verticalScroll) {
          _handleVerticalScroll();
        }
        setState(() {});
        _scheduleDisplayProof();
        if (aligned) unawaited(_persistMarker());
      });
    }

    attempt(0);
  }

  double _pageHeight(int index, double viewportWidth) =>
      (viewportWidth / _cache.descriptors[index].aspectRatio).clamp(
        1.0,
        16384.0,
      );

  double _offsetForPage(int index, double viewportWidth) {
    var offset = 0.0;
    for (var i = 0; i < index; i++) {
      offset += _pageHeight(i, viewportWidth) + _verticalPageGap;
    }
    return offset;
  }

  void _handleVerticalScroll() {
    if (_isProgrammaticJump ||
        _mode != ComicReadingMode.verticalScroll ||
        _sourceChanged) {
      return;
    }
    final controller = _scrollController;
    final size = _lastViewportSize;
    if (controller == null ||
        !controller.hasClients ||
        size == null ||
        _source.pageCount <= 0) {
      return;
    }
    final offset = controller.offset.clamp(
      0.0,
      controller.position.maxScrollExtent,
    );
    var cursor = 0.0;
    for (var i = 0; i < _source.pageCount; i++) {
      final height = _pageHeight(i, size.width);
      if (offset < cursor + height + _verticalPageGap ||
          i == _source.pageCount - 1) {
        final fraction = ((offset - cursor) / height).clamp(0.0, 1.0);
        _interactionRevision++;
        if (i != _currentPageIndex) _onPageIndexChanged(i, persist: false);
        _pageFraction = fraction;
        _markerTimer?.cancel();
        _markerTimer = Timer(const Duration(milliseconds: 200), () {
          if (mounted && !_sourceChanged) unawaited(_persistMarker());
        });
        return;
      }
      cursor += height + _verticalPageGap;
    }
  }

  void _handleViewportResize(Size size) {
    final previous = _lastViewportSize;
    _lastViewportSize = size;
    if (previous == null) {
      if (_source.pageCount > 0) _scheduleJumpToCurrentPage();
      return;
    }
    if ((previous.width - size.width).abs() < 1 &&
        (previous.height - size.height).abs() < 1) {
      return;
    }
    _scheduleJumpToCurrentPage();
  }

  void _handleTapUp(TapUpDetails details, double width) {
    if (_isZoomed) {
      setState(() => _showChrome = !_showChrome);
      return;
    }
    if (_mode == ComicReadingMode.paged && width > 0) {
      final fraction = details.localPosition.dx / width;
      if (fraction < 0.30) {
        if (_currentPageIndex > 0) {
          _goToPage(_currentPageIndex - 1);
        }
        return;
      }
      if (fraction > 0.70) {
        if (_currentPageIndex < widget.source.pageCount - 1) {
          _goToPage(_currentPageIndex + 1);
        }
        return;
      }
    }
    setState(() => _showChrome = !_showChrome);
  }

  @override
  void dispose() {
    _markerTimer?.cancel();
    final markerFlushed = widget.onMarkerFlushed;
    unawaited(
      _persistMarker()
          .then((_) => _saveChain)
          .catchError((Object _) {})
          .whenComplete(() => markerFlushed?.call()),
    );
    _lifecycle.dispose();
    _pageController?.dispose();
    _scrollController?.removeListener(_handleVerticalScroll);
    _scrollController?.dispose();
    _cache.removeListener(_handleCacheChanged);
    if (_ownsCache) {
      _cache.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pageCount = _source.pageCount;
    if (_sourceChanged || _source.identity != _identity) {
      return const Scaffold(
        body: Center(child: Text('O capítulo mudou. Feche e abra novamente.')),
      );
    }
    _canFinishAtBuild = _canFinish;
    _scheduleDisplayProof();

    return Scaffold(
      backgroundColor: colors.surface,
      body: SafeArea(
        child: Column(
          children: [
            if (_showChrome) _buildTopBar(context),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final viewportSize = constraints.biggest;
                  _handleViewportResize(viewportSize);
                  if (pageCount <= 0) {
                    return _EmptyChapterView(title: _source.title);
                  }
                  return SizedBox.expand(
                    key: _viewportKey,
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (event) =>
                          _trackReadingPointer(event.pointer, true),
                      onPointerUp: (event) =>
                          _trackReadingPointer(event.pointer, false),
                      onPointerCancel: (event) =>
                          _trackReadingPointer(event.pointer, false),
                      child: _mode == ComicReadingMode.paged
                          ? _buildPagedReader(viewportSize)
                          : _buildVerticalReader(viewportSize),
                    ),
                  );
                },
              ),
            ),
            if (_showChrome && pageCount > 0)
              _buildBottomBar(context, pageCount),
          ],
        ),
      ),
    );
  }

  Widget _buildPagedReader(Size viewportSize) {
    final controller = _pageController!;
    return NotificationListener<ScrollEndNotification>(
      onNotification: (notice) {
        if (notice.depth == 0) {
          _scheduleDisplayProof();
          unawaited(_persistMarker());
        }
        return false;
      },
      child: PageView.builder(
        key: const ValueKey('comic-paged-view'),
        controller: controller,
        scrollDirection: Axis.horizontal,
        physics: _isZoomed || _pinching
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: widget.source.pageCount,
        onPageChanged: (index) {
          if (_isProgrammaticJump) return;
          _onPageIndexChanged(index);
        },
        itemBuilder: (context, index) => _ComicZoomablePage(
          key: ValueKey('comic-page-$index-$_zoomResetToken'),
          cache: _cache,
          index: index,
          imageKey: _imageKeys.putIfAbsent(index, GlobalKey.new),
          cropKey: _cropKeys.putIfAbsent(index, GlobalKey.new),
          fit: BoxFit.contain,
          width: viewportSize.width,
          height: viewportSize.height,
          onTapUp: (details) => _handleTapUp(details, viewportSize.width),
          onZoomChanged: (zoomed) {
            if (index == _currentPageIndex && zoomed != _isZoomed) {
              setState(() => _isZoomed = zoomed);
            }
          },
        ),
      ),
    );
  }

  Widget _buildVerticalReader(Size viewportSize) {
    final controller = _scrollController!;
    final endPadding = math.max(
      0.0,
      viewportSize.height -
          _pageHeight(_source.pageCount - 1, viewportSize.width),
    );
    return ListView.builder(
      key: const ValueKey('comic-vertical-view'),
      controller: controller,
      scrollDirection: Axis.vertical,
      padding: EdgeInsets.only(bottom: endPadding),
      itemCount: _source.pageCount,
      itemExtentBuilder: (index, _) =>
          _pageHeight(index, viewportSize.width) + _verticalPageGap,
      physics: _isZoomed || _pinching
          ? const NeverScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: _verticalPageGap),
        child: KeyedSubtree(
          key: ValueKey('comic-vpage-$index'),
          child: _ComicZoomablePage(
            key: ValueKey(_trimResetToken),
            cache: _cache,
            index: index,
            fit: BoxFit.contain,
            width: viewportSize.width,
            height: _pageHeight(index, viewportSize.width),
            onTapUp: (details) => _handleTapUp(details, viewportSize.width),
            onZoomChanged: (zoomed) {
              if (index == _currentPageIndex && zoomed != _isZoomed) {
                setState(() => _isZoomed = zoomed);
              }
            },
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isPaged = _mode == ComicReadingMode.paged;
    return Material(
      color: colors.surfaceContainer.withValues(alpha: 0.94),
      elevation: 1,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Voltar',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(width: MiauSpacing.buttonGap),
              Expanded(
                child: Text(
                  widget.source.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: MiauSpacing.buttonGap),
              IconButton(
                key: const ValueKey('comic-trim-margins-toggle'),
                tooltip: _trimMargins
                    ? 'Mostrar margens originais'
                    : 'Cortar margens laterais',
                isSelected: _trimMargins,
                icon: const Icon(Icons.crop_free_rounded),
                selectedIcon: const Icon(Icons.crop_rounded),
                onPressed: _toggleTrimMargins,
              ),
              const SizedBox(width: MiauSpacing.buttonGap),
              IconButton.filledTonal(
                key: const ValueKey('comic-mode-toggle'),
                tooltip: isPaged
                    ? 'Alternar para rolagem contínua vertical'
                    : 'Alternar para leitura por páginas',
                onPressed: _toggleMode,
                icon: Icon(
                  isPaged ? Icons.view_day_outlined : Icons.menu_book_outlined,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, int pageCount) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final modeLabel = _mode == ComicReadingMode.paged
        ? 'Por páginas'
        : 'Rolagem vertical';
    final hasFailure = _cache.hasAnyFailure;
    final statusText = _completed
        ? 'Capítulo concluído'
        : hasFailure
        ? 'Falha em página'
        : modeLabel;

    return Material(
      color: colors.surfaceContainer.withValues(alpha: 0.94),
      elevation: 2,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Página ${_currentPageIndex + 1} de $pageCount',
                      key: const ValueKey('comic-page-counter'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  const SizedBox(width: MiauSpacing.buttonGap),
                  Flexible(
                    child: Text(
                      statusText,
                      key: const ValueKey('comic-status-label'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: hasFailure
                            ? colors.error
                            : _completed
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  IconButton.outlined(
                    key: const ValueKey('comic-prev-page'),
                    tooltip: 'Página anterior',
                    onPressed: _currentPageIndex > 0
                        ? () => _goToPage(_currentPageIndex - 1)
                        : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  const SizedBox(width: MiauSpacing.buttonGap),
                  Expanded(
                    child: Slider(
                      value: _currentPageIndex.toDouble(),
                      min: 0,
                      max: pageCount > 1 ? (pageCount - 1).toDouble() : 1,
                      divisions: pageCount > 1 ? pageCount - 1 : null,
                      label: '${_currentPageIndex + 1}',
                      onChanged: pageCount > 1
                          ? (value) => _goToPage(value.round())
                          : null,
                    ),
                  ),
                  const SizedBox(width: MiauSpacing.buttonGap),
                  IconButton.outlined(
                    key: const ValueKey('comic-next-page'),
                    tooltip: 'Próxima página',
                    onPressed: _currentPageIndex < pageCount - 1
                        ? () => _goToPage(_currentPageIndex + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              // Reserve the same space throughout paged mode. Revealing the
              // action must not shrink the viewport and invalidate its proof.
              if (_mode == ComicReadingMode.paged)
                SizedBox(
                  height: 56,
                  child: _canFinishAtBuild && !_completed
                      ? FilledButton(
                          key: const ValueKey('comic-finish'),
                          onPressed: _finish,
                          child: const Text('Concluir capítulo'),
                        )
                      : null,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComicZoomablePage extends StatefulWidget {
  const _ComicZoomablePage({
    super.key,
    required this.cache,
    required this.index,
    required this.fit,
    required this.width,
    this.height,
    required this.onTapUp,
    required this.onZoomChanged,
    this.imageKey,
    this.cropKey,
  });

  final ComicPageMemoryCache cache;
  final int index;
  final BoxFit fit;
  final double width;
  final double? height;
  final GestureTapUpCallback onTapUp;
  final ValueChanged<bool> onZoomChanged;
  final GlobalKey? imageKey;
  final GlobalKey? cropKey;

  @override
  State<_ComicZoomablePage> createState() => _ComicZoomablePageState();
}

class _ComicZoomablePageState extends State<_ComicZoomablePage> {
  final TransformationController _transform = TransformationController();
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_handleTransform);
    unawaited(widget.cache.ensureLoaded(widget.index));
  }

  void _handleTransform() {
    final scale = _transform.value.getMaxScaleOnAxis();
    final isZoomed = scale > 1.01;
    if (isZoomed != _zoomed) {
      setState(() => _zoomed = isZoomed);
      widget.onZoomChanged(isZoomed);
    }
  }

  void _toggleDoubleTapZoom() {
    if (_zoomed) {
      _transform.value = Matrix4.identity();
    } else {
      _transform.value = Matrix4.diagonal3Values(2.0, 2.0, 1.0);
    }
  }

  @override
  void dispose() {
    _transform.removeListener(_handleTransform);
    _transform.dispose();
    super.dispose();
  }

  Widget _buildRaster(ui.Image image) {
    final margin = widget.cache.marginsFor(widget.index);
    Widget raw(BoxFit fit) => KeyedSubtree(
      key: widget.imageKey,
      child: RawImage(
        key: ValueKey('comic-image-${widget.index}'),
        image: image,
        fit: fit,
      ),
    );
    if (margin == null) return raw(widget.fit);
    return LayoutBuilder(
      builder: (context, constraints) {
        final sourceWidth = image.width - margin.left - margin.right;
        final fitted = applyBoxFit(
          BoxFit.contain,
          Size(sourceWidth.toDouble(), image.height.toDouble()),
          constraints.biggest,
        ).destination;
        final scale = fitted.width / sourceWidth;
        return Center(
          child: SizedBox(
            key: widget.cropKey,
            width: fitted.width,
            height: fitted.height,
            child: ClipRect(
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: -margin.left * scale,
                    top: 0,
                    width: image.width * scale,
                    height: fitted.height,
                    child: raw(BoxFit.fill),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.cache.errorFor(widget.index);
    final image = widget.cache.imageFor(widget.index);
    final isLoading = widget.cache.isLoading(widget.index);

    Widget content;
    if (error != null) {
      content = _ComicPageErrorCard(
        pageNumber: widget.index + 1,
        message: error.message,
        onRetry: () => unawaited(
          widget.cache.ensureLoaded(widget.index, forceRetry: true),
        ),
      );
    } else if (image != null) {
      content = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: widget.onTapUp,
        onDoubleTap: _toggleDoubleTapZoom,
        child: InteractiveViewer(
          key: ValueKey('comic-zoom-${widget.index}'),
          transformationController: _transform,
          minScale: 1.0,
          maxScale: 4.0,
          panEnabled: _zoomed,
          scaleEnabled: true,
          child: SizedBox(
            width: widget.width,
            height: widget.height,
            child: Semantics(
              label: 'Página ${widget.index + 1}',
              image: true,
              child: _buildRaster(image),
            ),
          ),
        ),
      );
    } else {
      content = Center(
        child: isLoading
            ? const CircularProgressIndicator()
            : const Icon(Icons.image_outlined, size: 36),
      );
    }

    if (widget.height != null) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: content,
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(minWidth: widget.width, minHeight: 120),
      child: content,
    );
  }
}

class _ComicPageErrorCard extends StatelessWidget {
  const _ComicPageErrorCard({
    required this.pageNumber,
    required this.message,
    required this.onRetry,
  });

  final int pageNumber;
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.broken_image_outlined,
                    size: 40,
                    color: colors.error,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Página $pageNumber inválida',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: colors.error,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    key: ValueKey('comic-retry-page-$pageNumber'),
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Tentar novamente'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyChapterView extends StatelessWidget {
  const _EmptyChapterView({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.menu_book_outlined,
                    size: 40,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Nenhuma página disponível',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'O capítulo "$title" não possui páginas válidas para leitura.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

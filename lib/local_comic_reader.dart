// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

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
    this.aspectRatio,
    this.mimeType,
  });

  /// Zero-based page position within the chapter.
  final int index;

  /// Optional display label for the page (e.g. file name or page title).
  final String? label;

  /// Optional width / height ratio used to estimate scroll offsets before load.
  final double? aspectRatio;

  /// Optional MIME type reported by the validated page source.
  final String? mimeType;
}

/// Injectable source of an already-validated sequence of comic image pages.
///
/// Implementations supply decoded-ready image bytes on demand. This interface
/// intentionally does not open ZIP/CBZ archives or talk to remote storage.
abstract interface class ComicChapterPageSource {
  String get chapterId;
  String get title;
  int get pageCount;

  ComicPageDescriptor descriptorAt(int index);

  /// Loads image bytes for [index] on demand.
  Future<Uint8List> loadPage(int index);
}

/// Local reading position marker for a comic chapter.
class ComicReadingMarker {
  const ComicReadingMarker({
    required this.chapterId,
    required this.pageIndex,
    required this.mode,
    required this.updatedAt,
  });

  final String chapterId;
  final int pageIndex;
  final ComicReadingMode mode;
  final DateTime updatedAt;

  ComicReadingMarker copyWith({
    int? pageIndex,
    ComicReadingMode? mode,
    DateTime? updatedAt,
  }) => ComicReadingMarker(
    chapterId: chapterId,
    pageIndex: pageIndex ?? this.pageIndex,
    mode: mode ?? this.mode,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// Injectable persistence store for local reading markers.
abstract interface class ComicReadingMarkerStore {
  Future<ComicReadingMarker?> load(String chapterId);
  Future<void> save(ComicReadingMarker marker);
}

/// In-memory marker store suitable for local previews and tests.
class InMemoryComicReadingMarkerStore implements ComicReadingMarkerStore {
  final Map<String, ComicReadingMarker> _markers = {};

  @override
  Future<ComicReadingMarker?> load(String chapterId) async =>
      _markers[chapterId];

  @override
  Future<void> save(ComicReadingMarker marker) async {
    _markers[marker.chapterId] = marker;
  }

  ComicReadingMarker? peek(String chapterId) => _markers[chapterId];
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
  // GIF: GIF87a / GIF89a
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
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
  // BMP: BM
  if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
    return true;
  }
  return false;
}

class _CachedComicPage {
  const _CachedComicPage({required this.bytes, required this.provider});

  final Uint8List bytes;
  final MemoryImage provider;
}

/// Bounded, on-demand memory cache for comic chapter pages.
///
/// Pages are loaded only for the active viewport and its prefetch window.
/// Distant pages are evicted from both the byte map and Flutter's image cache.
class ComicPageMemoryCache extends ChangeNotifier {
  ComicPageMemoryCache({
    required this.source,
    this.maxCachedPages = 5,
    this.prefetchRadius = 1,
    this.maxCachedBytes = 24 * 1024 * 1024,
    this.onEvict,
  }) : assert(maxCachedPages >= 1),
       assert(prefetchRadius >= 0),
       assert(maxCachedBytes >= 1);

  final ComicChapterPageSource source;
  final int maxCachedPages;
  final int prefetchRadius;
  final int maxCachedBytes;
  final void Function(int pageIndex, Uint8List bytes)? onEvict;

  final Map<int, _CachedComicPage> _entries = {};
  final Map<int, Future<void>> _inFlight = {};
  final Map<int, ComicPageError> _errors = {};
  int _totalBytes = 0;
  int _activeCenter = 0;
  bool _disposed = false;

  int get _maxKeepDistance => math.max(prefetchRadius, maxCachedPages ~/ 2);

  /// Indices currently resident in memory.
  List<int> get cachedIndices => List.unmodifiable(_entries.keys);

  /// Total bytes currently held by cached pages.
  int get cachedByteCount => _totalBytes;

  /// Indices that currently have an unresolved load or decode error.
  Set<int> get failedIndices => Set.unmodifiable(_errors.keys);

  /// True when at least one page has failed to load or decode.
  bool get hasAnyFailure => _errors.isNotEmpty;

  bool isLoading(int index) => _inFlight.containsKey(index);

  Uint8List? bytesFor(int index) => _entries[index]?.bytes;

  ImageProvider? imageProviderFor(int index) => _entries[index]?.provider;

  ComicPageError? errorFor(int index) => _errors[index];

  /// Centers the active window at [centerIndex], evicts distant pages, and
  /// triggers on-demand loading for the page and its prefetch neighbors.
  void focusOn(int centerIndex) {
    if (_disposed || source.pageCount <= 0) return;
    _activeCenter = centerIndex.clamp(0, source.pageCount - 1);
    _evictDistantPages();
    unawaited(ensureLoaded(_activeCenter));
    for (var delta = 1; delta <= prefetchRadius; delta++) {
      final next = _activeCenter + delta;
      if (next < source.pageCount) {
        unawaited(ensureLoaded(next));
      }
      final prev = _activeCenter - delta;
      if (prev >= 0) {
        unawaited(ensureLoaded(prev));
      }
    }
  }

  /// Ensures [index] is loaded into memory (or retries if [forceRetry] is true).
  Future<void> ensureLoaded(int index, {bool forceRetry = false}) async {
    if (_disposed) return;
    if (index < 0 || index >= source.pageCount) {
      _setError(
        index,
        ComicPageError(
          pageIndex: index,
          message: 'Índice de página inválido (${index + 1}).',
        ),
      );
      return;
    }

    if (!forceRetry && _entries.containsKey(index)) {
      _touch(index);
      return;
    }
    if (!forceRetry && _errors.containsKey(index)) {
      return;
    }
    if (_inFlight.containsKey(index)) {
      return _inFlight[index]!;
    }
    if (forceRetry) {
      _errors.remove(index);
    }

    final future = _loadInternal(index);
    _inFlight[index] = future;
    _safeNotify();
    try {
      await future;
    } finally {
      _inFlight.remove(index);
      _safeNotify();
    }
  }

  Future<void> _loadInternal(int index) async {
    try {
      final bytes = await source.loadPage(index);
      if (_disposed) return;
      if (bytes.isEmpty) {
        _setError(
          index,
          ComicPageError(
            pageIndex: index,
            message: 'A página ${index + 1} está vazia ou inválida.',
          ),
        );
        return;
      }
      if (!hasSupportedComicImageHeader(bytes)) {
        _setError(
          index,
          ComicPageError(
            pageIndex: index,
            message:
                'A página ${index + 1} não contém uma imagem válida ou está corrompida.',
          ),
        );
        return;
      }
      // Discard result if user already moved far away while loading.
      if ((index - _activeCenter).abs() > _maxKeepDistance) {
        return;
      }
      _removeEntry(index);
      final provider = MemoryImage(bytes);
      _entries[index] = _CachedComicPage(bytes: bytes, provider: provider);
      _totalBytes += bytes.lengthInBytes;
      _errors.remove(index);
      _evictToBudget();
    } catch (error) {
      if (_disposed) return;
      _setError(
        index,
        ComicPageError(
          pageIndex: index,
          message:
              'Não foi possível carregar a página ${index + 1}. ${_friendlyError(error)}',
        ),
      );
    }
  }

  /// Marks a cached page as failed after Flutter's image decoder rejects it.
  void markDecodeFailure(int index, [String? message]) {
    if (_disposed) return;
    _removeEntry(index);
    _setError(
      index,
      ComicPageError(
        pageIndex: index,
        message:
            message ??
            'Não foi possível exibir a imagem da página ${index + 1}. O arquivo pode estar corrompido.',
      ),
    );
  }

  void _touch(int index) {
    final entry = _entries.remove(index);
    if (entry != null) {
      _entries[index] = entry;
    }
  }

  void _setError(int index, ComicPageError error) {
    _errors[index] = error;
    _safeNotify();
  }

  void _evictDistantPages() {
    final maxDistance = _maxKeepDistance;
    final toRemove = _entries.keys
        .where((index) => (index - _activeCenter).abs() > maxDistance)
        .toList(growable: false);
    for (final index in toRemove) {
      _removeEntry(index);
    }
    _evictToBudget();
  }

  void _evictToBudget() {
    while (_entries.length > maxCachedPages ||
        (_totalBytes > maxCachedBytes && _entries.length > 1)) {
      final candidate = _pickEvictionCandidate();
      if (candidate == null) break;
      _removeEntry(candidate);
    }
  }

  int? _pickEvictionCandidate() {
    int? farthest;
    var farthestDistance = -1;
    for (final index in _entries.keys) {
      if (index == _activeCenter && _entries.length > 1) continue;
      final distance = (index - _activeCenter).abs();
      if (distance > farthestDistance) {
        farthestDistance = distance;
        farthest = index;
      }
    }
    return farthest;
  }

  void _removeEntry(int index) {
    final removed = _entries.remove(index);
    if (removed == null) return;
    _totalBytes -= removed.bytes.lengthInBytes;
    if (_totalBytes < 0) _totalBytes = 0;
    onEvict?.call(index, removed.bytes);
    unawaited(removed.provider.evict().catchError((Object _) => false));
  }

  String _friendlyError(Object error) {
    if (error is FormatException && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    return 'Verifique se a página é válida.';
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final keys = _entries.keys.toList(growable: false);
    for (final index in keys) {
      _removeEntry(index);
    }
    _inFlight.clear();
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
    this.onCompletionChanged,
    this.onMarkerChanged,
    this.cache,
  });

  final ComicChapterPageSource source;
  final ComicReadingMarkerStore? markerStore;
  final ComicReadingMarker? initialMarker;
  final ComicReadingMode initialMode;
  final int maxCachedPages;
  final int prefetchRadius;
  final int maxCachedBytes;
  final ValueChanged<bool>? onCompletionChanged;
  final ValueChanged<ComicReadingMarker>? onMarkerChanged;

  /// Optional externally owned cache (useful for diagnostics/tests).
  final ComicPageMemoryCache? cache;

  @override
  State<ComicChapterReadingPage> createState() =>
      _ComicChapterReadingPageState();
}

class _ComicChapterReadingPageState extends State<ComicChapterReadingPage> {
  static const double _defaultAspectRatio = 0.7;
  static const double _verticalPageGap = 4;

  late final ComicPageMemoryCache _cache;
  late final bool _ownsCache;
  late ComicReadingMode _mode;
  late int _currentPageIndex;
  late final AppLifecycleListener _lifecycle;

  PageController? _pageController;
  ScrollController? _scrollController;

  bool _showChrome = true;
  bool _isZoomed = false;
  bool _completed = false;
  bool _isProgrammaticJump = false;
  Size? _lastViewportSize;
  int _zoomResetToken = 0;

  @override
  void initState() {
    super.initState();
    _ownsCache = widget.cache == null;
    _cache =
        widget.cache ??
        ComicPageMemoryCache(
          source: widget.source,
          maxCachedPages: widget.maxCachedPages,
          prefetchRadius: widget.prefetchRadius,
          maxCachedBytes: widget.maxCachedBytes,
        );
    _cache.addListener(_handleCacheChanged);

    final marker = widget.initialMarker;
    _mode = marker?.mode ?? widget.initialMode;
    _currentPageIndex = _clampPageIndex(marker?.pageIndex ?? 0);

    _initControllersForMode();
    if (widget.source.pageCount > 0) {
      _cache.focusOn(_currentPageIndex);
    }

    _lifecycle = AppLifecycleListener(
      onPause: () {
        unawaited(_persistMarker());
      },
    );

    if (marker == null && widget.markerStore != null) {
      unawaited(_restoreMarkerFromStore());
    }
  }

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
      final restored = await widget.markerStore!.load(widget.source.chapterId);
      if (!mounted || restored == null) return;
      final targetPage = _clampPageIndex(restored.pageIndex);
      final targetMode = restored.mode;
      if (targetPage == _currentPageIndex && targetMode == _mode) return;
      setState(() {
        _currentPageIndex = targetPage;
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
    }
  }

  void _handleCacheChanged() {
    if (!mounted) return;
    _evaluateCompletion();
    setState(() {});
  }

  void _evaluateCompletion() {
    final count = widget.source.pageCount;
    if (count <= 0) {
      _setCompleted(false);
      return;
    }
    if (_cache.hasAnyFailure) {
      _setCompleted(false);
      return;
    }
    final lastIndex = count - 1;
    if (_currentPageIndex == lastIndex && _cache.bytesFor(lastIndex) != null) {
      _setCompleted(true);
    }
  }

  void _setCompleted(bool value) {
    if (_completed == value) return;
    _completed = value;
    widget.onCompletionChanged?.call(value);
  }

  Future<void> _persistMarker() async {
    if (widget.source.pageCount <= 0) return;
    final marker = ComicReadingMarker(
      chapterId: widget.source.chapterId,
      pageIndex: _currentPageIndex,
      mode: _mode,
      updatedAt: DateTime.now().toUtc(),
    );
    widget.onMarkerChanged?.call(marker);
    try {
      await widget.markerStore?.save(marker);
    } catch (_) {
      // Best-effort local marker persistence.
    }
  }

  void _onPageIndexChanged(int index, {bool persist = true}) {
    final clamped = _clampPageIndex(index);
    if (clamped == _currentPageIndex) return;
    setState(() {
      _currentPageIndex = clamped;
      _isZoomed = false;
      _zoomResetToken++;
    });
    _cache.focusOn(clamped);
    _evaluateCompletion();
    if (persist) {
      unawaited(_persistMarker());
    }
  }

  void _toggleMode() {
    final nextMode = _mode == ComicReadingMode.paged
        ? ComicReadingMode.verticalScroll
        : ComicReadingMode.paged;
    setState(() {
      _mode = nextMode;
      _isZoomed = false;
      _zoomResetToken++;
      _initControllersForMode();
    });
    _scheduleJumpToCurrentPage();
    unawaited(_persistMarker());
  }

  void _goToPage(int index) {
    final target = _clampPageIndex(index);
    if (target == _currentPageIndex && widget.source.pageCount > 0) return;
    _onPageIndexChanged(target);
    _scheduleJumpToCurrentPage();
  }

  void _scheduleJumpToCurrentPage() {
    _isProgrammaticJump = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        if (_mode == ComicReadingMode.paged) {
          final controller = _pageController;
          if (controller != null && controller.hasClients) {
            controller.jumpToPage(_currentPageIndex);
          }
        } else {
          final controller = _scrollController;
          final size = _lastViewportSize;
          if (controller != null && controller.hasClients && size != null) {
            final targetOffset = _estimatedOffsetForPage(
              _currentPageIndex,
              size.width,
            );
            final maxExtent = controller.position.maxScrollExtent;
            controller.jumpTo(targetOffset.clamp(0.0, maxExtent));
          }
        }
      } finally {
        _isProgrammaticJump = false;
      }
    });
  }

  double _aspectRatioFor(int index) {
    final ratio = widget.source.descriptorAt(index).aspectRatio;
    if (ratio == null || !ratio.isFinite || ratio <= 0) {
      return _defaultAspectRatio;
    }
    return ratio;
  }

  double _estimatedHeightForPage(int index, double viewportWidth) =>
      (viewportWidth / _aspectRatioFor(index)).clamp(120.0, 4096.0);

  double _estimatedOffsetForPage(int index, double viewportWidth) {
    var offset = 0.0;
    for (var i = 0; i < index; i++) {
      offset += _estimatedHeightForPage(i, viewportWidth) + _verticalPageGap;
    }
    return offset;
  }

  void _handleVerticalScroll() {
    if (_isProgrammaticJump || _mode != ComicReadingMode.verticalScroll) return;
    final controller = _scrollController;
    final size = _lastViewportSize;
    if (controller == null || !controller.hasClients || size == null) return;
    final offset = controller.offset + size.height * 0.2;
    var cursor = 0.0;
    var resolved = 0;
    for (var i = 0; i < widget.source.pageCount; i++) {
      final height = _estimatedHeightForPage(i, size.width) + _verticalPageGap;
      if (offset < cursor + height) {
        resolved = i;
        break;
      }
      cursor += height;
      resolved = i;
    }
    if (resolved != _currentPageIndex) {
      _onPageIndexChanged(resolved);
    }
  }

  void _handleViewportResize(Size size) {
    final previous = _lastViewportSize;
    _lastViewportSize = size;
    if (previous == null) return;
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
    unawaited(_persistMarker());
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
    final pageCount = widget.source.pageCount;

    return Scaffold(
      backgroundColor: colors.surface,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final viewportSize = constraints.biggest;
          _handleViewportResize(viewportSize);

          return Stack(
            fit: StackFit.expand,
            children: [
              if (pageCount <= 0)
                _EmptyChapterView(title: widget.source.title)
              else if (_mode == ComicReadingMode.paged)
                _buildPagedReader(viewportSize)
              else
                _buildVerticalReader(viewportSize),
              if (_showChrome)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _buildTopBar(context),
                ),
              if (_showChrome && pageCount > 0)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: _buildBottomBar(context, pageCount),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPagedReader(Size viewportSize) {
    final controller = _pageController!;
    return PageView.builder(
      key: const ValueKey('comic-paged-view'),
      controller: controller,
      scrollDirection: Axis.horizontal,
      physics: _isZoomed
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
    );
  }

  Widget _buildVerticalReader(Size viewportSize) {
    final controller = _scrollController!;
    return ListView.separated(
      key: const ValueKey('comic-vertical-view'),
      controller: controller,
      scrollDirection: Axis.vertical,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: widget.source.pageCount,
      separatorBuilder: (_, _) => const SizedBox(height: _verticalPageGap),
      itemBuilder: (context, index) {
        final estimatedHeight = _estimatedHeightForPage(
          index,
          viewportSize.width,
        );
        return _ComicZoomablePage(
          key: ValueKey('comic-vpage-$index'),
          cache: _cache,
          index: index,
          fit: BoxFit.fitWidth,
          width: viewportSize.width,
          minHeight: estimatedHeight,
          onTapUp: (details) => _handleTapUp(details, viewportSize.width),
          onZoomChanged: (zoomed) {
            if (index == _currentPageIndex && zoomed != _isZoomed) {
              setState(() => _isZoomed = zoomed);
            }
          },
        );
      },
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
    this.minHeight,
    required this.onTapUp,
    required this.onZoomChanged,
  });

  final ComicPageMemoryCache cache;
  final int index;
  final BoxFit fit;
  final double width;
  final double? height;
  final double? minHeight;
  final GestureTapUpCallback onTapUp;
  final ValueChanged<bool> onZoomChanged;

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
      _zoomed = isZoomed;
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

  @override
  Widget build(BuildContext context) {
    final error = widget.cache.errorFor(widget.index);
    final provider = widget.cache.imageProviderFor(widget.index);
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
    } else if (provider != null) {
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
            child: Image(
              key: ValueKey('comic-image-${widget.index}'),
              image: provider,
              fit: widget.fit,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  widget.cache.markDecodeFailure(widget.index);
                });
                return _ComicPageErrorCard(
                  pageNumber: widget.index + 1,
                  message:
                      'Não foi possível exibir a imagem da página ${widget.index + 1}.',
                  onRetry: () => unawaited(
                    widget.cache.ensureLoaded(widget.index, forceRetry: true),
                  ),
                );
              },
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
      constraints: BoxConstraints(
        minWidth: widget.width,
        minHeight: widget.minHeight ?? 120,
      ),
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

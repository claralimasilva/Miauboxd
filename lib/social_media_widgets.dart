// ignore_for_file: deprecated_member_use
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cloud_backup.dart';
import 'miau_spacing.dart';
import 'social_attachment_picker.dart';
import 'social_media_cache.dart';
import 'social_media_client.dart';
import 'social_giphy.dart';

typedef PickOnlineGif = Future<SocialAttachmentDraft?> Function(BuildContext);

class SocialMediaClip extends StatelessWidget {
  const SocialMediaClip({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.pickOnlineGif,
  });

  final SocialAttachmentDraft? value;
  final ValueChanged<SocialAttachmentDraft?> onChanged;
  final bool enabled;

  // Inject only a provider explicitly licensed to import the selected bytes.
  final PickOnlineGif? pickOnlineGif;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    icon: const Icon(Icons.attach_file_rounded),
    tooltip: 'Anexar imagem ou GIF',
    enabled: enabled,
    onSelected: (choice) async {
      if (choice == 2) {
        onChanged(null);
        return;
      }
      final revision = MiauCloud.localAccountRevision.value;
      try {
        final draft = choice == 0
            ? await pickSocialAttachment()
            : await pickOnlineGif?.call(context);
        if (!context.mounted ||
            revision != MiauCloud.localAccountRevision.value ||
            draft == null) {
          return;
        }
        onChanged(draft);
      } on FormatException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(SnackBar(content: Text(error.message)));
        }
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Não foi possível abrir o anexo.')),
          );
        }
      }
    },
    itemBuilder: (context) => [
      const PopupMenuItem(value: 0, child: Text('Escolher arquivo')),
      if (pickOnlineGif != null)
        const PopupMenuItem(value: 1, child: Text('Buscar GIF')),
      if (value != null)
        const PopupMenuItem(value: 2, child: Text('Remover anexo')),
    ],
  );
}

class SocialMediaImage extends StatefulWidget {
  const SocialMediaImage({
    super.key,
    required this.draft,
    this.preview = false,
  });

  final SocialAttachmentDraft draft;
  final bool preview;

  @override
  State<SocialMediaImage> createState() => _SocialMediaImageState();
}

class _SocialMediaImageState extends State<SocialMediaImage> {
  ImageProvider? _provider;

  void _replaceProvider() {
    _provider?.evict();
    _provider = null;
    if (widget.draft.giphyId != null) return;
    _provider = ResizeImage.resizeIfNeeded(
      widget.preview ? 384 : 768,
      null,
      MemoryImage(widget.draft.bytes),
    );
  }

  @override
  void initState() {
    super.initState();
    _replaceProvider();
  }

  @override
  void didUpdateWidget(covariant SocialMediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.draft != widget.draft ||
        oldWidget.preview != widget.preview) {
      _replaceProvider();
    }
  }

  @override
  void dispose() {
    _provider?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.draft.giphyPreview case final url?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: widget.preview ? 128 : 240,
            child: SocialGiphyImage(url: url),
          ),
          if (widget.draft.giphyCredit case final credit?)
            Text(credit, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SocialGiphyAttribution(),
        ],
      );
    }
    return TickerMode(
      enabled: !MediaQuery.disableAnimationsOf(context),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image(
          image: _provider!,
          height: widget.preview ? 128 : 240,
          fit: BoxFit.contain,
          semanticLabel: widget.preview ? 'Prévia do anexo' : 'Anexo',
          errorBuilder: (context, error, stackTrace) =>
              const Text('Não foi possível mostrar o anexo.'),
        ),
      ),
    );
  }
}

/// Only placed inside the parent's visible content (e.g. after spoiler reveal).
/// Loads by itself when the card is on screen or about to be, and gives the
/// decoded image back when the card is far away, keeping its exact space.
class SocialMediaInline extends StatefulWidget {
  const SocialMediaInline({
    super.key,
    required this.service,
    required this.user,
    required this.target,
    required this.reference,
    this.onRemoved,
    this.cache,
  });

  final SocialMediaAccess service;
  final String user;
  final SocialMediaTarget target;
  final SocialMediaRef reference;
  final VoidCallback? onRemoved;
  final SocialMediaCache? cache;

  @override
  State<SocialMediaInline> createState() => _SocialMediaInlineState();
}

enum _MediaStatus { idle, loading, shown, unavailable, failed }

class _SocialMediaInlineState extends State<SocialMediaInline> {
  static const _loadAhead = 300.0, _releaseAfter = 1500.0;
  static const _maxHeight = 320.0, _placeholderHeight = 180.0;

  /// A card that changes height can bring others into view without a scroll.
  static final _resized = ValueNotifier<int>(0);

  late final _cache = widget.cache ?? SocialMediaCache.shared;
  var _status = _MediaStatus.idle;
  SocialAttachmentDraft? _draft;
  ImageProvider? _provider;
  ImageStream? _stream;
  (int, int)? _pixels;
  ScrollPosition? _position;
  bool _visibleTab = true, _checkQueued = false;
  bool _removing = false;

  String get _id => widget.reference.id;
  bool get _isGif => widget.reference.type == 'image/gif';

  late final ImageStreamListener _sizeListener = ImageStreamListener(
    (info, _) {
      final size = (info.image.width, info.image.height);
      info.dispose();
      if (!mounted || _pixels == size) return;
      _cache.rememberPixels(_id, size.$1, size.$2);
      setState(() => _pixels = size);
      _announceResize();
    },
    onError: (error, stack) {
      if (!mounted) return;
      _dropImage();
      setState(() => _status = _MediaStatus.failed);
      _announceResize();
    },
  );

  @override
  void initState() {
    super.initState();
    _pixels = _cache.pixels(_id);
    _resized.addListener(_queueCheck);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visibleTab = Visibility.of(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _unfollow();
      _position = position;
      position?.addListener(_check);
      position?.isScrollingNotifier.addListener(_check);
    }
    _queueCheck();
  }

  @override
  void didUpdateWidget(covariant SocialMediaInline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reference != widget.reference) {
      _dropImage();
      _pixels = _cache.pixels(_id);
      _status = _MediaStatus.idle;
      _queueCheck();
    }
  }

  void _unfollow() {
    _position?.removeListener(_check);
    _position?.isScrollingNotifier.removeListener(_check);
  }

  @override
  void dispose() {
    _unfollow();
    _resized.removeListener(_queueCheck);
    _dropImage();
    super.dispose();
  }

  void _dropImage() {
    _stream?.removeListener(_sizeListener);
    _stream = null;
    _provider?.evict();
    _provider = null;
    _draft = null;
  }

  void _announceResize() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _resized.value++);

  void _queueCheck() {
    if (_checkQueued) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      if (mounted) _check();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Distance in pixels between the card and the visible area; 0 when visible.
  double? _distance() {
    if (!mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final scrollable = Scrollable.maybeOf(context);
    final area = scrollable?.context.findRenderObject();
    if (area is! RenderBox || !area.hasSize) return 0;
    final origin = box.localToGlobal(Offset.zero, ancestor: area);
    final vertical =
        axisDirectionToAxis(scrollable!.axisDirection) == Axis.vertical;
    final start = vertical ? origin.dy : origin.dx;
    final extent = vertical ? box.size.height : box.size.width;
    final length = vertical ? area.size.height : area.size.width;
    if (start > length) return start - length;
    if (start + extent < 0) return -(start + extent);
    return 0;
  }

  bool _near() => _visibleTab && (_distance() ?? double.infinity) <= _loadAhead;

  void _check() {
    if (!mounted) return;
    if (_status == _MediaStatus.idle) {
      if (!_near()) return;
      if (Scrollable.recommendDeferredLoadingForContext(context)) {
        _queueCheck(); // Too fast now; a jump sends no later scroll event.
      } else {
        _load();
      }
    } else if (_status == _MediaStatus.shown &&
        _pixels != null &&
        widget.reference.giphyId == null &&
        (_distance() ?? 0) > _releaseAfter) {
      _dropImage();
      setState(() => _status = _MediaStatus.idle);
    }
  }

  Future<SocialAttachmentDraft?> _fetchPreview() async {
    final reference = widget.reference;
    final id = reference.giphyId;
    if (id == null) {
      if (widget.service case final SocialMediaThumbnailAccess thumbnails) {
        return thumbnails.readThumbnail(widget.user, widget.target, reference);
      }
      return widget.service.read(widget.user, widget.target, reference);
    }
    // The provider does not know who may see the post, so ask our server.
    final refs = await widget.service.presence(widget.user, [widget.target]);
    return refs.singleOrNull == reference ? loadSocialGiphy(id) : null;
  }

  Future<void> _load() async {
    final reference = widget.reference;
    setState(() => _status = _MediaStatus.loading);
    var status = _MediaStatus.unavailable;
    SocialAttachmentDraft? draft;
    try {
      final cachedFull = reference.giphyId == null
          ? _cache.peek(SocialMediaCache.fullKey(reference.id))
          : null;
      if (cachedFull != null) {
        draft = cachedFull;
      } else {
        final cacheKey = reference.giphyId == null
            ? SocialMediaCache.thumbKey(reference.id)
            : reference.id;
        draft = await _cache.load(
          cacheKey,
          _fetchPreview,
          wanted: () => mounted && reference == widget.reference && _near(),
        );
      }
      if (draft != null) status = _MediaStatus.shown;
    } on SocialMediaSkipped {
      status = _MediaStatus.idle;
    } catch (_) {
      status = _MediaStatus.failed;
    }
    if (!mounted ||
        reference != widget.reference ||
        _accountRevision != MiauCloud.localAccountRevision.value) {
      return;
    }
    if (draft != null && draft.giphyId == null) {
      _provider = ResizeImage.resizeIfNeeded(
        768,
        null,
        MemoryImage(draft.bytes),
      );
      _stream = _provider!.resolve(createLocalImageConfiguration(context))
        ..addListener(_sizeListener);
    }
    setState(() {
      _draft = draft;
      _status = status;
    });
    // Also covers a card that came back while it was being skipped.
    _announceResize();
  }

  void _open() {
    final draft = _draft;
    if (draft == null) return;
    final needsFull = draft.giphyId == null && draft.isThumbnail;
    // The feed can rebuild or remove this card while its dialog is open.
    // Retrying must keep the exact attachment and account originally opened.
    final reference = widget.reference;
    final user = widget.user;
    final target = widget.target;
    final service = widget.service;
    final cache = _cache;
    final revision = _accountRevision;
    bool stillAllowed() => revision == MiauCloud.localAccountRevision.value;
    Future<SocialAttachmentDraft?> loadOriginal() async {
      if (!stillAllowed() || reference.giphyId != null) return null;
      return cache.load(
        SocialMediaCache.fullKey(reference.id),
        () => service.read(user, target, reference),
        wanted: stillAllowed,
      );
    }

    showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) => SocialMediaViewer(
        draft: draft,
        loadFull: needsFull ? loadOriginal : null,
      ),
    );
  }

  /// Fixed measures only: dialogs ask for intrinsic sizes, which a
  /// LayoutBuilder cannot answer.
  Widget _box(BuildContext context, {Widget? child}) {
    final colors = Theme.of(context).colorScheme;
    final content =
        child ??
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Center(
            child: Icon(
              _isGif ? Icons.gif_box_outlined : Icons.image_outlined,
              semanticLabel: _isGif ? 'Carregando GIF' : 'Carregando imagem',
              color: colors.onSurfaceVariant,
            ),
          ),
        );
    final pixels = _pixels;
    if (pixels == null) {
      return SizedBox(
        width: double.infinity,
        height: _placeholderHeight,
        child: content,
      );
    }
    final ratio = pixels.$1 / pixels.$2;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: SizedBox(
        width: math.min(pixels.$1.toDouble(), _maxHeight * ratio),
        child: AspectRatio(aspectRatio: ratio, child: content),
      ),
    );
  }

  Widget _media(BuildContext context) {
    final draft = _draft, provider = _provider;
    switch (_status) {
      case _MediaStatus.unavailable:
        return const Text('Anexo indisponível.');
      case _MediaStatus.failed:
        return Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text('Não foi possível carregar ${_isGif ? 'o GIF' : 'a imagem'}.'),
            TextButton(onPressed: _load, child: const Text('Tentar de novo')),
          ],
        );
      case _MediaStatus.shown when draft?.giphyId != null:
        return _tappable(SocialMediaImage(draft: draft!));
      case _MediaStatus.shown when provider != null && _pixels != null:
        final showStaticGifBadge = _isGif && draft?.giphyId == null;
        return _box(
          context,
          child: _tappable(
            Stack(
              fit: StackFit.expand,
              children: [
                TickerMode(
                  enabled:
                      !showStaticGifBadge &&
                      !MediaQuery.disableAnimationsOf(context),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image(
                      image: provider,
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                      errorBuilder: (context, error, stack) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                ),
                if (showStaticGifBadge)
                  PositionedDirectional(
                    end: 8,
                    bottom: 8,
                    child: ExcludeSemantics(
                      child: DecoratedBox(
                        key: const ValueKey('social-media-gif-badge'),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            'GIF',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      default:
        return _box(context);
    }
  }

  Widget _tappable(Widget child) => Semantics(
    button: true,
    label: _isGif ? 'GIF. Toque para ver animado e ampliar' : 'Imagem. Ampliar',
    child: InkWell(
      onTap: _open,
      borderRadius: BorderRadius.circular(12),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MiauCloud.localAccountRevision,
    builder: (context, revision, child) {
      if (revision != _accountRevision) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: _media(context),
          ),
          if (widget.onRemoved != null)
            TextButton(
              onPressed: _removing ? null : _remove,
              child: const Text('Remover anexo'),
            ),
        ],
      );
    },
  );

  late final int _accountRevision = MiauCloud.localAccountRevision.value;

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remover o anexo?'),
        content: const Text('O texto da publicação ou resenha fica como está.'),
        actionsOverflowButtonSpacing: MiauSpacing.buttonGap,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (!mounted ||
        ok != true ||
        _removing ||
        _accountRevision != MiauCloud.localAccountRevision.value) {
      return;
    }
    setState(() => _removing = true);
    try {
      await widget.service.remove(widget.user, widget.target, widget.reference);
      _cache.remove(_id);
      if (mounted) widget.onRemoved?.call();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Não foi possível remover o anexo.')),
        );
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }
}

/// Full screen view of an attachment. Displays the preview immediately and,
/// when [loadFull] is provided for a lightweight thumbnail, loads the original
/// full-resolution image or animated GIF on demand.
class SocialMediaViewer extends StatefulWidget {
  const SocialMediaViewer({super.key, required this.draft, this.loadFull});

  final SocialAttachmentDraft draft;
  final Future<SocialAttachmentDraft?> Function()? loadFull;

  @override
  State<SocialMediaViewer> createState() => _SocialMediaViewerState();
}

class _SocialMediaViewerState extends State<SocialMediaViewer> {
  final _accountRevision = MiauCloud.localAccountRevision.value;
  late SocialAttachmentDraft _activeDraft = widget.draft;
  ImageProvider? _image;
  bool _loadingFull = false;
  bool _fullFailed = false;

  ImageProvider? _providerFor(SocialAttachmentDraft draft) =>
      draft.giphyId != null
      ? null
      : ResizeImage.resizeIfNeeded(2048, null, MemoryImage(draft.bytes));

  @override
  void initState() {
    super.initState();
    _image = _providerFor(_activeDraft);
    if (widget.loadFull != null) {
      _loadFull();
    }
  }

  Future<void> _loadFull() async {
    final loader = widget.loadFull;
    if (loader == null || _loadingFull) return;
    setState(() {
      _loadingFull = true;
      _fullFailed = false;
    });
    try {
      final full = await loader();
      if (!mounted ||
          _accountRevision != MiauCloud.localAccountRevision.value) {
        return;
      }
      if (full != null) {
        final next = _providerFor(full);
        final previous = _image;
        setState(() {
          _activeDraft = full;
          _image = next;
          _loadingFull = false;
        });
        previous?.evict();
      } else {
        setState(() => _loadingFull = false);
      }
    } catch (_) {
      if (!mounted ||
          _accountRevision != MiauCloud.localAccountRevision.value) {
        return;
      }
      setState(() {
        _loadingFull = false;
        _fullFailed = true;
      });
    }
  }

  @override
  void dispose() {
    _image?.evict();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    backgroundColor: Colors.black,
    child: SafeArea(
      child: Stack(
        children: [
          Positioned.fill(
            child: ValueListenableBuilder<int>(
              valueListenable: MiauCloud.localAccountRevision,
              builder: (context, revision, child) =>
                  revision == _accountRevision
                  ? child!
                  : const SizedBox.shrink(),
              child: InteractiveViewer(
                maxScale: 5,
                child: Center(
                  child: _image == null
                      ? SocialMediaImage(draft: _activeDraft)
                      : TickerMode(
                          enabled: !MediaQuery.disableAnimationsOf(context),
                          child: Image(
                            image: _image!,
                            fit: BoxFit.contain,
                            semanticLabel: 'Anexo ampliado',
                            errorBuilder: (context, error, stack) => const Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white,
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
          if (_loadingFull)
            const PositionedDirectional(
              bottom: 16,
              start: 16,
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          if (_fullFailed && !_loadingFull)
            PositionedDirectional(
              bottom: 12,
              start: 16,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.black54,
                ),
                onPressed: _loadFull,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Carregar original'),
              ),
            ),
          PositionedDirectional(
            top: 8,
            end: 8,
            child: IconButton.filledTonal(
              tooltip: 'Fechar',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ],
      ),
    ),
  );
}

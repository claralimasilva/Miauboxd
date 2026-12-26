import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'epub_renderer_snapshot.dart';

Widget buildIsolatedEpubAndroidSection(
  BuildContext context,
  EpubRendererSnapshot snapshot,
  Widget fallback,
  VoidCallback onUserScroll,
  ValueChanged<Offset> onSingleTap, {
  ValueChanged<String>? onStatus,
  int explicitTargetRevision = 0,
  bool Function()? stillAllowed,
  Widget Function(int, ValueChanged<int>)? platformViewForTesting,
}) => _AndroidSection(
  snapshot: snapshot,
  fallback: fallback,
  onUserScroll: onUserScroll,
  onSingleTap: onSingleTap,
  onStatus: onStatus,
  explicitTargetRevision: explicitTargetRevision,
  stillAllowed: stillAllowed,
  platformViewForTesting: platformViewForTesting,
);

class _AndroidSection extends StatefulWidget {
  const _AndroidSection({
    required this.snapshot,
    required this.fallback,
    required this.onUserScroll,
    required this.onSingleTap,
    this.onStatus,
    required this.explicitTargetRevision,
    this.stillAllowed,
    this.platformViewForTesting,
  });
  final EpubRendererSnapshot snapshot;
  final Widget fallback;
  final VoidCallback onUserScroll;
  final ValueChanged<Offset> onSingleTap;
  final ValueChanged<String>? onStatus;
  final int explicitTargetRevision;
  final bool Function()? stillAllowed;
  final Widget Function(int, ValueChanged<int>)? platformViewForTesting;

  @override
  State<_AndroidSection> createState() => _AndroidSectionState();
}

class _AndroidSectionState extends State<_AndroidSection> {
  MethodChannel? _channel;
  bool _ready = false;
  bool _failed = false;
  int _generation = 0;
  Timer? _guard;
  late EpubRendererSnapshot _rendered;
  int _appearanceRevision = 0;
  bool _reflowPending = false;
  bool _appearanceUnknown = false;

  @override
  void initState() {
    super.initState();
    _rendered = widget.snapshot;
    _armGuard();
  }

  void _armGuard() {
    _guard?.cancel();
    final generation = _generation;
    _guard = Timer(const Duration(seconds: 10), () {
      if (!mounted || generation != _generation || _ready || _failed) return;
      _channel?.setMethodCallHandler(null);
      _channel = null;
      setState(() => _failed = true);
      widget.onStatus?.call(
        'Tempo de espera da prévia excedido; leitura normal mantida.',
      );
    });
  }

  static bool _sameDocument(EpubRendererSnapshot a, EpubRendererSnapshot b) =>
      a.runs.length == b.runs.length &&
      a.runs.asMap().entries.every((entry) {
        final x = entry.value;
        final y = b.runs[entry.key];
        return x.text == y.text &&
            x.tag == y.tag &&
            x.alias == y.alias &&
            x.genericFamily == y.genericFamily &&
            x.weight == y.weight;
      }) &&
      a.faces.length == b.faces.length &&
      a.faces.asMap().entries.every((entry) {
        final x = entry.value;
        final y = b.faces[entry.key];
        return x.alias == y.alias &&
            x.weight == y.weight &&
            x.permission == y.permission &&
            listEquals(x.bytes, y.bytes);
      });

  static bool _sameAppearance(EpubRendererSnapshot a, EpubRendererSnapshot b) =>
      a.theme == b.theme &&
      a.textSizes == b.textSizes &&
      listEquals(a.runs, b.runs);

  static Map<String, Object?> _style(EpubSnapshotBlockStyle style) => {
    'align': style.align,
    'indent': style.indent,
    'topMargin': style.topMargin,
    'rightMargin': style.rightMargin,
    'bottomMargin': style.bottomMargin,
    'leftMargin': style.leftMargin,
    'lineHeight': style.lineHeight,
    'ink': style.ink,
    'paper': style.paper,
  };

  static Map<String, Object?> _theme(
    EpubSnapshotTheme theme,
    EpubSnapshotTextSizes? sizes,
  ) => {
    'fontSize': theme.fontSize,
    if (sizes != null) ...{
      'effectiveBodySize': sizes.body,
      'effectiveHeadingSize': sizes.heading,
    },
    'lineHeight': theme.lineHeight,
    'sideMargin': theme.sideMargin,
    'topMargin': theme.topMargin,
    'ink': theme.ink,
    'paper': theme.paper,
    'dark': theme.dark,
  };

  bool get _allowed => mounted && (widget.stillAllowed?.call() ?? true);

  @override
  void didUpdateWidget(_AndroidSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.snapshot;
    // A fresh explicit KOSync target is different from clearing a previously
    // accepted target after user scrolling. The latter must not remount.
    final explicitTarget =
        next.target != null &&
        (next.target != oldWidget.snapshot.target ||
            widget.explicitTargetRevision != oldWidget.explicitTargetRevision);
    if (!_sameDocument(_rendered, next) || explicitTarget) {
      _channel?.setMethodCallHandler(null);
      _channel = null;
      _ready = false;
      _failed = false;
      _reflowPending = false;
      _appearanceUnknown = false;
      _rendered = next;
      _generation++;
      _appearanceRevision++;
      _armGuard();
      widget.onStatus?.call('Aguardando confirmação do renderizador…');
      return;
    }
    if (!_sameAppearance(oldWidget.snapshot, next) || _appearanceUnknown) {
      _appearanceRevision++;
      _applyLatestAppearance();
    }
  }

  Future<void> _applyLatestAppearance() async {
    final requested = widget.snapshot;
    final channel = _channel;
    final theme = requested.theme;
    final sizes = requested.textSizes;
    if (!_allowed ||
        !_ready ||
        _failed ||
        _reflowPending ||
        channel == null ||
        theme == null ||
        sizes == null ||
        !_sameDocument(_rendered, requested) ||
        (!_appearanceUnknown && _sameAppearance(_rendered, requested))) {
      return;
    }
    final generation = _generation;
    final revision = _appearanceRevision;
    _reflowPending = true;
    bool? applied;
    try {
      applied = await channel
          .invokeMethod<bool>('reflow', {
            'theme': _theme(theme, sizes),
            'parts': [
              for (final run in requested.runs)
                {
                  if (run.effectiveSize != null)
                    'effectiveSize': run.effectiveSize,
                  if (run.style case final style?) 'style': _style(style),
                },
            ],
          })
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // Unknown acknowledgment is not proof. Never replace this view with
      // an unanchored one; the next request re-measures the actual child.
    }
    if (!mounted ||
        generation != _generation ||
        !identical(_channel, channel)) {
      return;
    }
    _reflowPending = false;
    if (!_allowed) {
      _appearanceUnknown = true;
      return;
    }
    if (applied == true) _rendered = requested;
    _appearanceUnknown = applied == null;
    if (revision != _appearanceRevision) {
      // Coalesce slider changes. Capture fresh geometry for the newest
      // request; never re-use the earlier scroll anchor.
      unawaited(_applyLatestAppearance());
    } else {
      widget.onStatus?.call(
        applied == true
            ? 'Fontes confirmadas neste trecho.'
            : 'Posição mantida; ajuste será aplicado ao próximo trecho.',
      );
    }
  }

  Future<void> _open(int id, int generation) async {
    if (!_allowed || generation != _generation || _failed) return;
    final channel = MethodChannel('com.clara.miauboxd/epub_font_view/$id');
    _channel = channel;
    widget.onStatus?.call('Aguardando confirmação do renderizador…');
    bool current() =>
        _allowed &&
        !_failed &&
        generation == _generation &&
        identical(_channel, channel);
    channel.setMethodCallHandler((call) async {
      if (!current()) return null;
      switch (call.method) {
        case 'ready':
          _guard?.cancel();
          setState(() => _ready = true);
          widget.onStatus?.call('Fontes confirmadas neste trecho.');
          unawaited(_applyLatestAppearance());
        case 'fallback':
          _guard?.cancel();
          setState(() {
            _failed = true;
            _ready = false;
          });
          widget.onStatus?.call(
            'Renderizador recusou as fontes; leitura normal mantida.',
          );
        case 'userScroll':
          if (_ready) widget.onUserScroll();
        case 'singleTap':
          final args = call.arguments;
          if (_ready && args is List && args.length == 2) {
            final x = args[0];
            final y = args[1];
            if (x is double &&
                y is double &&
                x.isFinite &&
                y.isFinite &&
                x >= 0 &&
                x <= 1 &&
                y >= 0 &&
                y <= 1) {
              widget.onSingleTap(Offset(x, y));
            }
          }
      }
      return null;
    });
    final data = _rendered;
    final target = data.target;
    final theme = data.theme;
    final textSizes = data.textSizes;
    try {
      final accepted = await channel.invokeMethod<bool>('open', {
        'parts': [
          for (final run in data.runs)
            {
              'text': run.text,
              'tag': run.tag,
              'alias': run.alias,
              'genericFamily': run.genericFamily,
              'weight': run.weight,
              if (run.effectiveSize != null) 'effectiveSize': run.effectiveSize,
              if (run.style case final style?) 'style': _style(style),
            },
        ],
        'fonts': [
          for (final font in data.faces)
            {
              'alias': font.alias,
              'bytes': font.bytes,
              'weight': font.weight,
              'permission': font.permission,
            },
        ],
        if (target != null)
          'target': {'block': target.block, 'utf16': target.utf16},
        if (theme != null) 'theme': _theme(theme, textSizes),
      });
      if (current() && accepted != true) {
        _guard?.cancel();
        setState(() => _failed = true);
        widget.onStatus?.call(
          'Renderizador indisponível; leitura normal mantida.',
        );
      }
    } catch (_) {
      if (current()) {
        _guard?.cancel();
        setState(() => _failed = true);
        widget.onStatus?.call(
          'Falha ao abrir a prévia; leitura normal mantida.',
        );
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _guard?.cancel();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Preserve the native scroll state without painting a fallback
        // title while the original-font renderer is preparing.
        Offstage(offstage: !_failed, child: widget.fallback),
        if (!_failed) ...[
          // Keep the platform view attached and drawable. Opacity(0)
          // can prevent its visual state from reaching the compositor.
          IgnorePointer(
            ignoring: !_ready,
            child: ExcludeSemantics(
              excluding: !_ready,
              child:
                  widget.platformViewForTesting?.call(
                    generation,
                    (id) => _open(id, generation),
                  ) ??
                  AndroidView(
                    key: ValueKey(generation),
                    viewType: 'com.clara.miauboxd/epub_font_view',
                    onPlatformViewCreated: (id) => _open(id, generation),
                  ),
            ),
          ),
          if (!_ready)
            // The opaque Flutter cover is painted above the WebView until
            // visual readiness. It contains no book text or unready font.
            ColoredBox(
              key: const ValueKey('epub-font-loading-cover'),
              color: Color((_rendered.theme?.paper ?? 0xffffffff) | 0xff000000),
              child: Center(
                child: Text(
                  'Carregando fontes…',
                  style: TextStyle(
                    color: Color(_rendered.theme?.ink ?? 0xff000000),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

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
}) => _AndroidSection(
  snapshot: snapshot,
  fallback: fallback,
  onUserScroll: onUserScroll,
  onSingleTap: onSingleTap,
  onStatus: onStatus,
);

class _AndroidSection extends StatefulWidget {
  const _AndroidSection({
    required this.snapshot,
    required this.fallback,
    required this.onUserScroll,
    required this.onSingleTap,
    this.onStatus,
  });
  final EpubRendererSnapshot snapshot;
  final Widget fallback;
  final VoidCallback onUserScroll;
  final ValueChanged<Offset> onSingleTap;
  final ValueChanged<String>? onStatus;

  @override
  State<_AndroidSection> createState() => _AndroidSectionState();
}

class _AndroidSectionState extends State<_AndroidSection> {
  MethodChannel? _channel;
  bool _ready = false;
  bool _failed = false;
  int _generation = 0;
  Timer? _guard;

  @override
  void initState() {
    super.initState();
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

  @override
  void didUpdateWidget(_AndroidSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.snapshot;
    final b = widget.snapshot;
    if (a.target != b.target ||
        a.theme != b.theme ||
        a.textSizes != b.textSizes ||
        !listEquals(a.runs, b.runs) ||
        a.faces.length != b.faces.length ||
        a.faces.asMap().entries.any((entry) {
          final other = b.faces[entry.key];
          return entry.value.permission != other.permission ||
              !listEquals(entry.value.bytes, other.bytes);
        })) {
      _channel?.setMethodCallHandler(null);
      _channel = null;
      _ready = false;
      _failed = false;
      _generation++;
      _armGuard();
      widget.onStatus?.call('Aguardando confirmação do renderizador…');
    }
  }

  Future<void> _open(int id, int generation) async {
    if (!mounted || generation != _generation || _failed) return;
    final channel = MethodChannel('com.clara.miauboxd/epub_font_view/$id');
    _channel = channel;
    widget.onStatus?.call('Aguardando confirmação do renderizador…');
    bool current() =>
        mounted &&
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
    final data = widget.snapshot;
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
              if (run.style case final style?)
                'style': {
                  'align': style.align,
                  'indent': style.indent,
                  'topMargin': style.topMargin,
                  'rightMargin': style.rightMargin,
                  'bottomMargin': style.bottomMargin,
                  'leftMargin': style.leftMargin,
                  'lineHeight': style.lineHeight,
                  'ink': style.ink,
                  'paper': style.paper,
                },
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
        if (theme != null)
          'theme': {
            'fontSize': theme.fontSize,
            if (textSizes != null) ...{
              'effectiveBodySize': textSizes.body,
              'effectiveHeadingSize': textSizes.heading,
            },
            'lineHeight': theme.lineHeight,
            'sideMargin': theme.sideMargin,
            'topMargin': theme.topMargin,
            'ink': theme.ink,
            'paper': theme.paper,
            'dark': theme.dark,
          },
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
    if (_failed) return widget.fallback;
    final generation = _generation;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: _ready,
          child: IgnorePointer(ignoring: _ready, child: widget.fallback),
        ),
        IgnorePointer(
          ignoring: !_ready,
          child: ExcludeSemantics(
            excluding: !_ready,
            child: Opacity(
              opacity: _ready ? 1 : 0,
              child: AndroidView(
                key: ValueKey(generation),
                viewType: 'com.clara.miauboxd/epub_font_view',
                onPlatformViewCreated: (id) => _open(id, generation),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

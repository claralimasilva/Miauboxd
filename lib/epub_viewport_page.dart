import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'epub_viewport_book.dart';
import 'epub_viewport_reader.dart';
import 'local_epub.dart';
import 'miau_spacing.dart';

enum EpubViewportPaper { app, light, sepia, dark }

/// What the person chose, without the screen or theme values derived from it.
typedef EpubViewportChoices = ({
  EpubViewportMode mode,
  double font,
  double side,
  double top,
  double bottom,
  double? leading,
  bool bookStyle,
  bool justifyProse,
  bool hyphenate,
  String language,
  bool showChapterPage,
  bool showClock,
  bool animateTurns,
  bool volumeKeys,
  EpubViewportPaper paper,
});

const EpubViewportChoices defaultEpubViewportChoices = (
  mode: EpubViewportMode.pages,
  font: 18,
  side: 18,
  top: 24,
  bottom: 32,
  leading: null,
  bookStyle: true,
  justifyProse: false,
  hyphenate: false,
  language: 'auto',
  showChapterPage: false,
  showClock: false,
  animateTurns: true,
  volumeKeys: false,
  paper: EpubViewportPaper.app,
);

/// Isolated reader screen. It has no storage, account or network of its own:
/// the caller receives every change. Pops `false` when the renderer cannot be
/// used, so the caller can open the current reader instead, and `true` when
/// [current] stops holding: then nothing else may be shown.
class EpubViewportPage extends StatefulWidget {
  const EpubViewportPage({
    super.key,
    required this.title,
    required this.book,
    this.initial = (chapter: 0, paragraph: 0, offset: 0),
    this.choices = defaultEpubViewportChoices,
    this.onPlace,
    this.onNavigation,
    this.onClosing,
    this.initialFallback,
    this.onInitialConfirmed,
    this.onChoices,
    this.onFailureDiagnostic,
    this.initialNotice,
    this.changes,
    this.current,
    this.volumeKeysAvailable = false,
    this.fullscreenAvailable = false,
    this.viewForTesting,
  });

  final String title;
  final EpubViewportBook book;
  final EpubAnchor initial;
  final EpubViewportChoices choices;
  final ValueChanged<EpubAnchor>? onPlace;
  final ValueChanged<EpubAnchor>? onNavigation;
  final ValueChanged<EpubViewportCapture>? onClosing;
  final EpubAnchor? initialFallback;
  final bool Function(EpubAnchor)? onInitialConfirmed;
  final ValueChanged<EpubViewportChoices>? onChoices;
  final ValueChanged<String>? onFailureDiagnostic;
  final String? initialNotice;

  /// Announces that the account or some attachment may have changed; [current]
  /// then tells whether this book is still the one to show.
  final Listenable? changes;
  final Future<bool> Function()? current;

  /// Only the isolated QA Activity registers the pilot volume-key channel.
  /// Real app integration remains a separate stage.
  final bool volumeKeysAvailable;
  final bool fullscreenAvailable;
  final Widget Function(ValueChanged<int> created)? viewForTesting;

  @override
  State<EpubViewportPage> createState() => _EpubViewportPageState();
}

class _EpubViewportPageState extends State<EpubViewportPage>
    with WidgetsBindingObserver {
  final _controller = EpubViewportController();
  final _place = ValueNotifier<EpubViewportPlace?>(null);
  late EpubViewportChoices _choices = widget.choices;
  bool _bars = false;
  int _missingFonts = 0;
  bool _left = false;
  bool _closing = false;
  bool _navigated = false;
  bool _checkedInitial = false;
  bool _returningToLocal = false;
  bool _overlayOpen = false;
  ModalRoute<dynamic>? _route;
  static const _volumeChannel = MethodChannel(
    'com.clara.miauboxd/epub_viewport_volume',
  );
  static int _nextLease = 0;
  int? _lease;
  static const _statusChannel = MethodChannel(
    'com.clara.miauboxd/epub_viewport_status',
  );
  static int _nextStatusLease = 0;
  int? _statusLease;
  bool? _statusHidden;
  Orientation? _statusOrientation;
  double _statusReserveTop = 0;

  bool get _canUseVolume =>
      mounted &&
      widget.volumeKeysAvailable &&
      _choices.volumeKeys &&
      !_left &&
      !_overlayOpen &&
      _place.value != null &&
      _route?.isCurrent == true &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    final notice = widget.initialNotice;
    if (notice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(notice)));
      });
    }
    if (widget.volumeKeysAvailable || widget.fullscreenAvailable) {
      WidgetsBinding.instance.addObserver(this);
    }
    if (widget.volumeKeysAvailable) {
      _volumeChannel.setMethodCallHandler(_onVolume);
    }
    widget.changes?.addListener(_revalidate);
    // Something may have changed between the caller's check and this screen.
    unawaited(_revalidate());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    if (widget.fullscreenAvailable) {
      final media = MediaQuery.of(context);
      if (_statusOrientation != media.orientation) {
        _statusOrientation = media.orientation;
        _statusReserveTop = media.padding.top;
      } else {
        _statusReserveTop = math.max(_statusReserveTop, media.padding.top);
      }
    }
    _syncVolume();
    _syncStatus();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncVolume();
    _syncStatus();
  }

  void _syncStatus() {
    // The same lease owns status visibility for reading and controls.
    // Only the isolated QA Activity exposes the dispatcher.
    final canHide =
        mounted &&
        widget.fullscreenAvailable &&
        !_left &&
        _route?.isActive == true &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!canHide) {
      _releaseStatus();
      return;
    }
    final hidden = !_bars;
    if (_statusLease != null && _statusHidden == hidden) return;
    final lease = _statusLease ?? ++_nextStatusLease;
    _statusLease = lease;
    _statusHidden = hidden;
    unawaited(
      _statusChannel
          .invokeMethod<void>(hidden ? 'hide' : 'show', lease)
          .catchError((Object _) {}),
    );
  }

  void _releaseStatus() {
    final lease = _statusLease;
    _statusLease = null;
    _statusHidden = null;
    if (lease != null) {
      unawaited(
        _statusChannel
            .invokeMethod<void>('restore', lease)
            .catchError((Object _) {}),
      );
    }
  }

  Future<bool> _onVolume(MethodCall call) async {
    final args = call.arguments;
    if (call.method != 'turn' ||
        args is! Map ||
        _lease == null ||
        args['lease'] != _lease ||
        !_canUseVolume) {
      return false;
    }
    final delta = args['delta'];
    if (delta != -1 && delta != 1) return false;
    if (delta is! int) return false;
    _controller.turn(delta);
    return true;
  }

  void _syncVolume() {
    if (!_canUseVolume) {
      _releaseVolume();
      return;
    }
    if (_lease != null) return;
    final lease = ++_nextLease;
    _lease = lease;
    unawaited(_armVolume(lease));
  }

  Future<void> _armVolume(int lease) async {
    try {
      final armed = await _volumeChannel.invokeMethod<bool>('arm', lease);
      if (armed == false && _lease == lease && _canUseVolume) {
        // A resume notification can arrive just ahead of the Activity.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        if (_lease == lease && _canUseVolume) {
          await _volumeChannel.invokeMethod<bool>('arm', lease);
        }
      }
    } catch (_) {
      // No native pilot dispatcher: system volume stays unchanged.
    }
  }

  void _releaseVolume() {
    final lease = _lease;
    _lease = null;
    if (lease != null) {
      unawaited(
        _volumeChannel
            .invokeMethod<void>('disarm', lease)
            .catchError((Object _) {}),
      );
    }
  }

  Future<void> _revalidate() async {
    final current = widget.current;
    if (current == null) return;
    try {
      if (!await current()) _leave(true);
    } catch (_) {
      // Not a confirmed change. Every write still needs its own confirmation.
    }
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_revalidate);
    if (widget.volumeKeysAvailable || widget.fullscreenAvailable) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _releaseStatus();
    if (widget.volumeKeysAvailable) {
      _releaseVolume();
      _volumeChannel.setMethodCallHandler(null);
    }
    _place.dispose();
    super.dispose();
  }

  void _change(EpubViewportChoices next) {
    if (_left || next == _choices) return;
    setState(() => _choices = next);
    _syncVolume();
    widget.onChoices?.call(next);
  }

  void _tap(Offset at) {
    final pages = _choices.mode == EpubViewportMode.pages;
    if (_bars || !pages || (at.dx >= .3 && at.dx <= .7)) {
      setState(() => _bars = !_bars);
      _syncStatus();
    } else {
      _controller.turn(at.dx < .3 ? -1 : 1);
    }
  }

  String get _fontNotice => _missingFonts == 1
      ? 'Uma fonte original do livro não foi carregada. '
            'O texto usa outra no lugar.'
      : '$_missingFonts fontes originais do livro não foram carregadas. '
            'O texto usa outras no lugar.';

  void _fonts(int missing) {
    if (missing == 0) return;
    setState(() => _missingFonts = missing);
    if (_choices.bookStyle) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(_fontNotice)));
    }
  }

  Future<void> _closeFromUser() async {
    if (_left || _closing) return;
    _closing = true;
    if (_navigated) {
      final marker = await _controller.capturePlace();
      if (marker != null && mounted && !_left) widget.onClosing?.call(marker);
    }
    _leave(true);
  }

  void _leave(bool result) {
    if (_left || !mounted) return;
    final route = ModalRoute.of(context);
    // Already closed by the person: there is nothing of ours left to pop.
    if (route == null || !route.isActive) return;
    _left = true;
    _releaseVolume();
    _releaseStatus();
    // Close anything open above the reader, then leave the reader itself.
    Navigator.of(context)
      ..popUntil((other) => other == route)
      ..pop(result);
  }

  (Color, Color, bool) _colors(ThemeData theme) => switch (_choices.paper) {
    EpubViewportPaper.app => (
      theme.colorScheme.onSurface,
      Color.alphaBlend(theme.scaffoldBackgroundColor, theme.canvasColor),
      theme.brightness == Brightness.dark,
    ),
    EpubViewportPaper.light => (Colors.black, Colors.white, false),
    EpubViewportPaper.sepia => (
      const Color(0xff3f3022),
      const Color(0xfff5ead6),
      false,
    ),
    EpubViewportPaper.dark => (
      const Color(0xffdedede),
      const Color(0xff121212),
      true,
    ),
  };

  @override
  Widget build(BuildContext context) => PopScope<bool>(
    canPop: widget.onClosing == null,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && widget.onClosing != null) unawaited(_closeFromUser());
    },
    child: _buildScaffold(context),
  );

  Widget _buildScaffold(BuildContext context) {
    final theme = Theme.of(context);
    final (ink, paper, dark) = _colors(theme);
    return Scaffold(
      backgroundColor: paper,
      body: SafeArea(
        // Keep the measured status inset when bars hide or reappear. A new
        // orientation can acquire a new inset and reflow at the same anchor.
        minimum: EdgeInsets.only(top: _statusReserveTop),
        child: Column(
          children: [
            if (_choices.showClock)
              Visibility(
                key: const Key('epub-viewport-clock-visibility'),
                visible: !_bars,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _ReaderMinuteClock(ink: ink),
                ),
              )
            else
              const SizedBox.shrink(),
            Expanded(
              // The reader stays at the same element slot as either optional
              // status region is toggled. Resizing restores its existing anchor.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  EpubViewportReader(
                    book: widget.book,
                    controller: _controller,
                    initial: widget.initial,
                    confirmInitial: widget.onInitialConfirmed != null,
                    look: EpubViewportLook(
                      mode: _choices.mode,
                      font: _choices.font,
                      side: _choices.side,
                      top: _choices.top,
                      bottom: _choices.bottom,
                      leading: _choices.leading,
                      bookStyle: _choices.bookStyle,
                      justifyProse: _choices.justifyProse,
                      hyphenate: _choices.hyphenate,
                      language: _choices.language,
                      animateTurns: _choices.animateTurns,
                      ink: ink.toARGB32(),
                      paper: paper.toARGB32() | 0xff000000,
                      dark: dark,
                    ),
                    onPlace: _onPlace,
                    onFonts: _fonts,
                    onTap: _tap,
                    onFailureDiagnostic: widget.onFailureDiagnostic,
                    onFailed: (_) => _leave(_closing),
                    viewForTesting: widget.viewForTesting,
                  ),
                  // Bars float inside the unchanged reader viewport.
                  if (_bars) ...[
                    Align(alignment: Alignment.topCenter, child: _top(context)),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: _bottom(context),
                    ),
                  ],
                ],
              ),
            ),
            if (_choices.showChapterPage)
              ValueListenableBuilder(
                valueListenable: _place,
                builder: (context, place, _) => Visibility(
                  key: const Key('epub-viewport-position-visibility'),
                  visible: !_bars,
                  maintainState: true,
                  maintainAnimation: true,
                  maintainSize: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Column(
                      key: const Key('epub-viewport-always-position'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          place == null
                              ? ' '
                              : widget.book.chapterLabel(place.anchor.chapter),
                          key: const Key('epub-viewport-chapter-label'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: ink),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          place == null
                              ? ' '
                              : place.page == null
                              ? '${(place.fraction * 100).floor()}%'
                              : 'página ${place.page! + 1} de ${place.pages}',
                          key: const Key('epub-viewport-page-label'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: ink),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }

  void _onPlace(EpubViewportPlace place) {
    if (_left) return;
    if (!_checkedInitial) {
      _checkedInitial = true;
      final confirmed =
          !place.navigation &&
          place.confirmed &&
          place.anchor == widget.initial &&
          widget.onInitialConfirmed?.call(place.anchor) == true;
      final fallback = widget.initialFallback;
      if (!place.navigation && !confirmed && fallback != null) {
        _returningToLocal = true;
        _controller.go(fallback);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _left) return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: Text(
                'KOSync: posição indisponível. Posição local preservada.',
              ),
            ),
          );
        });
        return;
      }
    }

    final returningToLocal = _returningToLocal;
    _returningToLocal = false;
    _place.value = place;
    _syncVolume();
    widget.onPlace?.call(place.anchor);
    if (place.navigation && !returningToLocal) {
      _navigated = true;
      widget.onNavigation?.call(place.anchor);
    }
  }

  Widget _positionLabel(BuildContext context, EpubViewportPlace? place) {
    if (place == null) return const SizedBox.shrink();
    final percent = '${(place.fraction * 100).floor()}%';
    final page = place.page;
    final theme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.book.chapterLabel(place.anchor.chapter),
          style: theme.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            Text(
              page == null ? percent : 'página ${page + 1} de ${place.pages}',
              style: theme.titleSmall,
              textAlign: TextAlign.center,
            ),
            if (page != null) Text(percent, style: theme.bodySmall),
          ],
        ),
      ],
    );
  }

  Widget _top(BuildContext context) => Material(
    elevation: 2,
    child: SafeArea(
      bottom: false,
      child: Row(
        children: [
          const BackButton(),
          const SizedBox(width: MiauSpacing.buttonGap),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: MiauSpacing.buttonGap),
          IconButton(
            tooltip: 'Capítulos',
            icon: const Icon(Icons.list_rounded),
            onPressed: _chapters,
          ),
          const SizedBox(width: MiauSpacing.buttonGap),
          IconButton(
            tooltip: 'Aparência',
            icon: const Icon(Icons.text_fields_rounded),
            onPressed: _appearance,
          ),
        ],
      ),
    ),
  );

  Widget _bottom(BuildContext context) => Material(
    elevation: 2,
    child: SafeArea(
      top: false,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Voltar',
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: () => _controller.turn(-1),
          ),
          const SizedBox(width: MiauSpacing.buttonGap),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: _place,
              builder: (context, place, _) => _positionLabel(context, place),
            ),
          ),
          const SizedBox(width: MiauSpacing.buttonGap),
          IconButton(
            tooltip: 'Avançar',
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: () => _controller.turn(1),
          ),
        ],
      ),
    ),
  );

  Future<void> _chapters() async {
    final chapters = widget.book.book.chapters;
    _overlayOpen = true;
    _syncVolume();
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView.builder(
        itemCount: chapters.length,
        itemBuilder: (context, i) => ListTile(
          selected: i == _place.value?.anchor.chapter,
          title: Text(widget.book.chapterLabel(i)),
          onTap: () => Navigator.of(context).pop(i),
        ),
      ),
    );
    if (!mounted) return;
    _overlayOpen = false;
    _syncVolume();
    if (chosen == null || _left) return;
    _controller.go((chapter: chosen, paragraph: 0, offset: 0));
    setState(() => _bars = false);
    _syncStatus();
  }

  Future<void> _appearance() async {
    _overlayOpen = true;
    _syncVolume();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      // The text stays visible, so each change can be judged as it happens.
      barrierColor: Colors.transparent,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height / 2,
        maxWidth: 640,
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          final c = _choices;
          void set({
            EpubViewportMode? mode,
            double? font,
            double? side,
            double? top,
            double? bottom,
            double? Function()? leading,
            bool? bookStyle,
            bool? justifyProse,
            bool? hyphenate,
            String? language,
            bool? showChapterPage,
            bool? showClock,
            bool? animateTurns,
            bool? volumeKeys,
            EpubViewportPaper? paper,
          }) {
            _change((
              mode: mode ?? c.mode,
              font: font ?? c.font,
              side: side ?? c.side,
              top: top ?? c.top,
              bottom: bottom ?? c.bottom,
              leading: leading == null ? c.leading : leading(),
              bookStyle: bookStyle ?? c.bookStyle,
              justifyProse: justifyProse ?? c.justifyProse,
              hyphenate: hyphenate ?? c.hyphenate,
              language: language ?? c.language,
              showChapterPage: showChapterPage ?? c.showChapterPage,
              showClock: showClock ?? c.showClock,
              animateTurns: animateTurns ?? c.animateTurns,
              volumeKeys: volumeKeys ?? c.volumeKeys,
              paper: paper ?? c.paper,
            ));
            refresh(() {});
          }

          Widget slider(
            String label,
            double value,
            double min,
            double max,
            int steps,
            ValueChanged<double> changed,
          ) => MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label),
                Slider(
                  min: min,
                  max: max,
                  divisions: steps,
                  value: math.min(max, math.max(min, value)),
                  onChanged: changed,
                ),
              ],
            ),
          );

          return SafeArea(
            child: ListView(
              key: const Key('epub-viewport-appearance-list'),
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Rolagem contínua'),
                  value: c.mode == EpubViewportMode.scroll,
                  onChanged: (on) => set(
                    mode: on ? EpubViewportMode.scroll : EpubViewportMode.pages,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Estilo do livro'),
                  subtitle: Text(
                    _missingFonts == 0
                        ? 'Fontes, cores e alinhamento originais'
                        : _fontNotice,
                  ),
                  value: c.bookStyle,
                  onChanged: (on) => set(bookStyle: on),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Texto justificado'),
                  subtitle: const Text(
                    'Alinha somente o corpo do texto, sem justificar títulos.',
                  ),
                  value: c.justifyProse,
                  onChanged: (on) => set(justifyProse: on),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Hifenização'),
                  subtitle: const Text(
                    'Usa o dicionário do aparelho, quando disponível. Sem download.',
                  ),
                  value: c.hyphenate,
                  onChanged: (on) => set(hyphenate: on),
                ),
                if (c.hyphenate)
                  DropdownButtonFormField<String>(
                    initialValue: c.language,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Idioma da hifenização',
                    ),
                    items: [
                      for (final item in epubViewportLanguages.entries)
                        DropdownMenuItem(
                          value: item.key,
                          child: Text(item.value),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) set(language: value);
                    },
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Capítulo e página no rodapé'),
                  value: c.showChapterPage,
                  onChanged: (on) => set(showChapterPage: on),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Relógio no canto superior'),
                  value: c.showClock,
                  onChanged: (on) => set(showClock: on),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Animação de virada'),
                  subtitle: const Text(
                    'Desative para virar por toque ou botão de imediato.',
                  ),
                  value: c.animateTurns,
                  onChanged: (on) => set(animateTurns: on),
                ),
                if (widget.volumeKeysAvailable)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Virar com botões de volume'),
                    subtitle: const Text(
                      'Volume − avança, volume + volta; fora do leitor, ajustam o som.',
                    ),
                    value: c.volumeKeys,
                    onChanged: (on) => set(volumeKeys: on),
                  ),
                slider(
                  'Tamanho da letra: ${c.font.round()}',
                  c.font,
                  14,
                  34,
                  20,
                  (v) => set(font: v),
                ),
                slider(
                  'Margens laterais: ${c.side.round()}',
                  c.side,
                  4,
                  52,
                  24,
                  (v) => set(side: v),
                ),
                slider(
                  'Margem superior: ${c.top.round()}',
                  c.top,
                  0,
                  56,
                  28,
                  (v) => set(top: v),
                ),
                slider(
                  'Margem inferior: ${c.bottom.round()}',
                  c.bottom,
                  0,
                  56,
                  28,
                  (v) => set(bottom: v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Espaço entre linhas do livro'),
                  value: c.leading == null,
                  onChanged: (own) => set(leading: () => own ? null : 1.65),
                ),
                if (c.leading case final leading?)
                  slider(
                    'Espaço entre linhas: ${leading.toStringAsFixed(2)}',
                    leading,
                    1.2,
                    2.2,
                    20,
                    (v) => set(leading: () => v),
                  ),
                Wrap(
                  spacing: MiauSpacing.buttonGap,
                  runSpacing: MiauSpacing.buttonGap,
                  children: [
                    for (final (paper, label) in const [
                      (EpubViewportPaper.app, 'Do app'),
                      (EpubViewportPaper.light, 'Claro'),
                      (EpubViewportPaper.sepia, 'Sépia'),
                      (EpubViewportPaper.dark, 'Escuro'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: c.paper == paper,
                        onSelected: (_) => set(paper: paper),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    _overlayOpen = false;
    _syncVolume();
  }
}

/// Minute updates are local to this small widget; the WebView and its
/// document receive no look, font, or position messages from the clock.
class _ReaderMinuteClock extends StatefulWidget {
  const _ReaderMinuteClock({required this.ink});
  final Color ink;

  @override
  State<_ReaderMinuteClock> createState() => _ReaderMinuteClockState();
}

class _ReaderMinuteClockState extends State<_ReaderMinuteClock>
    with WidgetsBindingObserver {
  TimeOfDay _time = TimeOfDay.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final now = DateTime.now();
    final next = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    _timer = Timer(next.difference(now), () {
      if (!mounted) return;
      setState(() => _time = TimeOfDay.now());
      _schedule();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() => _time = TimeOfDay.now());
      _schedule();
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Text(
      _time.format(context),
      key: const Key('epub-viewport-clock'),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: widget.ink),
      maxLines: 1,
    ),
  );
}

import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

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
  double? leading,
  bool bookStyle,
  EpubViewportPaper paper,
});

const EpubViewportChoices defaultEpubViewportChoices = (
  mode: EpubViewportMode.pages,
  font: 18,
  side: 18,
  leading: null,
  bookStyle: true,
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
    this.onChoices,
    this.changes,
    this.current,
    this.viewForTesting,
  });

  final String title;
  final EpubViewportBook book;
  final EpubAnchor initial;
  final EpubViewportChoices choices;
  final ValueChanged<EpubAnchor>? onPlace;
  final ValueChanged<EpubViewportChoices>? onChoices;

  /// Announces that the account or some attachment may have changed; [current]
  /// then tells whether this book is still the one to show.
  final Listenable? changes;
  final Future<bool> Function()? current;
  final Widget Function(ValueChanged<int> created)? viewForTesting;

  @override
  State<EpubViewportPage> createState() => _EpubViewportPageState();
}

class _EpubViewportPageState extends State<EpubViewportPage> {
  final _controller = EpubViewportController();
  final _place = ValueNotifier<EpubViewportPlace?>(null);
  late EpubViewportChoices _choices = widget.choices;
  bool _bars = false;
  int _missingFonts = 0;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_revalidate);
    // Something may have changed between the caller's check and this screen.
    unawaited(_revalidate());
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
    _place.dispose();
    super.dispose();
  }

  void _change(EpubViewportChoices next) {
    if (_left || next == _choices) return;
    setState(() => _choices = next);
    widget.onChoices?.call(next);
  }

  void _tap(Offset at) {
    final pages = _choices.mode == EpubViewportMode.pages;
    if (_bars || !pages || (at.dx >= .3 && at.dx <= .7)) {
      setState(() => _bars = !_bars);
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

  void _leave(bool result) {
    if (_left || !mounted) return;
    final route = ModalRoute.of(context);
    // Already closed by the person: there is nothing of ours left to pop.
    if (route == null || !route.isActive) return;
    _left = true;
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (ink, paper, dark) = _colors(theme);
    return Scaffold(
      backgroundColor: paper,
      // The bars float over the text: showing them never repaginates.
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            child: EpubViewportReader(
              book: widget.book,
              controller: _controller,
              initial: widget.initial,
              look: EpubViewportLook(
                mode: _choices.mode,
                font: _choices.font,
                side: _choices.side,
                leading: _choices.leading,
                bookStyle: _choices.bookStyle,
                ink: ink.toARGB32(),
                paper: paper.toARGB32() | 0xff000000,
                dark: dark,
              ),
              onPlace: (place) {
                if (_left) return;
                _place.value = place;
                widget.onPlace?.call(place.anchor);
              },
              onFonts: _fonts,
              onTap: _tap,
              onFailed: (_) => _leave(false),
              viewForTesting: widget.viewForTesting,
            ),
          ),
          if (_bars) ...[
            Align(alignment: Alignment.topCenter, child: _top(context)),
            Align(alignment: Alignment.bottomCenter, child: _bottom(context)),
          ],
        ],
      ),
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
              builder: (context, place, _) => Text(
                place == null
                    ? ''
                    : [
                        'Capítulo ${place.anchor.chapter + 1}',
                        if (place.page case final page?)
                          'página ${page + 1} de ${place.pages}',
                        '${(place.fraction * 100).floor()}%',
                      ].join(' · '),
                textAlign: TextAlign.center,
              ),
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
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView.builder(
        itemCount: chapters.length,
        itemBuilder: (context, i) => ListTile(
          selected: i == _place.value?.anchor.chapter,
          title: Text(
            chapters[i].title.isEmpty ? 'Capítulo ${i + 1}' : chapters[i].title,
          ),
          onTap: () => Navigator.of(context).pop(i),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    _controller.go((chapter: chosen, paragraph: 0, offset: 0));
    setState(() => _bars = false);
  }

  void _appearance() => showModalBottomSheet<void>(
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
          double? Function()? leading,
          bool? bookStyle,
          EpubViewportPaper? paper,
        }) {
          _change((
            mode: mode ?? c.mode,
            font: font ?? c.font,
            side: side ?? c.side,
            leading: leading == null ? c.leading : leading(),
            bookStyle: bookStyle ?? c.bookStyle,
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
}

import 'dart:async';
import 'package:flutter/material.dart';

/// Shared, accessible action icon; never inherits a dark foreground from
/// a different surface or a compact visual density.
class MiauFeedbackIcon extends StatelessWidget {
  const MiauFeedbackIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: Icon(icon, size: 24),
    style: IconButton.styleFrom(
      foregroundColor: color ?? Theme.of(context).colorScheme.onSurface,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.all(12),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.padded,
    ),
  );
}

/// The background and foreground are a matching Material color pair in every
/// palette. Narrow screens wrap controls below the message, not over it.
SnackBar miauActionSnackBar(
  BuildContext context, {
  required String message,
  FutureOr<void> Function()? onUndo,
  FutureOr<void> Function()? onShare,
  Duration duration = const Duration(seconds: 6),
  bool close = true,
}) {
  final colors = Theme.of(context).colorScheme;
  return SnackBar(
    backgroundColor: colors.surfaceContainerHighest,
    persist: false,
    showCloseIcon: false,
    duration: duration,
    content: Builder(
      builder: (context) {
        final foreground = Theme.of(context).colorScheme.onSurface;
        VoidCallback invoke(FutureOr<void> Function() callback) => () {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          unawaited(Future<void>.sync(callback));
        };
        final buttons = <Widget>[
          if (onShare != null)
            MiauFeedbackIcon(
              icon: Icons.share_outlined,
              tooltip: 'Compartilhar atividade',
              color: foreground,
              onPressed: invoke(onShare),
            ),
          if (onUndo != null)
            MiauFeedbackIcon(
              icon: Icons.undo_rounded,
              tooltip: 'Desfazer',
              color: foreground,
              onPressed: invoke(onUndo),
            ),
          if (close)
            MiauFeedbackIcon(
              icon: Icons.close_rounded,
              tooltip: 'Fechar aviso',
              color: foreground,
              onPressed: () => ScaffoldMessenger.of(context).hideCurrentSnackBar(),
            ),
        ];
        final actions = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < buttons.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              buttons[i],
            ],
          ],
        );
        final label = Text(message, style: TextStyle(color: foreground));
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = buttons.length * 48.0 + (buttons.length - 1).clamp(0, 3) * 8.0;
            final textScale = MediaQuery.textScalerOf(context).scale(16) / 16;
            if (buttons.isEmpty) return label;
            if (constraints.maxWidth < width + 120 * textScale) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label,
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerRight, child: actions),
                ],
              );
            }
            return Row(children: [
              Expanded(child: label),
              const SizedBox(width: 12),
              actions,
            ]);
          },
        );
      },
    ),
  );
}

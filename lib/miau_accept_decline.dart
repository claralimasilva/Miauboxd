// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_spacing.dart';

/// The one look of "Aceitar" / "Recusar" across the app: same size, same
/// styles, with the SDK gap between them and between lines.
class MiauAcceptDecline extends StatelessWidget {
  const MiauAcceptDecline({
    super.key,
    required this.onAccept,
    required this.onDecline,
    this.alignment = WrapAlignment.start,
  });

  final VoidCallback? onAccept, onDecline;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: MiauSpacing.buttonGap,
    runSpacing: MiauSpacing.buttonGap,
    alignment: alignment,
    children: [
      FilledButton(onPressed: onAccept, child: const Text('Aceitar')),
      OutlinedButton(onPressed: onDecline, child: const Text('Recusar')),
    ],
  );
}

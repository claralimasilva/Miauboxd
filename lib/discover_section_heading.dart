// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Shared heading for work, user and artist previews in Descobrir.
class DiscoverSectionHeading extends StatelessWidget {
  const DiscoverSectionHeading(this.label, {super.key, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final title = Text(label, style: Theme.of(context).textTheme.titleMedium);
    final action = trailing;
    if (action == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: title,
      );
    }
    // The button retains its normal Material tap target and wraps at large
    // font scales. Its maximum share prevents it from crowding out the title.
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(child: title),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * .4),
              child: action,
            ),
          ],
        ),
      ),
    );
  }
}

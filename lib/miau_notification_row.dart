// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Aligned notification row for the inbox tabs (Lançamentos, Comunidade, Juntos).
///
/// Reserves a uniform leading column (40 dp) and horizontal padding so icons
/// and avatars always leave titles, subtexts and dates starting on the same
/// left column, in light/dark themes, narrow screens and enlarged text.
class MiauNotificationRow extends StatelessWidget {
  const MiauNotificationRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.unread = false,
  });

  static const double leadingSlotWidth = 40;
  static const double horizontalPadding = 12;
  static const double titleGap = 12;

  final Widget leading;
  final Widget title;
  final Widget? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool unread;

  @override
  Widget build(BuildContext context) {
    final effectiveTrailing =
        trailing ??
        (unread
            ? Icon(
                Icons.circle,
                size: 9,
                color: Theme.of(context).colorScheme.primary,
              )
            : null);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: 4,
      ),
      minLeadingWidth: leadingSlotWidth,
      horizontalTitleGap: titleGap,
      leading: SizedBox(
        width: leadingSlotWidth,
        height: leadingSlotWidth,
        child: Center(child: leading),
      ),
      title: title,
      subtitle: subtitle,
      trailing: effectiveTrailing,
      onTap: onTap,
    );
  }
}

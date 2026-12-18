// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const socialAvatarColors = [
  Color(0xfff1c4d7),
  Color(0xffd9caee),
  Color(0xffbce1d7),
  Color(0xffc9daf5),
  Color(0xfff6deb8),
  Color(0xffe1d4c9),
];

class SocialAvatar extends StatelessWidget {
  const SocialAvatar({super.key, required this.index, this.radius = 22});

  final int index;
  final double radius;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: radius,
    backgroundColor: socialAvatarColors[index.clamp(0, 5).toInt()],
    child: ClipOval(
      child: Image.asset(
        'assets/icon.png',
        width: radius * 2,
        height: radius * 2,
        fit: BoxFit.cover,
        semanticLabel: 'Avatar Miau',
        errorBuilder: (_, _, _) => Icon(
          Icons.pets_rounded,
          size: radius,
          color: const Color(0xFF392B36),
        ),
      ),
    ),
  );
}

/// Large preview for the existing six built-in avatar choices.
class SocialAvatarSelector extends StatelessWidget {
  const SocialAvatarSelector({super.key, required this.index, this.onChanged});

  final int index;
  final ValueChanged<int>? onChanged;

  @override
  Widget build(BuildContext context) {
    final count = socialAvatarColors.length;
    final selected = index.clamp(0, count - 1).toInt();
    return Column(
      children: [
        const Text('Foto de perfil'),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Avatar anterior',
              onPressed: onChanged == null
                  ? null
                  : () => onChanged!((selected + count - 1) % count),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            const SizedBox(width: 12),
            SocialAvatar(index: selected, radius: 52),
            const SizedBox(width: 12),
            IconButton(
              tooltip: 'Próximo avatar',
              onPressed: onChanged == null
                  ? null
                  : () => onChanged!((selected + 1) % count),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          '${selected + 1} de $count',
          style: Theme.of(context).textTheme.labelMedium,
        ),
      ],
    );
  }
}

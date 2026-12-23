// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'social_profile_photo.dart';

const socialAvatarColors = [
  Color(0xfff1c4d7),
  Color(0xffd9caee),
  Color(0xffbce1d7),
  Color(0xffc9daf5),
  Color(0xfff6deb8),
  Color(0xffe1d4c9),
];

class SocialAvatar extends StatefulWidget {
  const SocialAvatar({
    super.key,
    required this.index,
    this.radius = 22,
    this.photoPng,
  });

  final int index;
  final double radius;
  final String? photoPng;

  @override
  State<SocialAvatar> createState() => _SocialAvatarState();
}

class _SocialAvatarState extends State<SocialAvatar> {
  late var _photo = decodeProfilePhoto(widget.photoPng);

  @override
  void didUpdateWidget(covariant SocialAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoPng != widget.photoPng) {
      _photo = decodeProfilePhoto(widget.photoPng);
    }
  }

  Widget _fallback() => Image.asset(
    'assets/icon.png',
    cacheWidth: 320,
    width: widget.radius * 2,
    height: widget.radius * 2,
    fit: BoxFit.cover,
    semanticLabel: 'Avatar Miau',
    errorBuilder: (_, _, _) => Icon(
      Icons.pets_rounded,
      size: widget.radius,
      color: const Color(0xFF392B36),
    ),
  );

  @override
  Widget build(BuildContext context) => CircleAvatar(
    radius: widget.radius,
    backgroundColor: socialAvatarColors[widget.index.clamp(0, 5).toInt()],
    child: ClipOval(
      child: _photo == null
          ? _fallback()
          : Image.memory(
              _photo!,
              width: widget.radius * 2,
              height: widget.radius * 2,
              fit: BoxFit.cover,
              semanticLabel: 'Foto de perfil',
              errorBuilder: (_, _, _) => _fallback(),
            ),
    ),
  );
}

/// Large preview for the existing six built-in avatar choices.
class SocialAvatarSelector extends StatelessWidget {
  const SocialAvatarSelector({
    super.key,
    required this.index,
    this.onChanged,
    this.photoPng,
  });

  final int index;
  final ValueChanged<int>? onChanged;
  final String? photoPng;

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
            SocialAvatar(index: selected, radius: 52, photoPng: photoPng),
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
          photoPng == null ? '${selected + 1} de $count' : 'Foto personalizada',
          style: Theme.of(context).textTheme.labelMedium,
        ),
      ],
    );
  }
}

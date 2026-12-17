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
        errorBuilder: (_, _, _) => Icon(Icons.pets_rounded, size: radius),
      ),
    ),
  );
}

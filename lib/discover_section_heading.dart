// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Shared heading for work, user and artist previews in Descobrir.
class DiscoverSectionHeading extends StatelessWidget {
  const DiscoverSectionHeading(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Text(label, style: Theme.of(context).textTheme.titleMedium),
  );
}

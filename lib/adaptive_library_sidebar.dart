// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

bool useSideNavigation(double width, {bool web = kIsWeb}) =>
    web && width >= 768;

class AdaptiveLibrarySidebar extends StatelessWidget {
  const AdaptiveLibrarySidebar({
    super.key,
    required this.width,
    required this.selectedIndex,
    required this.onSelected,
    required this.onSettings,
    required this.settingsSelected,
  });

  final double width;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback onSettings;
  final bool settingsSelected;

  static const destinations = [
    (Icons.home_outlined, 'Início'),
    (Icons.search_rounded, 'Descobrir'),
    (Icons.favorite_border_rounded, 'Lista'),
    (Icons.menu_book_rounded, 'Diário'),
    (Icons.person_outline_rounded, 'Perfil'),
  ];

  @override
  Widget build(BuildContext context) {
    final expanded = width >= 1100;
    final colors = Theme.of(context).colorScheme;
    Widget destination(
      IconData icon,
      String label,
      bool selected,
      VoidCallback onTap,
    ) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Tooltip(
          message: label,
          child: Material(
            color: selected ? colors.secondaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              child: Semantics(
                button: true,
                selected: selected,
                label: label,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 13,
                  ),
                  child: Row(
                    mainAxisAlignment: expanded
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      Icon(
                        icon,
                        color: selected
                            ? colors.onSecondaryContainer
                            : colors.onSurface,
                      ),
                      if (expanded) ...[
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            label,
                            style: TextStyle(
                              color: selected
                                  ? colors.onSecondaryContainer
                                  : colors.onSurface,
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      width: expanded ? 218 : 76,
      child: Material(
        color: colors.surface,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  for (var i = 0; i < destinations.length; i++)
                    destination(
                      destinations[i].$1,
                      destinations[i].$2,
                      selectedIndex == i,
                      () => onSelected(i),
                    ),
                ],
              ),
            ),
            destination(
              Icons.settings_outlined,
              'Ajustes',
              settingsSelected,
              onSettings,
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

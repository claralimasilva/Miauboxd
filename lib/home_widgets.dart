import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'library.dart';
import 'releases.dart';

const homeWidgetThemeKey = 'home_widget_theme';

Map<String, Object> homeWidgetSnapshot(
  Iterable<MediaEntry> entries,
  Iterable<EpisodeRelease> releases, {
  required String theme,
}) {
  final items = entries.toList();
  final active = items
      .where((item) => item.episodic && item.status == MediaStatus.active)
      .toList();
  final activeIds = active.map((item) => item.id).toSet();
  final ordered =
      releases.where((row) => activeIds.contains(row.entryId)).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
  return {
    'theme': theme,
    'episode': [
      for (final item in active)
        {
          'id': item.id,
          'title': item.title,
          'detail': 'Episódio ${item.nextUnwatched}',
        },
    ],
    'week': [
      for (final row in ordered)
        {
          'id': row.entryId,
          'title': row.title,
          'detail': row.episode,
          'at': row.at.millisecondsSinceEpoch,
        },
    ],
    'progress': [
      for (final item in items)
        {
          'id': item.id,
          'title': item.title,
          'detail': item.episodic
              ? '${item.progress}/${item.total > 0 ? item.total : "?"} episódios'
              : item.status == MediaStatus.completed
              ? 'Concluído'
              : 'Na biblioteca',
          'percent': item.status == MediaStatus.completed
              ? 100
              : item.total > 0
              ? (100 * item.progress / item.total).round().clamp(0, 100)
              : 0,
        },
    ],
    'achievements': [
      for (final item in items.where((item) => item.kind == MediaKind.game))
        if (item.steamAchievements != null || item.playStation.isNotEmpty)
          {
            'id': item.id,
            'title': item.title,
            'detail': item.steamAchievements != null
                ? '${item.steamUnlocked ?? 0}/${item.steamAchievements} conquistas'
                : item.playStation.values
                      .map(
                        (game) =>
                            '${game.platform}: ${game.progress == null ? "—" : "${game.progress}%"}',
                      )
                      .join(' · '),
            'percent':
                item.steamAchievements != null && item.steamAchievements! > 0
                ? (100 * (item.steamUnlocked ?? 0) / item.steamAchievements!)
                      .round()
                      .clamp(0, 100)
                : item.playStation.values
                      .fold<int>(
                        0,
                        (best, game) =>
                            (game.progress ?? 0) > best ? game.progress! : best,
                      )
                      .clamp(0, 100),
          },
    ],
  };
}

Future<void> publishHomeWidgets(
  Iterable<MediaEntry> entries,
  Iterable<EpisodeRelease> releases,
  SharedPreferences prefs,
) async {
  if (!Platform.isAndroid) return;
  try {
    await androidServices.invokeMethod<bool>('publishHomeWidgets', {
      'json': jsonEncode(
        homeWidgetSnapshot(
          entries,
          releases,
          theme: prefs.getString(homeWidgetThemeKey) ?? 'rose',
        ),
      ),
    });
  } catch (_) {
    // A launcher failure must never prevent saving the library.
  }
}

class HomeWidgetSettings extends StatefulWidget {
  const HomeWidgetSettings({
    super.key,
    required this.prefs,
    required this.onChanged,
  });
  final SharedPreferences prefs;
  final Future<void> Function() onChanged;

  @override
  State<HomeWidgetSettings> createState() => _HomeWidgetSettingsState();
}

class _HomeWidgetSettingsState extends State<HomeWidgetSettings> {
  bool busy = false;

  Future<void> select(String theme) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.prefs.setString(homeWidgetThemeKey, theme);
      await widget.onChanged();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Widgets Android',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Text(
            'Escolha o tema. Adicione os widgets pelo menu da tela inicial do Android.',
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final option in const {
                'rose': 'Rosinha',
                'lavender': 'Lavanda',
                'mint': 'Menta',
              }.entries)
                ChoiceChip(
                  label: Text(option.value),
                  selected:
                      (widget.prefs.getString(homeWidgetThemeKey) ?? 'rose') ==
                      option.key,
                  onSelected: busy ? null : (_) => select(option.key),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

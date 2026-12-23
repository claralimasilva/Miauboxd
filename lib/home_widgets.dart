import 'platform_support.dart';

import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'library.dart';
import 'episode_preview.dart';
import 'cache_store.dart';
import 'releases.dart';

const homeWidgetThemeKey = 'home_widget_theme';

/// The reading widget lives on the launcher, so keep private reading off it.
bool canShowBookInHomeWidget(MediaEntry item) =>
    item.kind == MediaKind.book &&
    item.status == MediaStatus.active &&
    !item.privateReview &&
    item.toJson()['bookFanfic'] != true;

int _mostRecentBookActivity(MediaEntry book) {
  var latest = 0;
  for (final event in book.history) {
    final time = event.at.millisecondsSinceEpoch;
    if (time > latest) latest = time;
  }
  return latest;
}

Map<String, Object>? _readingWidgetBook(Iterable<MediaEntry> items) {
  MediaEntry? selected;
  var latest = -1;
  for (final book in items.where(canShowBookInHomeWidget)) {
    final activity = _mostRecentBookActivity(book);
    if (activity > latest) {
      selected = book;
      latest = activity;
    }
  }
  final book = selected;
  if (book == null) return null;
  final percent = book.bookProgressPercent;
  return {
    'id': book.id,
    'title': book.title,
    'author': book.bookAuthor,
    'image': book.poster,
    'percent': ?percent,
    'detail': book.bookProgressLabel ?? 'Progresso não registrado',
  };
}

Map<String, Object> homeWidgetSnapshot(
  Iterable<MediaEntry> entries,
  Iterable<EpisodeRelease> releases, {
  required String theme,
  Map<String, EpisodeInfo> episodeImages = const {},
}) {
  final items = entries.toList();
  final byId = {for (final item in items.reversed) item.id: item};
  final active = items
      .where((item) => item.episodic && item.status == MediaStatus.active)
      .toList();
  final trackedReleaseIds = items
      .where(
        (item) =>
            item.episodic &&
            (item.status == MediaStatus.active ||
                item.status == MediaStatus.completed),
      )
      .map((item) => item.id)
      .toSet();
  final ordered =
      releases.where((row) => trackedReleaseIds.contains(row.entryId)).toList()
        ..sort((a, b) => a.at.compareTo(b.at));
  final reading = _readingWidgetBook(items);
  return {
    'theme': theme,
    'reading': ?reading,
    'episode': [
      for (final item in active)
        {
          'id': item.id,
          'title': item.title,
          'image': item.poster,
          'detail': 'Episódio ${item.nextUnwatched}',
          'episodeImage': episodeImages[item.id]?.image ?? '',
          'episodeTitle': episodeImages[item.id]?.title ?? '',
        },
    ],
    'week': [
      for (final row in ordered)
        {
          'id': row.entryId,
          'title': row.title,
          'image': byId[row.entryId]!.poster,
          'detail': row.episode,
          'at': row.at.millisecondsSinceEpoch,
        },
    ],
    'progress': [
      for (final item in items)
        {
          'id': item.id,
          'title': item.title,
          'image': item.poster,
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
            'image': item.poster,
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
  if (!isAndroidNative) return;
  try {
    final list = entries.toList();
    final images = <String, EpisodeInfo>{};
    final cache = EpisodeCache(prefs);
    final disk = await CacheStore.ready();
    for (final item in list.where(
      (item) => item.episodic && item.status == MediaStatus.active,
    )) {
      try {
        await disk?.episodeOnDisk(cache.key(item, item.nextUnwatched));
        final info = cache.read(item, item.nextUnwatched, stale: true);
        if (info != null) images[item.id] = info;
      } catch (_) {
        // A missing cached still falls back to the poster.
      }
    }
    await androidServices.invokeMethod<bool>('publishHomeWidgets', {
      'json': jsonEncode(
        homeWidgetSnapshot(
          list,
          releases,
          episodeImages: images,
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
            'Escolha o tema. Toque na engrenagem de cada widget na tela inicial para selecionar a obra.',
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

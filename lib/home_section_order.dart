// ignore_for_file: deprecated_member_use
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'game_completion.dart';
import 'library.dart';
import 'library_query.dart';

const homeCategoryLayoutKey = 'home_category_layout_v1';

/// A stable ordering persisted by enum name. Unknown/duplicate categories are
/// ignored; new categories appear at the end without editing saved settings.
class HomeCategoryLayout {
  HomeCategoryLayout({
    Iterable<MediaKind> order = const [],
    Iterable<MediaKind> hidden = const [],
  }) : order = List.unmodifiable({...order, ...MediaKind.values}),
       hidden = Set.unmodifiable(hidden);

  final List<MediaKind> order;
  final Set<MediaKind> hidden;

  List<MediaKind> get visible =>
      order.where((kind) => !hidden.contains(kind)).toList(growable: false);

  bool get isDefault =>
      hidden.isEmpty && order.indexed.every((pair) => pair.$1 == pair.$2.index);

  HomeCategoryLayout move(MediaKind kind, int direction) {
    final at = order.indexOf(kind);
    final to = at + direction;
    if (at < 0 || to < 0 || to >= order.length) return this;
    final next = order.toList()..removeAt(at);
    next.insert(to, kind);
    return HomeCategoryLayout(order: next, hidden: hidden);
  }

  HomeCategoryLayout setVisible(MediaKind kind, bool visible) {
    final next = hidden.toSet();
    if (visible) {
      next.remove(kind);
    } else {
      next.add(kind);
    }
    return HomeCategoryLayout(order: order, hidden: next);
  }
}

HomeCategoryLayout readHomeCategoryLayout(SharedPreferences prefs) {
  try {
    final raw = prefs.getString(homeCategoryLayoutKey);
    if (raw == null) return HomeCategoryLayout();
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic>) return HomeCategoryLayout();
    Iterable<MediaKind> readKinds(Object? value) sync* {
      if (value is! List) return;
      for (final name in value.whereType<String>()) {
        final kind = MediaKind.values
            .where((kind) => kind.name == name)
            .firstOrNull;
        if (kind != null) yield kind;
      }
    }

    return HomeCategoryLayout(
      order: readKinds(data['order']),
      hidden: readKinds(data['hidden']),
    );
  } on FormatException {
    return HomeCategoryLayout();
  } on TypeError {
    return HomeCategoryLayout();
  }
}

Future<bool> saveHomeCategoryLayout(
  SharedPreferences prefs,
  HomeCategoryLayout layout,
) {
  if (layout.isDefault) return prefs.remove(homeCategoryLayoutKey);
  return prefs.setString(
    homeCategoryLayoutKey,
    jsonEncode({
      'order': layout.order.map((kind) => kind.name).toList(),
      'hidden': [
        for (final kind in layout.order)
          if (layout.hidden.contains(kind)) kind.name,
      ],
    }),
  );
}

const homeCollapsedCategoriesKey = 'home_collapsed_categories_v1';
const homeComicsCollapsedKey = 'home_comics_collapsed_v1';
const homeComicsOrderKey = 'home_order_v1:comics';

Set<MediaKind> readHomeCollapsedCategories(SharedPreferences prefs) {
  try {
    final names = prefs.getStringList(homeCollapsedCategoriesKey) ?? const [];
    return {
      for (final kind in MediaKind.values)
        if (names.contains(kind.name)) kind,
    };
  } on TypeError {
    return {};
  }
}

Future<bool> setHomeCategoryCollapsed(
  SharedPreferences prefs,
  MediaKind category,
  bool collapsed,
) {
  final next = readHomeCollapsedCategories(prefs);
  if (collapsed) {
    next.add(category);
  } else {
    next.remove(category);
  }
  if (next.isEmpty) return prefs.remove(homeCollapsedCategoriesKey);
  return prefs.setStringList(homeCollapsedCategoriesKey, [
    for (final kind in MediaKind.values)
      if (next.contains(kind)) kind.name,
  ]);
}

class HomeSectionCollapseButton extends StatelessWidget {
  const HomeSectionCollapseButton({
    super.key,
    required this.title,
    required this.count,
    required this.collapsed,
    required this.onToggle,
  });

  final String title;
  final int count;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: collapsed ? 'Expandir $title' : 'Recolher $title',
    child: InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Flexible(
              child: Text(
                '$title ($count)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: 4),
            Icon(collapsed ? Icons.expand_more : Icons.expand_less),
          ],
        ),
      ),
    ),
  );
}

enum HomeOrder {
  original,
  recent,
  oldest,
  title,
  titleDescending,
  rating,
  release,
  watched,
  watchProgress,
  playtime,
  story,
  achievements,
  newestAdded,
}

List<HomeOrder> homeOrders(MediaKind kind) => [
  HomeOrder.original,
  HomeOrder.recent,
  HomeOrder.oldest,
  HomeOrder.title,
  HomeOrder.titleDescending,
  HomeOrder.rating,
  HomeOrder.release,
  if (kind == MediaKind.series || kind == MediaKind.anime) ...[
    HomeOrder.watched,
    HomeOrder.watchProgress,
  ],
  if (kind == MediaKind.game) ...[
    HomeOrder.playtime,
    HomeOrder.story,
    HomeOrder.achievements,
  ],
];

String homeOrderLabel(
  HomeOrder order,
  MediaKind kind, {
  bool wishlist = false,
}) => switch (order) {
  HomeOrder.original =>
    !wishlist && (kind == MediaKind.film || kind == MediaKind.book)
        ? 'Ordem de inclusão'
        : 'Ordem original',
  HomeOrder.recent =>
    kind == MediaKind.game
        ? 'Jogado mais recentemente'
        : kind == MediaKind.book && !wishlist
        ? 'Leitura mais recente'
        : 'Assistido mais recentemente',
  HomeOrder.oldest =>
    kind == MediaKind.game
        ? 'Jogado há mais tempo'
        : kind == MediaKind.book && !wishlist
        ? 'Leitura há mais tempo'
        : 'Assistido há mais tempo',
  HomeOrder.title => 'Ordem alfabética (A–Z)',
  HomeOrder.titleDescending => 'Ordem alfabética (Z–A)',
  HomeOrder.rating => 'Maior nota pessoal',
  HomeOrder.release => 'Lançamento mais recente',
  HomeOrder.watched => 'Mais episódios assistidos',
  HomeOrder.watchProgress => 'Maior progresso (%)',
  HomeOrder.playtime => 'Mais horas jogadas',
  HomeOrder.story => 'Mais avançado na história (%)',
  HomeOrder.achievements => 'Mais conquistas / troféus (%)',
  HomeOrder.newestAdded => 'Adições mais recentes',
};

String homeOrderKey(MediaKind kind) => 'home_order_v1:${kind.name}';

String wishlistOrderKey(bool game) =>
    'wishlist_order_v1:${game ? 'play' : 'watch'}';

List<HomeOrder> wishlistOrders(MediaKind kind) => [
  HomeOrder.original,
  HomeOrder.newestAdded,
  ...homeOrders(kind).where((order) => order != HomeOrder.original),
];

HomeOrder readWishlistOrder(SharedPreferences prefs, bool game) {
  final value = prefs.getString(wishlistOrderKey(game));
  return wishlistOrders(game ? MediaKind.game : MediaKind.series)
          .where((order) => order.name == value)
          .firstOrNull ??
      HomeOrder.original;
}

HomeOrder readHomeOrder(
  SharedPreferences prefs,
  MediaKind kind, {
  bool comics = false,
}) {
  final value = prefs.getString(
    comics ? homeComicsOrderKey : homeOrderKey(kind),
  );
  // Filmes e Livros reaproveitam os dois sentidos da sequência da biblioteca.
  // O enum já existe na Lista; as preferências de cada seção são independentes.
  if ((kind == MediaKind.film || kind == MediaKind.book) &&
      value == HomeOrder.newestAdded.name) {
    return HomeOrder.newestAdded;
  }
  return homeOrders(kind).where((order) => order.name == value).firstOrNull ??
      HomeOrder.original;
}

/// Manual sessions may overlap imported hours. Prefer the greatest recorded
/// total rather than adding duplicate time across sources or trophy sets.
int? homeGameMinutes(MediaEntry entry) {
  final values = [
    if (entry.steamMinutes != null && entry.steamMinutes! >= 0)
      entry.steamMinutes!,
    for (final game in entry.playStation.values)
      if (game.minutes != null && game.minutes! >= 0) game.minutes!,
    if (entry.history.any((r) => r.minutes != null && r.minutes! >= 0))
      entry.manualGameMinutes,
  ];
  return values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b);
}

num? _value(MediaEntry item, HomeOrder order) => switch (order) {
  HomeOrder.recent ||
  HomeOrder.oldest => lastLibraryActivity(item)?.millisecondsSinceEpoch,
  HomeOrder.rating => item.rating > 0 ? item.rating : null,
  HomeOrder.release => int.tryParse(item.releaseYear),
  HomeOrder.watched => item.watchedEpisodes.length,
  HomeOrder.watchProgress => item.total > 0 ? libraryProgress(item) : null,
  HomeOrder.playtime => homeGameMinutes(item),
  HomeOrder.story =>
    item.status == MediaStatus.completed ? 100 : item.gameStoryPercent,
  HomeOrder.achievements => gameAchievementPercent(item),
  _ => null,
};

List<MediaEntry> sortHomeEntries(
  Iterable<MediaEntry> entries,
  HomeOrder order,
) {
  final result = entries.toList();
  if (order == HomeOrder.original) return result;
  if (order == HomeOrder.newestAdded) return result.reversed.toList();
  final titles = {for (final entry in result) entry: entry.title.toLowerCase()};
  final values = {for (final entry in result) entry: _value(entry, order)};
  result.sort((a, b) {
    if (order != HomeOrder.title && order != HomeOrder.titleDescending) {
      final x = values[a], y = values[b];
      if (x == null && y != null) return 1;
      if (y == null && x != null) return -1;
      if (x != null && y != null) {
        final compared = order == HomeOrder.oldest
            ? x.compareTo(y)
            : y.compareTo(x);
        if (compared != 0) return compared;
      }
    }
    final title = titles[a]!.compareTo(titles[b]!);
    if (title != 0) return order == HomeOrder.titleDescending ? -title : title;
    return a.id.compareTo(b.id);
  });
  return result;
}

List<MediaEntry> sortHomeCategoryEntries(
  Iterable<MediaEntry> entries,
  HomeOrder order, {
  required bool prioritizePlannedFilms,
}) {
  final sorted = sortHomeEntries(entries, order);
  if (!prioritizePlannedFilms) return sorted;
  bool isPlannedFilm(MediaEntry item) =>
      item.kind == MediaKind.film && item.status == MediaStatus.planned;
  return [
    ...sorted.where(isPlannedFilm),
    ...sorted.where((item) => !isPlannedFilm(item)),
  ];
}

class HomeSectionOrderButton extends StatelessWidget {
  const HomeSectionOrderButton({
    super.key,
    required this.kind,
    required this.value,
    required this.onChanged,
    this.wishlist = false,
    this.tooltip,
  });
  final MediaKind kind;
  final HomeOrder value;
  final ValueChanged<HomeOrder> onChanged;
  final bool wishlist;
  final String? tooltip;

  bool get _toggleInclusion =>
      !wishlist && (kind == MediaKind.film || kind == MediaKind.book);

  bool get _inclusionSelected =>
      value == HomeOrder.original || value == HomeOrder.newestAdded;

  HomeOrder _menuSelection(HomeOrder order) {
    if (_toggleInclusion && order == HomeOrder.original) {
      return value == HomeOrder.original
          ? HomeOrder.newestAdded
          : HomeOrder.original;
    }
    return order;
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<HomeOrder>(
    tooltip:
        tooltip ??
        (wishlist
            ? (kind == MediaKind.game
                  ? 'Ordenar Quero jogar'
                  : kind == MediaKind.book
                  ? 'Ordenar Quero ler'
                  : 'Ordenar Quero assistir')
            : 'Ordenar ${switch (kind) {
                MediaKind.series => 'séries',
                MediaKind.film => 'filmes',
                MediaKind.anime => 'animes',
                MediaKind.game => 'jogos',
                MediaKind.book => 'livros',
              }}'),
    icon: Icon(
      value == HomeOrder.original
          ? Icons.filter_list_rounded
          : Icons.sort_rounded,
      color: value == HomeOrder.original
          ? null
          : Theme.of(context).colorScheme.primary,
    ),
    initialValue: _toggleInclusion && _inclusionSelected
        ? HomeOrder.original
        : value,
    onSelected: (order) => onChanged(_menuSelection(order)),
    itemBuilder: (_) => [
      for (final order in (wishlist ? wishlistOrders(kind) : homeOrders(kind)))
        CheckedPopupMenuItem<HomeOrder>(
          value: order,
          checked:
              order == value ||
              (_toggleInclusion &&
                  order == HomeOrder.original &&
                  _inclusionSelected),
          child: _toggleInclusion && order == HomeOrder.original
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(homeOrderLabel(order, kind)),
                    Text(
                      value == HomeOrder.newestAdded
                          ? 'Mais novas primeiro'
                          : 'Mais antigas primeiro',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                )
              : Text(
                  wishlist && order == HomeOrder.original
                      ? 'Ordem de inclusão'
                      : homeOrderLabel(order, kind, wishlist: wishlist),
                ),
        ),
    ],
  );
}

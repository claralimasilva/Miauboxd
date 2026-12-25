// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'app_failure.dart';
import 'cloud_backup.dart';
import 'discover_section_heading.dart';
import 'library.dart';
import 'social_avatar.dart';
import 'social_connections.dart';
import 'social_profile_view.dart';
import 'social_remote_library.dart';

const searchCategories = [
  'Todos',
  'Séries',
  'Filmes',
  'Animes',
  'Jogos',
  'Usuários',
  'Artistas',
  'Livros',
];
const usersSearchCategory = 5;
const artistsSearchCategory = 6;
const booksSearchCategory = 7;
const comicsSearchCategory = 8;

int workSearchCategory(MediaKind kind) =>
    kind == MediaKind.book ? booksSearchCategory : kind.index + 1;

MediaKind? searchCategoryWork(int category) => category == booksSearchCategory
    ? MediaKind.book
    : (category >= 1 && category <= 4 ? MediaKind.values[category - 1] : null);

int searchCategoryForQuery(String query, int current) =>
    query.trim().startsWith('@') ? usersSearchCategory : current;

String peopleSearchTerm(String query) =>
    query.trim().replaceFirst(RegExp(r'^@'), '');

bool canSearchPeople(String query) {
  final term = peopleSearchTerm(query);
  return term.length >= 3 &&
      term.length <= 50 &&
      RegExp(r'^[a-zA-Z0-9_À-ÖØ-öø-ÿ -]+$').hasMatch(term);
}

/// Compact theme-aware dropdown shared by the library and discovery.
class MiauCategorySelect<T> extends StatelessWidget {
  const MiauCategorySelect({
    super.key,
    required this.selected,
    required this.options,
    required this.onChanged,
    this.icons = const {},
    this.tooltip = 'Escolher categoria',
  });
  final T selected;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final Map<T, IconData> icons;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final menuWidth =
            constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 240.0;
        return PopupMenuButton<T>(
          tooltip: tooltip,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          elevation: 4,
          position: PopupMenuPosition.under,
          offset: const Offset(0, 6),
          constraints: BoxConstraints(minWidth: menuWidth, maxWidth: menuWidth),
          color: colors.surfaceContainerHigh,
          popUpAnimationStyle: AnimationStyle(
            duration: reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            reverseDuration: reducedMotion
                ? Duration.zero
                : const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
          ),
          onSelected: onChanged,
          itemBuilder: (_) => [
            for (final option in options.entries)
              PopupMenuItem<T>(
                value: option.key,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: option.key == selected
                        ? colors.secondaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        if (icons[option.key] case final icon?) ...[
                          Icon(
                            icon,
                            size: 19,
                            color: option.key == selected
                                ? colors.onSecondaryContainer
                                : colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(
                            option.value,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: option.key == selected
                                  ? colors.onSecondaryContainer
                                  : colors.onSurface,
                              fontWeight: option.key == selected
                                  ? FontWeight.w600
                                  : null,
                            ),
                          ),
                        ),
                        if (option.key == selected) ...[
                          const SizedBox(width: 8),
                          Icon(
                            Icons.check_rounded,
                            size: 19,
                            color: colors.primary,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    if (icons[selected] case final icon?) ...[
                      Icon(icon, size: 20, color: colors.onSecondaryContainer),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        options[selected] ?? 'Categorias',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSecondaryContainer,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: colors.onSecondaryContainer,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class MiauFilterButton extends StatelessWidget {
  const MiauFilterButton({
    super.key,
    required this.onPressed,
    this.active = false,
  });
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton.filledTonal(
      tooltip: 'Filtros',
      onPressed: onPressed,
      style: IconButton.styleFrom(
        backgroundColor: active
            ? colors.primaryContainer
            : colors.surfaceContainerHighest,
        foregroundColor: active
            ? colors.onPrimaryContainer
            : colors.onSurfaceVariant,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      icon: Icon(active ? Icons.filter_alt_rounded : Icons.tune_rounded),
    );
  }
}

class SearchCategoryBar extends StatelessWidget {
  const SearchCategoryBar({
    super.key,
    required this.selected,
    required this.onChanged,
    this.order,
    this.includeComics = false,
    this.onFilter,
    this.filtersActive = false,
  });
  final int selected;
  final ValueChanged<int> onChanged;
  final List<int>? order;
  final bool includeComics;
  final VoidCallback? onFilter;
  final bool filtersActive;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: MiauCategorySelect<int>(
          selected: selected,
          options: {
            for (final i in <int>{
              0,
              ...?order,
              1,
              2,
              3,
              4,
              booksSearchCategory,
              if (includeComics) comicsSearchCategory,
              usersSearchCategory,
              artistsSearchCategory,
            })
              if (i >= 0 && i < searchCategories.length)
                i: searchCategories[i]
              else if (includeComics && i == comicsSearchCategory)
                i: 'Quadrinhos',
          },
          icons: const {
            0: Icons.apps_rounded,
            1: Icons.tv_rounded,
            2: Icons.movie_outlined,
            3: Icons.animation_rounded,
            4: Icons.sports_esports_outlined,
            5: Icons.people_outline_rounded,
            6: Icons.person_outline_rounded,
            7: Icons.menu_book_outlined,
            comicsSearchCategory: Icons.auto_stories_outlined,
          },
          onChanged: onChanged,
        ),
      ),
      if (onFilter != null) ...[
        const SizedBox(width: 8),
        MiauFilterButton(onPressed: onFilter, active: filtersActive),
      ],
    ],
  );
}

/// Small, account-scoped, in-memory cache owned by the search screen.
class PeopleSearchCache {
  static const maxEntries = 8;
  static const ttl = Duration(minutes: 2);
  String? _user;
  int _revision = SocialConnections.revision;
  final _entries = <String, (DateTime, List<SocialPerson>, bool)>{};

  void bind(String? user) {
    if (user != _user ||
        user == null ||
        _revision != SocialConnections.revision) {
      _entries.clear();
      _user = user;
      _revision = SocialConnections.revision;
    }
  }

  (List<SocialPerson>, bool)? read(String term) {
    final entry = _entries.remove(term);
    if (entry == null || DateTime.now().difference(entry.$1) >= ttl) {
      return null;
    }
    _entries[term] = entry;
    return (entry.$2, entry.$3);
  }

  void store(String term, List<SocialPerson> rows, bool more) {
    if (_user == null) return;
    _entries.remove(term);
    _entries[term] = (DateTime.now(), List.unmodifiable(rows), more);
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void clear() => _entries.clear();
}

class SocialSearchResults extends StatefulWidget {
  const SocialSearchResults({
    super.key,
    required this.query,
    this.onOpen,
    this.onAccount,
    this.preview = false,
    this.onShowAll,
    this.onSelected,
    this.cache,
    this.clientFactory,
    this.active = true,
  });

  final String query;
  final SocialOpenWork? onOpen;
  final VoidCallback? onAccount;
  final bool preview;
  final VoidCallback? onShowAll;
  final VoidCallback? onSelected;
  final PeopleSearchCache? cache;
  final http.Client Function()? clientFactory;
  final bool active;

  @override
  State<SocialSearchResults> createState() => _SocialSearchResultsState();
}

class _SocialSearchResultsState extends State<SocialSearchResults> {
  late final _client = widget.clientFactory?.call() ?? http.Client();
  late final _cache = widget.cache ?? PeopleSearchCache();
  int _generation = 0;
  bool _busy = false;
  bool _needsAccount = false;
  bool _more = false;
  String? _error;
  String? _user;
  List<SocialPerson> _people = [];

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant SocialSearchResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) {
      _generation++;
      _people = [];
      _user = null;
      _more = false;
      _busy = false;
      return;
    }
    if (!oldWidget.active || oldWidget.query != widget.query) _load();
  }

  @override
  void dispose() {
    _generation++;
    _client.close();
    super.dispose();
  }

  Future<void> _load({
    bool append = false,
    bool force = false,
    bool retain = false,
  }) async {
    if (!widget.active || (append && _busy)) return;
    final request = ++_generation;
    final term = peopleSearchTerm(widget.query);
    setState(() {
      _busy = canSearchPeople(widget.query);
      _error = null;
      _needsAccount = false;
      if (!append && !retain) {
        _people = [];
        _more = false;
        _user = null;
      }
    });
    if (!_busy) return;
    try {
      final cloud = MiauCloud(_client);
      await cloud.readSession();
      if (!mounted || request != _generation) return;
      final user = cloud.userId;
      _cache.bind(user);
      if (user == null) {
        setState(() {
          _needsAccount = true;
          _people = [];
          _more = false;
          _user = null;
        });
        return;
      }
      if (retain && user != _user) {
        setState(() {
          _people = [];
          _more = false;
          _user = null;
        });
      }
      final cached = !append && !force ? _cache.read(term) : null;
      if (cached != null) {
        setState(() {
          _people = cached.$1;
          _more = cached.$2;
          _user = user;
        });
        return;
      }
      final rows = await SocialConnections(cloud).search(
        term,
        expectedUser: user,
        after: append && user == _user ? _people.lastOrNull?.username : null,
      );
      if (!mounted || request != _generation) return;
      if (!append) {
        _cache.store(term, rows, rows.length == SocialConnections.pageSize);
      }
      setState(() {
        _people = [if (append && _user == user) ..._people, ...rows];
        _user = user;
        _more = rows.length == SocialConnections.pageSize;
      });
    } catch (error) {
      if (mounted && request == _generation) {
        _cache.clear();
        setState(() {
          _people = [];
          _user = null;
          _more = false;
          _error = AppFailure.describe(error);
        });
      }
    } finally {
      if (mounted && request == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active || (widget.preview && !canSearchPeople(widget.query))) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.preview) const DiscoverSectionHeading('Usuários'),
        if (!canSearchPeople(widget.query))
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Digite pelo menos 3 caracteres do nome ou @usuário.'),
          ),
        if (_busy) const LinearProgressIndicator(),
        if (_needsAccount)
          TextButton(
            onPressed: widget.onAccount,
            child: const Text('Entre na Conta Miau para buscar usuários'),
          ),
        if (_error != null)
          TextButton(
            onPressed: _busy ? null : () => _load(force: true),
            child: Text('$_error — Tentar novamente'),
          ),
        if (canSearchPeople(widget.query) &&
            !_busy &&
            !_needsAccount &&
            _error == null &&
            _people.isEmpty)
          Padding(
            padding: widget.preview
                ? EdgeInsets.zero
                : const EdgeInsets.all(12),
            child: const Text('Nenhum usuário encontrado.'),
          ),
        for (final person in widget.preview ? _people.take(3) : _people)
          Card(
            key: ValueKey(person.id),
            child: ListTile(
              leading: SocialAvatar(index: person.avatar),
              title: Text(person.name),
              subtitle: Text('@${person.username}'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _user == null || _busy
                  ? null
                  : () async {
                      final user = _user!;
                      widget.onSelected?.call();
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => VisitorSocialProfilePage(
                            profileId: person.id,
                            expectedUser: user,
                            onOpen: widget.onOpen,
                          ),
                        ),
                      );
                      if (mounted) {
                        _cache.clear();
                        await _load(force: true, retain: true);
                      }
                    },
            ),
          ),
        if (widget.preview && (_people.length > 3 || _more))
          TextButton(
            onPressed: widget.onShowAll,
            child: const Text('Ver todos os usuários'),
          ),
        if (!widget.preview && _more)
          TextButton(
            onPressed: _busy ? null : () => _load(append: true),
            child: const Text('Carregar mais usuários'),
          ),
      ],
    );
  }
}

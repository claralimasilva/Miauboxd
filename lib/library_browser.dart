part of 'main.dart';

extension _LibraryBrowser on _LibraryScreenState {
  Future<void> openLibraryBrowser() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LibraryBrowserPage(
          entries: () => List.of(items),
          pinned: pinnedIds,
          onPin: (ids) async {
            final ok = await view.prefs.setStringList(
              'library_pinned_ids',
              ids.toList(),
            );
            if (ok) rebuild(() {});
            return ok;
          },
          onOpen: (item) => edit(item),
          onArtistFavoriteChanged: scheduleCloudBackup,
          onArtistCollection: saveArtistCollection,
          onArtistWork: openArtistWork,
          onAccount: () {
            Navigator.of(context).pop();
            toggleSettings(true);
          },
          onFavorite: (ids, value) async {
            if (savingProgress || !mounted) return false;
            final next = [
              for (final item in items)
                if (ids.contains(item.id))
                  (MediaEntry.fromJson(item.toJson())..favorite = value)
                else
                  item,
            ];
            return saveSteamLibrary(next);
          },
        ),
      ),
    );
  }
}

class LibraryBrowserPage extends StatefulWidget {
  const LibraryBrowserPage({
    super.key,
    required this.entries,
    required this.pinned,
    required this.onPin,
    required this.onOpen,
    required this.onFavorite,
    required this.onAccount,
    this.onArtistFavoriteChanged,
    this.onArtistCollection,
    this.onArtistWork,
  });

  final List<MediaEntry> Function() entries;
  final Set<String> pinned;
  final Future<bool> Function(Set<String>) onPin;
  final Future<void> Function(MediaEntry) onOpen;
  final Future<bool> Function(Set<String>, bool) onFavorite;
  final VoidCallback onAccount;
  final VoidCallback? onArtistFavoriteChanged;
  final ArtistCollectionSave? onArtistCollection;
  final Future<void> Function(MediaEntry)? onArtistWork;

  @override
  State<LibraryBrowserPage> createState() => _LibraryBrowserPageState();
}

class _LibraryBrowserPageState extends State<LibraryBrowserPage> {
  String query = '';
  String peopleQuery = '';
  final peopleCache = PeopleSearchCache();
  int searchCategory = 0;
  final searchField = TextEditingController();
  bool get usersOnly => searchCategory == usersSearchCategory;
  bool get artistsOnly => searchCategory == artistsSearchCategory;
  bool get externalOnly => usersOnly || artistsOnly;
  SearchIntentStore? intentStore;
  List<int> get intentOrder =>
      intentStore?.enabled == true && query.trim().isNotEmpty
      ? intentStore!.read().rank(query)
      : [1, 2, 3, 4, 7, 5, 6];

  @override
  void initState() {
    super.initState();
    currentSearchIntentStore().then((store) {
      if (mounted) setState(() => intentStore = store);
    });
  }

  Future<void> learnIntent(int category, String term) async {
    if (term.trim().isEmpty) return;
    final store = await currentSearchIntentStore();
    if (!mounted || store == null || store.scope != intentStore?.scope) return;
    await store.observe(term, category);
    if (mounted) setState(() {});
  }

  bool get mixedSearch =>
      searchCategory == 0 && !selecting && peopleQuery.trim().length >= 3;

  @override
  void dispose() {
    searchField.dispose();
    super.dispose();
  }

  void changeQuery(String value) {
    setState(() {
      query = value.trim();
      peopleQuery = query;
      _setCategory(searchCategoryForQuery(query, searchCategory));
      if (externalOnly) {
        selecting = false;
        selected.clear();
      }
    });
  }

  void changeCategory(int value) {
    setState(() {
      _setCategory(value);
      if (query.trim().startsWith('@') && !usersOnly) {
        query = '';
        searchField.clear();
      }
      peopleQuery = query;
      if (externalOnly) {
        selecting = false;
        selected.clear();
      }
    });
  }

  Widget peopleResults({bool preview = false}) => SocialSearchResults(
    key: const ValueKey('library-people-search'),
    query: peopleQuery,
    cache: peopleCache,
    onOpen: widget.onOpen,
    onAccount: widget.onAccount,
    preview: preview,
    onShowAll: () => changeCategory(usersSearchCategory),
    onSelected: () => unawaited(learnIntent(usersSearchCategory, peopleQuery)),
  );

  Widget artistResults({bool preview = false}) => ArtistSearchResults(
    key: const ValueKey('library-artist-search'),
    query: peopleQuery,
    preview: preview,
    onShowAll: () => changeCategory(artistsSearchCategory),
    onFavoriteChanged: widget.onArtistFavoriteChanged,
    onOpenWork: widget.onArtistWork,
    onAddToCollection: widget.onArtistCollection,
    onSelected: () =>
        unawaited(learnIntent(artistsSearchCategory, peopleQuery)),
  );
  String? genre;
  String? year;
  double? rating;
  int? minutes;
  MediaStatus? status;

  void _setCategory(int value) {
    if (searchCategory == value) return;
    searchCategory = value;
    genre = null;
    year = null;
    minutes = null;
    status = null;
  }

  String _statusLabel(MediaStatus value, MediaKind? kind) => kind != null
      ? statusLabel(kind, value)
      : switch (value) {
          MediaStatus.planned => 'Quero começar',
          MediaStatus.active => 'Em progresso',
          MediaStatus.completed => 'Concluído',
          MediaStatus.paused => 'Pausado',
          MediaStatus.dropped => 'Abandonado',
          MediaStatus.notGame => 'Não é um jogo',
        };
  LibrarySort sort = LibrarySort.title;
  int layout = 0;
  bool expanded = false;
  bool selecting = false;
  bool busy = false;
  final selected = <String>{};
  late Set<String> pinned = {...widget.pinned};

  Future<void> changePins(Set<String> ids, bool value) async {
    final next = {...pinned};
    if (value) {
      next.addAll(ids);
    } else {
      next.removeAll(ids);
    }
    await perform(() async {
      final ok = await widget.onPin(next);
      if (ok && mounted) setState(() => pinned = next);
      return ok;
    });
  }

  Future<void> perform(Future<bool> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final ok = await action();
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar.')),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget favoriteButton(MediaEntry item) => IconButton(
    tooltip: item.favorite ? 'Desfavoritar' : 'Favoritar',
    color: item.favorite ? Theme.of(context).colorScheme.primary : null,
    icon: Icon(
      item.favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
    ),
    onPressed: busy
        ? null
        : () => perform(() => widget.onFavorite({item.id}, !item.favorite)),
  );

  Widget _actionLegend(IconData icon, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 16),
      const SizedBox(width: 4),
      Flexible(
        child: Text(label, style: Theme.of(context).textTheme.bodySmall),
      ),
    ],
  );

  void toggle(String id) => setState(() {
    if (!selected.add(id)) selected.remove(id);
  });

  Future<void> open(MediaEntry item) async {
    if (selecting) {
      toggle(item.id);
      return;
    }
    if (query.trim().isNotEmpty) {
      await learnIntent(workSearchCategory(item.kind), query);
    }
    if (!mounted) return;
    await widget.onOpen(item);
    if (mounted) setState(() {});
  }

  Widget filter<T>(
    String label,
    T? value,
    List<T> values,
    String Function(T) display,
    ValueChanged<T?> changed,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MiauSpacing.buttonGap),
      child: DropdownButtonFormField<T>(
        key: ValueKey((searchCategory, label, value)),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          DropdownMenuItem<T>(child: const Text('Todos')),
          for (final option in values)
            DropdownMenuItem(value: option, child: Text(display(option))),
        ],
        onChanged: changed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries();
    final kind = searchCategoryWork(searchCategory);
    final scoped = kind == null
        ? entries
        : entries.where((item) => item.kind == kind).toList();
    final genres = scoped.expand((item) => item.genres).toSet().toList()
      ..sort();
    final years =
        scoped
            .map((item) => item.releaseYear)
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final statuses = libraryBrowserStatuses(kind);
    final showDuration = libraryBrowserSupportsDuration(kind);
    final activeGenre = genres.contains(genre) ? genre : null;
    final activeYear = years.contains(year) ? year : null;
    final activeStatus = statuses.contains(status) ? status : null;
    final visible = queryLibrary(
      scoped,
      query: query,
      genre: activeGenre,
      year: activeYear,
      minimumRating: rating,
      maximumMinutes: showDuration ? minutes : null,
      status: activeStatus,
      sort: sort,
    );
    final planned = visible
        .where((item) => item.status == MediaStatus.planned)
        .toList();
    final wideFilters =
        useSideNavigation(MediaQuery.sizeOf(context).width) &&
        MediaQuery.sizeOf(context).width >= 1000 &&
        !externalOnly;
    Widget filters() => ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      children: [
        filter<String>(
          'Gênero',
          activeGenre,
          genres,
          (v) => v,
          (v) => setState(() => genre = v),
        ),
        filter<String>(
          'Ano',
          activeYear,
          years,
          (v) => v,
          (v) => setState(() => year = v),
        ),
        filter<double>(
          'Nota mínima',
          rating,
          [1, 2, 3, 4, 5],
          (v) => v.toString(),
          (v) => setState(() => rating = v),
        ),
        filter<MediaStatus>(
          'Status',
          activeStatus,
          statuses,
          (v) => _statusLabel(v, kind),
          (v) => setState(() => status = v),
        ),
        if (showDuration)
          filter<int>(
            'Duração máxima',
            minutes,
            [30, 60, 90, 120, 180],
            (v) => '$v min',
            (v) => setState(() => minutes = v),
          ),
      ],
    );

    final titleStyle = Theme.of(context).textTheme.bodyMedium;
    final measure = TextPainter(
      text: TextSpan(text: 'M\nM', style: titleStyle),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
    )..layout();
    final titleHeight = measure.height;
    measure.dispose();
    return Scaffold(
      appBar: AppBar(
        title: Text(selecting ? '${selected.length} selecionados' : 'Buscar'),
        actions: [
          if (!externalOnly)
            IconButton(
              tooltip: selecting ? 'Cancelar seleção' : 'Selecionar obras',
              onPressed: busy
                  ? null
                  : () => setState(() {
                      selecting = !selecting;
                      selected.clear();
                    }),
              icon: Icon(selecting ? Icons.close : Icons.checklist_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: searchField,
              textInputAction: TextInputAction.search,
              onSubmitted: changeQuery,
              decoration: InputDecoration(
                labelText: 'Buscar obras, artistas ou @usuário',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: 'Pesquisar',
                  onPressed: () {
                    FocusScope.of(context).unfocus();
                    changeQuery(searchField.text);
                  },
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SearchCategoryBar(
              selected: searchCategory,
              onChanged: changeCategory,
              order: intentOrder,
              onFilter: externalOnly
                  ? null
                  : () => setState(() => expanded = !expanded),
              filtersActive: expanded,
            ),
          ),
          const SizedBox(height: 8),
          if (!externalOnly) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: MiauSpacing.buttonGap,
                runSpacing: MiauSpacing.buttonGap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Constrain the expanded dropdown even with 200% text.
                  SizedBox(
                    width: min(220.0, MediaQuery.sizeOf(context).width - 40),
                    child: DropdownButton<LibrarySort>(
                      isExpanded: true,
                      value: sort,
                      items: [
                        for (final option in LibrarySort.values)
                          DropdownMenuItem(
                            value: option,
                            child: Text(
                              switch (option) {
                                LibrarySort.title => 'Título',
                                LibrarySort.rating => 'Nota',
                                LibrarySort.activity => 'Atividade recente',
                                LibrarySort.progress => 'Progresso',
                              },
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) setState(() => sort = value);
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: 'Alternar visualização',
                    onPressed: () => setState(() => layout = (layout + 1) % 3),
                    icon: Icon(
                      [
                        Icons.view_list,
                        Icons.grid_view,
                        Icons.view_agenda,
                      ][layout],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Sortear obra da lista',
                    onPressed: planned.isEmpty || busy || selecting
                        ? null
                        : () async {
                            final item =
                                planned[Random().nextInt(planned.length)];
                            await showDialog<void>(
                              context: context,
                              builder: (dialogContext) => AlertDialog(
                                title: const Text('Obra sorteada'),
                                content: Text(item.title),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext),
                                    child: const Text('Fechar'),
                                  ),
                                ],
                              ),
                            );
                          },
                    icon: const Icon(Icons.shuffle_rounded),
                  ),
                ],
              ),
            ),
            if (!selecting && visible.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _actionLegend(Icons.favorite_border_rounded, 'Favoritar'),
                    _actionLegend(Icons.push_pin_outlined, 'Fixar no Início'),
                  ],
                ),
              ),
            if (expanded && !wideFilters) Flexible(child: filters()),
            if (selecting)
              Wrap(
                spacing: MiauSpacing.buttonGap,
                runSpacing: MiauSpacing.buttonGap,
                children: [
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(
                            () => selected.addAll(visible.map((e) => e.id)),
                          ),
                    child: const Text('Selecionar visíveis'),
                  ),
                  TextButton(
                    onPressed: busy || selected.isEmpty
                        ? null
                        : () => perform(
                            () => widget.onFavorite({...selected}, true),
                          ),
                    child: const Text('Favoritar'),
                  ),
                  TextButton(
                    onPressed: busy || selected.isEmpty
                        ? null
                        : () => perform(
                            () => widget.onFavorite({...selected}, false),
                          ),
                    child: const Text('Desfavoritar'),
                  ),
                  TextButton(
                    onPressed: busy || selected.isEmpty
                        ? null
                        : () => changePins({...selected}, true),
                    child: const Text('Fixar'),
                  ),
                  TextButton(
                    onPressed: busy || selected.isEmpty
                        ? null
                        : () => changePins({...selected}, false),
                    child: const Text('Desafixar'),
                  ),
                ],
              ),
            if (busy) const LinearProgressIndicator(),
          ],
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (expanded && wideFilters)
                  SizedBox(width: 260, child: filters()),
                Expanded(
                  child: usersOnly
                      ? ListView(
                          padding: const EdgeInsets.all(16),
                          children: [peopleResults()],
                        )
                      : artistsOnly
                      ? ListView(
                          padding: const EdgeInsets.all(16),
                          children: [artistResults()],
                        )
                      : visible.isEmpty && !mixedSearch
                      ? const Center(child: Text('Nenhuma obra encontrada.'))
                      : layout == 1 && !mixedSearch
                      ? LayoutBuilder(
                          builder: (context, constraints) => GridView.builder(
                            padding: const EdgeInsets.all(12),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: max(
                                    1,
                                    (constraints.maxWidth - 16) ~/ 132,
                                  ),
                                  mainAxisExtent: 212 + titleHeight,
                                  crossAxisSpacing: 8,
                                  mainAxisSpacing: 8,
                                ),
                            itemCount: visible.length,
                            itemBuilder: (_, i) {
                              final item = visible[i];
                              return Card(
                                margin: EdgeInsets.zero,
                                child: InkWell(
                                  onTap: busy ? null : () => open(item),
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      4,
                                      8,
                                      4,
                                      8,
                                    ),
                                    child: Column(
                                      children: [
                                        MediaPoster(
                                          url: item.poster,
                                          height: 132,
                                          kind: item.kind,
                                        ),
                                        const SizedBox(height: 8),
                                        SizedBox(
                                          height: titleHeight,
                                          width: double.infinity,
                                          child: Text(
                                            item.title,
                                            style: titleStyle,
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const Spacer(),
                                        if (selecting)
                                          SizedBox(
                                            height: 48,
                                            child: Icon(
                                              selected.contains(item.id)
                                                  ? Icons.check_box
                                                  : Icons
                                                        .check_box_outline_blank,
                                            ),
                                          )
                                        else
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              favoriteButton(item),
                                              IconButton(
                                                tooltip:
                                                    pinned.contains(item.id)
                                                    ? 'Desafixar'
                                                    : 'Fixar no Início',
                                                onPressed: busy
                                                    ? null
                                                    : () => changePins(
                                                        {item.id},
                                                        !pinned.contains(
                                                          item.id,
                                                        ),
                                                      ),
                                                icon: Icon(
                                                  pinned.contains(item.id)
                                                      ? Icons.push_pin
                                                      : Icons.push_pin_outlined,
                                                ),
                                              ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          itemCount: visible.length + (mixedSearch ? 1 : 0),
                          itemBuilder: (_, i) {
                            if (mixedSearch && i == 0) {
                              return Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final category in intentOrder)
                                      if (category == usersSearchCategory)
                                        peopleResults(preview: true)
                                      else if (category ==
                                          artistsSearchCategory)
                                        artistResults(preview: true),
                                    const SizedBox(height: 12),
                                    Text(
                                      'Obras',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                    if (visible.isEmpty)
                                      const Text('Nenhuma obra encontrada.'),
                                  ],
                                ),
                              );
                            }
                            final item = visible[i - (mixedSearch ? 1 : 0)];
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                dense: layout == 2,
                                leading: selecting
                                    ? Checkbox(
                                        value: selected.contains(item.id),
                                        onChanged: busy
                                            ? null
                                            : (_) => toggle(item.id),
                                      )
                                    : MediaPoster(
                                        url: item.poster,
                                        height: layout == 2 ? 36 : 56,
                                        kind: item.kind,
                                      ),
                                title: Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle:
                                    layout == 2 ||
                                        (item.releaseYear.isEmpty &&
                                            item.rating <= 0)
                                    ? null
                                    : Wrap(
                                        spacing: 6,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          if (item.releaseYear.isNotEmpty)
                                            Text(item.releaseYear),
                                          if (item.rating > 0) ...[
                                            const Icon(
                                              Icons.star_rounded,
                                              size: 16,
                                              color: Color(0xFFE5AB20),
                                            ),
                                            Text(
                                              item.rating.toStringAsFixed(1),
                                            ),
                                          ],
                                        ],
                                      ),
                                trailing: selecting
                                    ? null
                                    : Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          favoriteButton(item),
                                          IconButton(
                                            tooltip: pinned.contains(item.id)
                                                ? 'Desafixar'
                                                : 'Fixar no Início',
                                            onPressed: busy
                                                ? null
                                                : () => changePins({
                                                    item.id,
                                                  }, !pinned.contains(item.id)),
                                            icon: Icon(
                                              pinned.contains(item.id)
                                                  ? Icons.push_pin
                                                  : Icons.push_pin_outlined,
                                            ),
                                          ),
                                        ],
                                      ),
                                onTap: busy ? null : () => open(item),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

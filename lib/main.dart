import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uicons_regular_rounded/uicons_regular_rounded.dart';
import 'package:url_launcher/url_launcher.dart';

import 'library.dart';
import 'game_details_cache.dart';
import 'library_store.dart';
import 'igdb_panel.dart';
import 'steam_page.dart';
import 'steam.dart';
import 'playstation.dart';
import 'psn_session.dart';
import 'playstation_page.dart';
import 'package:http/http.dart' as http;
import 'app_updater.dart';
import 'release_calendar.dart';
import 'releases.dart';
import 'statistics_page.dart';
import 'statistics.dart';
import 'share_card.dart';
import 'episode_preview.dart';
import 'api_cache.dart';
import 'catalog.dart';
import 'episode_list.dart';
import 'episode_confirmation.dart';
import 'catalog_screen.dart';
import 'rating_stars.dart';
import 'android_services_panel.dart';
import 'backup_panel.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  try {
    final store = await LibraryStore.open(prefs);
    final entries = await store.read();
    runApp(MiauboxdApp(prefs: prefs, store: store, initialEntries: entries));
  } catch (_) {
    // Never open an empty library after a failed migration or database read.
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Não foi possível abrir a biblioteca. Seus dados anteriores foram preservados. Feche e abra o aplicativo para tentar novamente.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum MiauPalette { original, neutral }

class MiauboxdApp extends StatefulWidget {
  const MiauboxdApp({
    super.key,
    required this.prefs,
    this.store,
    this.initialEntries,
  });
  final LibraryStore? store;
  final List<MediaEntry>? initialEntries;

  final SharedPreferences prefs;

  @override
  State<MiauboxdApp> createState() => _MiauboxdAppState();

  ThemeData theme(
    Brightness brightness, {
    MiauPalette palette = MiauPalette.original,
  }) {
    final neutral = palette == MiauPalette.neutral;
    final base = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: neutral ? const Color(0xFF527A78) : const Color(0xFFC0447B),
        brightness: brightness,
      ),
      scaffoldBackgroundColor: brightness == Brightness.light
          ? (neutral ? const Color(0xFFF3F6F5) : const Color(0xFFFFF3F7))
          : (neutral ? const Color(0xFF151B1C) : const Color(0xFF191419)),
      useMaterial3: true,
      fontFamily: 'Nunito',
      cardTheme: CardThemeData(
        color: brightness == Brightness.light
            ? Colors.white
            : (neutral ? const Color(0xFF253031) : const Color(0xFF302630)),
        surfaceTintColor: Colors.transparent,
        shadowColor:
            (neutral ? const Color(0xFF233D3D) : const Color(0xFF482638))
                .withValues(alpha: .12),
        elevation: 1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      iconTheme: const IconThemeData(size: 22),
      bottomSheetTheme: const BottomSheetThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        showDragHandle: true,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: MiauSlideTransitions(),
          TargetPlatform.iOS: MiauSlideTransitions(),
        },
      ),
    );
    final text = base.textTheme;
    return base.copyWith(
      navigationBarTheme: NavigationBarThemeData(
        labelTextStyle: WidgetStatePropertyAll(
          text.labelMedium?.copyWith(
            fontFamily: 'Nunito',
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      textTheme: text.copyWith(
        displayLarge: text.displayLarge?.copyWith(fontFamily: 'Fredoka'),
        displayMedium: text.displayMedium?.copyWith(fontFamily: 'Fredoka'),
        displaySmall: text.displaySmall?.copyWith(fontFamily: 'Fredoka'),
        headlineLarge: text.headlineLarge?.copyWith(fontFamily: 'Fredoka'),
        headlineMedium: text.headlineMedium?.copyWith(fontFamily: 'Fredoka'),
        headlineSmall: text.headlineSmall?.copyWith(fontFamily: 'Fredoka'),
        titleLarge: text.titleLarge?.copyWith(fontFamily: 'Fredoka'),
        titleMedium: text.titleMedium?.copyWith(fontFamily: 'Fredoka'),
        titleSmall: text.titleSmall?.copyWith(fontFamily: 'Fredoka'),
      ),
    );
  }
}

class _MiauboxdAppState extends State<MiauboxdApp> {
  late ThemeMode mode = ThemeMode.values.firstWhere(
    (value) => value.name == widget.prefs.getString('theme_mode'),
    orElse: () => ThemeMode.system,
  );

  late MiauPalette palette = MiauPalette.values.firstWhere(
    (value) => value.name == widget.prefs.getString('miau_palette'),
    orElse: () => MiauPalette.original,
  );

  Future<void> changePalette(MiauPalette value) async {
    setState(() => palette = value);
    await widget.prefs.setString('miau_palette', value.name);
  }

  Future<void> changeTheme(ThemeMode value) async {
    setState(() => mode = value);
    await widget.prefs.setString('theme_mode', value.name);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Miauboxd',
    debugShowCheckedModeBanner: false,
    theme: widget.theme(Brightness.light, palette: palette),
    darkTheme: widget.theme(Brightness.dark, palette: palette),
    themeMode: mode,
    home: LibraryScreen(
      prefs: widget.prefs,
      store: widget.store,
      initialEntries: widget.initialEntries,
      themeMode: mode,
      onThemeChanged: changeTheme,
      palette: palette,
      onPaletteChanged: changePalette,
    ),
  );
}

const kinds = ['Séries', 'Filmes', 'Animes', 'Jogos'];
String statusLabel(MediaKind kind, MediaStatus status) {
  final game = kind == MediaKind.game;
  return switch (status) {
    MediaStatus.planned => game ? 'Quero jogar' : 'Quero assistir',
    MediaStatus.active => game ? 'Jogando' : 'Assistindo',
    MediaStatus.completed => game ? 'Concluído' : 'Assistido',
    MediaStatus.paused => 'Pausado',
    MediaStatus.dropped => 'Abandonado',
  };
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.prefs,
    this.store,
    this.initialEntries,
    this.themeMode = ThemeMode.system,
    this.onThemeChanged,
    this.palette = MiauPalette.original,
    this.onPaletteChanged,
  });

  final SharedPreferences prefs;
  final LibraryStore? store;
  final List<MediaEntry>? initialEntries;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode>? onThemeChanged;
  final MiauPalette palette;
  final ValueChanged<MiauPalette>? onPaletteChanged;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with WidgetsBindingObserver {
  late final ReleaseCalendarController calendar;
  DateTime? lastRefresh;

  void calendarChanged() {
    if (mounted) setState(() {});
  }

  void refreshCalendar({bool force = false}) {
    if (!Platform.isAndroid || !mounted || calendar.busy) return;
    final now = DateTime.now();
    if (force ||
        lastRefresh == null ||
        now.difference(lastRefresh!) > const Duration(minutes: 30)) {
      lastRefresh = now;
      calendar.refresh(items);
    }
  }

  Future<void> openReleaseNotification() async {
    if (!Platform.isAndroid || !mounted) return;
    try {
      final id = await androidServices.invokeMethod<String>(
        'consumeReleaseEntry',
      );
      if (!mounted || id == null) return;
      for (final item in items) {
        if (item.id == id) {
          if (item.episodic && item.status == MediaStatus.active) {
            await openHomeEpisode(item);
          } else {
            await edit(item);
          }
          break;
        }
      }
    } catch (_) {
      // No native release link available.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refreshCalendar();
      syncSteamOnOpen();
      syncPlayStationOnOpen();
      openReleaseNotification();
    }
  }

  Future<void> openCalendar() async {
    refreshCalendar(force: true);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => ReleaseCalendarPage(
          controller: calendar,
          entries: items,
          onOpen: (entry) => edit(entry),
        ),
      ),
    );
  }

  late final List<MediaEntry> items;
  int tab = 0;
  final pages = PageController();
  final searchController = TextEditingController();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isAndroid) androidServices.setMethodCallHandler(null);
    calendar.removeListener(calendarChanged);
    calendar.dispose();
    pages.dispose();
    searchController.dispose();
    super.dispose();
  }

  void selectTab(int value) {
    if (revealedId != null) setState(() => revealedId = null);
    if (MediaQuery.disableAnimationsOf(context)) {
      pages.jumpToPage(value);
    } else {
      pages.animateToPage(
        value,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      );
    }
  }

  MediaKind kind = MediaKind.series;
  final categoryFilters = <int, Set<MediaKind>>{};
  final gamePlatformFilters = <int, GamePlatformFilter>{};
  Set<MediaKind> filtersFor(int page) =>
      categoryFilters.putIfAbsent(page, () => <MediaKind>{});
  MediaKind? singleCategory(int page) =>
      filtersFor(page).length == 1 ? filtersFor(page).single : null;
  final favoriteTabs = <int>{};
  final favoriteCategories = <int, String>{};
  late final Set<String> diaryOpen;
  final diaryHistoryExpanded = <MediaKind>{};
  final episodeRuntimes = <String, int>{};
  String? revealedId;
  double cardDrag = 0;
  bool savingProgress = false;
  String? confirmingEpisodeId;
  String query = '';

  @override
  void initState() {
    super.initState();
    final original =
        widget.initialEntries ??
        decodeLibrary(widget.prefs.getString('library_v1') ?? '[]');
    items = separateGameAccounts(original);
    calendar = ReleaseCalendarController(widget.prefs)..restore();
    calendar.addListener(calendarChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (Platform.isAndroid) {
        androidServices.setMethodCallHandler((call) async {
          if (call.method == 'releaseOpened') await openReleaseNotification();
        });
      }
      if (items.length != original.length) {
        writeLibrary(items);
      }
      calendar.schedule(items);
      refreshCalendar(force: true);
      syncSteamOnOpen();
      syncPlayStationOnOpen();
      openReleaseNotification();
    });
    diaryOpen =
        (widget.prefs.getStringList('diary_open_sections') ?? ['history'])
            .toSet();
  }

  bool syncingSteam = false;
  DateTime? steamAttempt;

  Future<void> syncSteamOnOpen({bool force = false}) async {
    if (!Platform.isAndroid || syncingSteam || !mounted || savingProgress) {
      return;
    }
    final last = widget.prefs.getInt('steam_last_sync') ?? 0;
    if (!force &&
        DateTime.now().millisecondsSinceEpoch - last <
            const Duration(hours: 12).inMilliseconds) {
      return;
    }
    if (!items.any((entry) => entry.steamAppId != null)) return;
    if (!force &&
        steamAttempt != null &&
        DateTime.now().difference(steamAttempt!) <
            const Duration(minutes: 15)) {
      return;
    }
    steamAttempt = DateTime.now();
    syncingSteam = true;
    final client = http.Client();
    try {
      final key = await storage.read(key: 'steam_api_key');
      final id = await storage.read(key: 'steam_id');
      if (key == null || id == null) return;
      final games = await SteamApi(client, key, id).owned();
      if (!mounted || savingProgress) return;
      // Do not apply a response from an account that was disconnected or changed.
      if (await storage.read(key: 'steam_api_key') != key ||
          await storage.read(key: 'steam_id') != id) {
        return;
      }
      if (!mounted || savingProgress) return;
      if (await saveSteamLibrary(mergeSteam(items, games, addNew: false))) {
        await widget.prefs.setInt(
          'steam_last_sync',
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {
      // Keep previously synchronized data and never expose credentials.
    } finally {
      client.close();
      syncingSteam = false;
    }
  }

  bool syncingPlayStation = false;
  DateTime? psnAttempt;

  Future<void> syncPlayStationOnOpen({bool force = false}) async {
    if (!Platform.isAndroid ||
        syncingPlayStation ||
        !mounted ||
        savingProgress) {
      return;
    }
    final last = widget.prefs.getInt('psn_last_sync') ?? 0;
    if (!force &&
        DateTime.now().millisecondsSinceEpoch - last <
            const Duration(hours: 12).inMilliseconds) {
      return;
    }
    if (!items.any((entry) => entry.playStation.isNotEmpty)) return;
    if (!force &&
        psnAttempt != null &&
        DateTime.now().difference(psnAttempt!) < const Duration(minutes: 15)) {
      return;
    }
    psnAttempt = DateTime.now();
    syncingPlayStation = true;
    final client = http.Client();
    try {
      final token = await PsnSession.access(client);
      if (token == null || token.isEmpty) return;
      final api = PlayStationApi(client, token);
      final result = await api.syncLibrary();
      final games = [...result.played, ...result.trophies];
      if (await PsnSession.access(client) != token ||
          !mounted ||
          savingProgress) {
        return;
      }
      if (await saveSteamLibrary(
            mergePlayStation(items, games, addNew: false),
          ) &&
          !result.partial) {
        await widget.prefs.setInt(
          'psn_last_sync',
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {
      // Preserve local data; reconnect manually if authorization expired.
    } finally {
      client.close();
      syncingPlayStation = false;
    }
  }

  Future<bool> writeLibrary(List<MediaEntry> next) async {
    final store = widget.store;
    // Existing widget tests can inject SharedPreferences without a platform DB.
    if (store == null) {
      return widget.prefs.setString(
        LibraryStore.legacyKey,
        encodeLibrary(next),
      );
    }
    return store.save(next);
  }

  Future<bool> saveSteamLibrary(List<MediaEntry> next) async {
    if (savingProgress || !mounted) return false;
    setState(() => savingProgress = true);
    try {
      final ok = await writeLibrary(next);
      if (ok && mounted) {
        setState(() {
          items.clear();
          items.addAll(next);
        });
      }
      return ok;
    } finally {
      if (mounted) setState(() => savingProgress = false);
    }
  }

  Future<void> save() async {
    setState(() {});
    final ok = await writeLibrary(items);
    if (ok && mounted) {
      await calendar.schedule(items);
      refreshCalendar(force: true);
    }
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar os dados.')),
      );
    }
  }

  Future<void> refreshMetadata(MediaEntry item) async {
    if (savingProgress) return;
    final client = ApiCacheClient(http.Client(), widget.prefs);
    try {
      final details = await Catalog(client).details(
        item,
        omdb: await storage.read(key: 'omdb') ?? '',
        rawg: await storage.read(key: 'rawg') ?? '',
        tmdb: await storage.read(key: 'tmdb') ?? '',
      );
      if (!mounted || !items.contains(item)) return;
      final data = item.toJson();
      final updated = details.toJson();
      for (final key in [
        'synopsis',
        'externalRating',
        'releaseYear',
        'runtimeMinutes',
        'genres',
        'platforms',
        'externalIds',
      ]) {
        final value = updated[key];
        if (value != null &&
            value != '' &&
            (value is! List || value.isNotEmpty)) {
          data[key] = value;
        }
      }
      if (details.total > item.total) data['total'] = details.total;
      items[items.indexOf(item)] = MediaEntry.fromJson(data);
      await save();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível atualizar os metadados.'),
          ),
        );
      }
    } finally {
      client.close();
    }
  }

  Future<void> edit([MediaEntry? entry, MediaKind? customKind]) async {
    if (savingProgress) return;
    final film = entry;
    if (film != null &&
        film.kind == MediaKind.film &&
        film.source.isNotEmpty &&
        (film.runtimeMinutes ?? 0) <= 0) {
      final client = ApiCacheClient(http.Client(), widget.prefs);
      try {
        final runtime = await Catalog(client).filmRuntime(
          film,
          tmdb: await storage.read(key: 'tmdb') ?? '',
          omdb: await storage.read(key: 'omdb') ?? '',
        );
        if (!mounted) return;
        if (runtime != null) {
          final index = items.indexWhere((item) => item.id == film.id);
          final current = index < 0 ? film : items[index];
          final enriched = MediaEntry.fromJson({
            ...current.toJson(),
            'runtimeMinutes': runtime,
          });
          if (index < 0) {
            entry = enriched;
          } else if (!savingProgress) {
            final updated = [...items]..[index] = enriched;
            savingProgress = true;
            try {
              if (await writeLibrary(updated) && mounted) {
                setState(() => items[index] = enriched);
                entry = enriched;
              }
            } finally {
              if (mounted) setState(() => savingProgress = false);
            }
          }
        }
      } catch (_) {
        // Keep the existing film usable even if metadata is unavailable.
      } finally {
        client.close();
      }
    }
    if (!mounted || savingProgress) return;

    final result = await showDialog<MediaEntry>(
      context: context,
      builder: (context) => EntryDialog(
        kind: entry?.kind ?? customKind ?? (singleCategory(tab) ?? kind),
        entry: entry,
      ),
    );
    if (result == null || !mounted) return;
    final index = items.indexWhere((item) => item.id == result.id);
    if (index < 0) {
      if (items.any((item) => sameCatalogWork(item, result))) return;
      items.add(result);
    } else {
      items[index] = result;
    }
    await save();
  }

  Future<void> correctActivity(MediaEntry item, ActivityRecord record) async {
    if (savingProgress) return;
    final selected = await showDatePicker(
      context: context,
      initialDate: record.at.toLocal(),
      firstDate: DateTime(1900),
      lastDate: DateTime.now().isBefore(record.at)
          ? record.at.toLocal()
          : DateTime.now(),
    );
    if (selected == null || !mounted) return;
    final index = items.indexOf(item);
    final position = item.history.indexOf(record);
    if (index < 0 || position < 0) return;
    final next = MediaEntry.fromJson(item.toJson());
    final local = record.at.toLocal();
    next.history[position] = ActivityRecord(
      DateTime(
        selected.year,
        selected.month,
        selected.day,
        local.hour,
        local.minute,
      ),
      record.episode,
      record.label,
      minutes: record.minutes,
    );
    final updated = [...items]..[index] = next;
    if (await writeLibrary(updated)) {
      if (mounted) setState(() => items[index] = next);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível corrigir a data.')),
      );
    }
  }

  Future<void> editActivity(MediaEntry item, ActivityRecord record) async {
    if (savingProgress) return;
    final option = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Editar atividade'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'date'),
            child: const Text('Corrigir data'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'duration'),
            child: const Text('Registrar duração'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'delete'),
            child: Text(
              'Excluir registro',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (!mounted || option == null) return;
    if (option == 'date') {
      await correctActivity(item, record);
      return;
    }
    final index = items.indexOf(item);
    final position = item.history.indexOf(record);
    if (index < 0 || position < 0) return;
    final next = MediaEntry.fromJson(item.toJson());
    if (option == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Excluir registro do diário?'),
          content: const Text(
            'A atividade será removida das estatísticas, mas o progresso da obra será mantido.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      next.history.removeAt(position);
    } else {
      final minutes = await showDurationDialog(context, record.minutes);
      if (!mounted || minutes == null) return;
      next.history[position] = ActivityRecord(
        record.at,
        record.episode,
        record.label,
        minutes: minutes == 0 ? null : minutes,
      );
    }
    final updated = [...items]..[index] = next;
    if (await writeLibrary(updated)) {
      if (mounted) setState(() => items[index] = next);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar a atividade.')),
      );
    }
  }

  Future<void> toggleFavorite(MediaEntry item) async {
    if (savingProgress) return;
    final index = items.indexOf(item);
    if (index < 0) return;
    final next = MediaEntry.fromJson(item.toJson())..favorite = !item.favorite;
    setState(() => savingProgress = true);
    try {
      final updated = [...items]..[index] = next;
      if (await writeLibrary(updated)) {
        if (mounted) setState(() => items[index] = next);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar o favorito.')),
        );
      }
    } finally {
      if (mounted) setState(() => savingProgress = false);
    }
  }

  Future<void> manageEpisodes(MediaEntry item) async {
    if (savingProgress) return;
    final next = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (_) => EpisodeListPage(entry: item, prefs: widget.prefs),
      ),
    );
    if (next == null || !mounted) return;
    final index = items.indexWhere((entry) => entry.id == next.id);
    if (index < 0) return;
    final updated = [...items]..[index] = next;
    if (await writeLibrary(updated)) {
      if (mounted) {
        setState(() => items[index] = next);
        await calendar.schedule(items);
        refreshCalendar(force: true);
      }
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar os episódios.')),
      );
    }
  }

  Future<void> addOnline() async {
    if (savingProgress) return;
    final selected = singleCategory(tab);
    final category =
        selected ??
        await showDialog<MediaKind>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Categoria da obra'),
            children: [
              for (final value in MediaKind.values)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, value),
                  child: Text(kinds[value.index]),
                ),
            ],
          ),
        );
    if (category == null || !mounted) return;
    var custom = false;
    final result = await Navigator.of(context).push<MediaEntry>(
      MaterialPageRoute(
        builder: (context) => CatalogScreen(
          kind: category,
          query: '',
          onCustom: () {
            custom = true;
            Navigator.pop(context);
          },
        ),
      ),
    );
    if (custom && mounted) {
      await edit(null, category);
      return;
    }
    if (result == null || !mounted) return;
    final existing = items.where((item) => sameCatalogWork(item, result));
    await edit(existing.isEmpty ? result : existing.first);
  }

  Future<void> remove(MediaEntry item) async {
    if (savingProgress) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir obra?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => revealedId = null);
    if (confirmed != true) return;
    items.remove(item);
    await save();
  }

  Widget buildPage(BuildContext context, int tab) {
    if (tab == 1) {
      return DiscoverPage(
        savedIds: items.map((item) => item.id).toSet(),
        onSelect: (entry) async {
          final existing = items.where((item) => sameCatalogWork(item, entry));
          await edit(existing.isEmpty ? entry : existing.first);
        },
      );
    }
    final favorites = favoriteTabs.contains(tab);
    final favoriteCategory = favoriteCategories[tab] ?? 'Todos';
    final selectedKinds = favorites
        ? <MediaKind>{
            if (favoriteCategory == 'Filmes') MediaKind.film,
            if (favoriteCategory == 'Séries') ...[
              MediaKind.series,
              MediaKind.anime,
            ],
            if (favoriteCategory == 'Jogos') MediaKind.game,
          }
        : filtersFor(tab);
    final selectedKind = selectedKinds.length == 1
        ? selectedKinds.single
        : null;
    final favoriteEpisodes = <({MediaEntry item, int number})>[
      if (favorites &&
          (favoriteCategory == 'Todos' || favoriteCategory == 'Episódios'))
        for (final item in items)
          if (item.episodic)
            for (final number in item.favoriteEpisodes.toList()..sort())
              (item: item, number: number),
    ];
    final game = selectedKind == MediaKind.game;
    final platform = game
        ? gamePlatformFilters[tab] ?? GamePlatformFilter.all
        : GamePlatformFilter.all;
    final heading = [
      'Início',
      'Descobrir',
      selectedKind == null
          ? 'Lista'
          : game
          ? 'Quero jogar'
          : 'Quero assistir',
      'Meu diário',
      'Ajustes',
    ][tab];
    final activity = [
      if (tab == 3 && !favorites)
        for (final item in items)
          if ((selectedKinds.isEmpty || selectedKinds.contains(item.kind)) &&
              !favorites &&
              matchesGamePlatform(item, platform))
            for (final record in item.history) (item: item, record: record),
    ]..sort((a, b) => b.record.at.compareTo(a.record.at));
    final visible = items.where((item) {
      if (selectedKinds.isNotEmpty && !selectedKinds.contains(item.kind)) {
        return false;
      }
      if (!matchesGamePlatform(item, platform)) return false;
      if (favorites) return favoriteCategory != 'Episódios' && item.favorite;
      return switch (tab) {
        0 => item.status == MediaStatus.active,
        1 => item.title.toLowerCase().contains(query.toLowerCase()),
        2 => item.status == MediaStatus.planned,
        3 =>
          item.status == MediaStatus.completed ||
              item.status == MediaStatus.paused ||
              item.status == MediaStatus.dropped,
        _ => false,
      };
    }).toList();
    final header = <Widget>[
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              tab == 4
                  ? heading
                  : '$heading (${visible.length + favoriteEpisodes.length})',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          if (tab == 0)
            Flexible(
              child: Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: openCalendar,
                  icon: const Icon(Icons.calendar_month_rounded, size: 18),
                  label: const Text('Lançamentos'),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (tab == 3)
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => StatisticsPage(entries: items)),
          ),
          icon: const Icon(Icons.bar_chart_rounded),
          label: const Text('Minhas estatísticas'),
        ),
      if (tab == 4) ...[
        AndroidServicesPanel(
          prefs: widget.prefs,
          active: false,
          onNotificationsChanged: () async {
            await calendar.schedule(items);
            calendarChanged();
          },
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Aparência',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text('Estilo de cores'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final palette in MiauPalette.values)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: palette == MiauPalette.original
                              ? const Color(0xFFC0447B)
                              : const Color(0xFF527A78),
                          radius: 9,
                        ),
                        label: Text(
                          palette == MiauPalette.original
                              ? 'Original'
                              : 'Neutro',
                        ),
                        selected: widget.palette == palette,
                        onSelected: (_) =>
                            widget.onPaletteChanged?.call(palette),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Modo de exibição'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in ThemeMode.values)
                      ChoiceChip(
                        label: Text(switch (mode) {
                          ThemeMode.system => 'Automático',
                          ThemeMode.light => 'Claro',
                          ThemeMode.dark => 'Escuro',
                        }),
                        avatar: Icon(switch (mode) {
                          ThemeMode.system => Icons.brightness_auto_rounded,
                          ThemeMode.light => Icons.light_mode_rounded,
                          ThemeMode.dark => Icons.dark_mode_rounded,
                        }),
                        selected: widget.themeMode == mode,
                        onSelected: (_) => widget.onThemeChanged?.call(mode),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Limpar cache de episódios'),
            subtitle: const Text('Preserva favoritos, avaliações e histórico'),
            onTap: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Limpar cache de episódios?'),
                  content: const Text(
                    'Os detalhes serão consultados novamente quando necessário. Seus registros serão preservados.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Limpar'),
                    ),
                  ],
                ),
              );
              if (confirmed != true || !context.mounted) return;
              await EpisodeCache.clear(widget.prefs);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Cache de episódios limpo.')),
                );
              }
            },
          ),
        ),
        BackupPanel(
          entries: items,
          restore: (next) async {
            if (savingProgress) return false;
            final ok = await writeLibrary(next);
            if (ok && mounted) {
              setState(() {
                items.clear();
                items.addAll(next);
              });
              await calendar.schedule(items);
              refreshCalendar(force: true);
            }
            return ok;
          },
        ),
        const CatalogSettings(),
        Card(
          child: Column(
            children: [
              for (final provider in ['Steam', 'PlayStation'])
                ListTile(
                  leading: const Icon(Icons.sync_rounded),
                  title: Text('Sincronizar $provider agora'),
                  subtitle: Text(
                    lastSyncLabel(
                      widget.prefs.getInt(
                        provider == 'Steam'
                            ? 'steam_last_sync'
                            : 'psn_last_sync',
                      ),
                    ),
                  ),
                  onTap: syncingSteam || syncingPlayStation
                      ? null
                      : () async {
                          if (provider == 'Steam') {
                            await syncSteamOnOpen(force: true);
                          } else {
                            await syncPlayStationOnOpen(force: true);
                          }
                          if (mounted) setState(() {});
                        },
                ),
            ],
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.sports_esports_outlined),
            title: const Text('Integração Steam'),
            subtitle: const Text('Biblioteca, horas e conquistas'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => SteamPage(
                  entries: items,
                  prefs: widget.prefs,
                  save: saveSteamLibrary,
                ),
              ),
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.sports_esports_outlined),
            title: const Text('Integração PlayStation'),
            subtitle: const Text('PS4, PS5, horas e troféus'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => PlayStationPage(
                  entries: items,
                  prefs: widget.prefs,
                  save: saveSteamLibrary,
                ),
              ),
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: Image.asset('assets/icon.png', width: 48),
            title: const Text('Sobre o Miauboxd'),
            subtitle: const AppVersion(),
          ),
        ),
        Card(
          child: ListTile(
            title: const Text('Ícones por Flaticon'),
            subtitle: const Text('UIcons Regular Rounded'),
            onTap: () => launchUrl(
              Uri.https('www.flaticon.com', '/uicons'),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ),
      ] else ...[
        Wrap(
          spacing: 6,
          children: [
            if (!favorites && (tab == 0 || tab == 2 || tab == 3))
              ChoiceChip(
                label: const Text('Todos'),
                selected: selectedKinds.isEmpty,
                onSelected: (_) => setState(selectedKinds.clear),
              ),
            FilterChip(
              avatar: Icon(const UIconsRR().heart, size: 17),
              label: const Text('Favoritos'),
              selected: favoriteTabs.contains(tab),
              onSelected: (value) => setState(() {
                if (value) {
                  favoriteTabs.add(tab);
                } else {
                  favoriteTabs.remove(tab);
                }
              }),
            ),
            if (!favorites)
              for (final value in MediaKind.values)
                FilterChip(
                  avatar: Icon(mediaKindIcon(value), size: 17),
                  label: Text(kinds[value.index]),
                  selected: selectedKinds.contains(value),
                  onSelected: (checked) => setState(() {
                    if (checked) {
                      selectedKinds.add(value);
                    } else {
                      selectedKinds.remove(value);
                    }
                  }),
                ),
          ],
        ),
        if (favorites) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final category in [
                'Todos',
                'Episódios',
                'Filmes',
                'Séries',
                'Jogos',
              ])
                ChoiceChip(
                  label: Text(category),
                  selected: favoriteCategory == category,
                  onSelected: (_) =>
                      setState(() => favoriteCategories[tab] = category),
                ),
            ],
          ),
        ],
        if (game && (tab == 0 || tab == 2 || tab == 3)) ...[
          const SizedBox(height: 8),
          GamePlatformChips(
            selected: platform,
            onChanged: (value) =>
                setState(() => gamePlatformFilters[tab] = value),
          ),
        ],
        const SizedBox(height: 12),
        if (tab == 1) ...[
          TextField(
            controller: searchController,
            onChanged: (value) => setState(() => query = value),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Buscar na coleção local',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.public),
            label: const Text('Pesquisar catálogo online'),
            onPressed: () async {
              final result = await Navigator.of(context).push<MediaEntry>(
                MaterialPageRoute(
                  builder: (_) => CatalogScreen(kind: kind, query: query),
                ),
              );
              if (result == null || !mounted) return;
              final existing = items.where(
                (item) => sameCatalogWork(item, result),
              );
              await edit(existing.isEmpty ? result : existing.first);
            },
          ),
        ],
        if (tab == 3 && activity.isNotEmpty)
          diarySection(
            'history',
            'Histórico',
            Icons.history_rounded,
            activity.length,
            () => [
              for (final category in MediaKind.values)
                if (activity.any((event) => event.item.kind == category)) ...[
                  if (selectedKind == null)
                    diaryCategory(
                      kinds[category.index],
                      activity
                          .where((event) => event.item.kind == category)
                          .length,
                    ),
                  for (final event
                      in activity
                          .where((event) => event.item.kind == category)
                          .take(
                            diaryHistoryExpanded.contains(category)
                                ? activity.length
                                : 5,
                          ))
                    activityCard(event.item, event.record),
                  if (activity
                          .where((event) => event.item.kind == category)
                          .length >
                      5)
                    TextButton(
                      onPressed: () => setState(() {
                        if (!diaryHistoryExpanded.remove(category)) {
                          diaryHistoryExpanded.add(category);
                        }
                      }),
                      child: Text(
                        diaryHistoryExpanded.contains(category)
                            ? 'Ver menos'
                            : 'Ver mais',
                      ),
                    ),
                ],
            ],
          ),
        if (favoriteEpisodes.isNotEmpty) ...[
          sectionHeading('Episódios favoritos', favoriteEpisodes.length),
          for (final episode in favoriteEpisodes)
            Card(
              child: ListTile(
                leading: smallPoster(episode.item),
                title: Text(episode.item.title),
                subtitle: Text('Episódio ${episode.number}'),
                onTap: () => openHomeEpisode(
                  episode.item,
                  initialEpisode: episode.number,
                ),
                trailing: IconButton(
                  tooltip: 'Remover episódio dos favoritos',
                  icon: const Icon(Icons.favorite_rounded),
                  onPressed: savingProgress
                      ? null
                      : () => saveEpisodeFavorite(
                          episode.item.id,
                          episode.number,
                          false,
                        ),
                ),
              ),
            ),
        ],
        if (visible.isEmpty &&
            favoriteEpisodes.isEmpty &&
            (tab != 3 || activity.isEmpty))
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('Sua lista está vazia.')),
          ),
      ],
    ];
    final builders = <Widget Function()>[
      for (final widget in header) () => widget,
    ];
    void addEntry(MediaEntry item) {
      builders.add(
        () => KeyedSubtree(
          key: ValueKey('library-row-${item.id}'),
          child: entryCard(item, home: tab == 0),
        ),
      );
    }

    if (tab == 3) {
      for (final section in diarySections(visible, selectedKind)) {
        builders.add(() => section);
      }
    } else if (tab != 4) {
      if (selectedKind == null) {
        for (final category in MediaKind.values) {
          final group = visible.where((item) => item.kind == category).toList();
          if (group.isEmpty) continue;
          builders.add(
            () => sectionHeading(kinds[category.index], group.length),
          );
          for (final item in group) {
            addEntry(item);
          }
        }
      } else {
        for (final item in visible) {
          addEntry(item);
        }
      }
    }
    return ListView.builder(
      key: PageStorageKey<int>(tab),
      padding: const EdgeInsets.all(16),
      itemCount: builders.length,
      itemBuilder: (_, index) => builders[index](),
    );
  }

  Widget diarySection(
    String id,
    String title,
    IconData icon,
    int count,
    List<Widget> Function() content,
  ) {
    final colors = Theme.of(context).colorScheme;
    final expanded = diaryOpen.contains(id);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            dense: true,
            leading: Icon(icon, color: colors.primary),
            title: Text(title, style: Theme.of(context).textTheme.titleMedium),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$count'),
                const SizedBox(width: 8),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
              ],
            ),
            onTap: () {
              setState(() {
                if (!diaryOpen.remove(id)) diaryOpen.add(id);
              });
              widget.prefs.setStringList(
                'diary_open_sections',
                diaryOpen.toList(),
              );
            },
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Column(children: content()),
            ),
        ],
      ),
    );
  }

  Widget diaryCategory(String name, int count) => Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
      child: Text(
        '$name ($count)',
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    ),
  );

  Widget smallPoster(MediaEntry item) => SizedBox(
    width: 40,
    height: 56,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: MediaPoster(url: item.poster, height: 56, kind: item.kind),
    ),
  );

  Widget activityCard(MediaEntry item, ActivityRecord record) => ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    leading: smallPoster(item),
    title: Text(
      item.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleSmall,
    ),
    subtitle: Text(
      '${record.label} · ${MaterialLocalizations.of(context).formatShortDate(record.at.toLocal())}${record.minutes == null ? '' : ' · ${record.minutes} min'}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: PopupMenuButton<String>(
      tooltip: 'Ações da atividade',
      onSelected: (value) {
        if (value == 'share') {
          openShareCard(context, item, record: record);
        } else if (value == 'achievements') {
          showGameAchievements(item);
        } else {
          editActivity(item, record);
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(
          value: 'share',
          child: Text('Compartilhar atividade'),
        ),
        const PopupMenuItem(value: 'edit', child: Text('Editar atividade')),
        if (hasGameAchievements(item))
          const PopupMenuItem(
            value: 'achievements',
            child: Text('Conquistas e troféus'),
          ),
      ],
    ),
    onTap: () =>
        item.kind == MediaKind.game ? openGameTime(item.id) : edit(item),
    onLongPress: () => editActivity(item, record),
  );

  Widget compactDiaryEntry(MediaEntry item) => TapRegion(
    onTapOutside: (_) {
      if (revealedId == item.id) setState(() => revealedId = null);
    },
    child: GestureDetector(
      key: ValueKey('diary-${item.id}'),
      onHorizontalDragStart: (_) => cardDrag = 0,
      onHorizontalDragUpdate: (details) => cardDrag += details.delta.dx,
      onHorizontalDragCancel: () => cardDrag = 0,
      onHorizontalDragEnd: (details) {
        if (savingProgress) return;
        final velocity = details.primaryVelocity ?? 0;
        if (cardDrag < -48 || (cardDrag < -12 && velocity < -300)) {
          setState(() => revealedId = item.id);
        } else if (cardDrag > 32 || (cardDrag > 12 && velocity > 300)) {
          setState(() => revealedId = null);
        }
        cardDrag = 0;
      },
      child: Stack(
        clipBehavior: Clip.hardEdge,
        alignment: Alignment.centerRight,
        children: [
          if (revealedId == item.id)
            IconButton(
              tooltip: 'Excluir obra',
              onPressed: savingProgress ? null : () => remove(item),
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              icon: Icon(const UIconsRR().trash),
            ),
          AnimatedSlide(
            curve: Curves.easeOutCubic,
            offset: revealedId == item.id ? const Offset(-.20, 0) : Offset.zero,
            duration: Duration(
              milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220,
            ),
            child: Material(
              color:
                  Theme.of(context).cardTheme.color ??
                  Theme.of(context).colorScheme.surface,
              child: ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 2,
                ),
                leading: smallPoster(item),
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (item.episodic)
                      Text(
                        '${item.progress}/${item.total == 0 ? '?' : item.total} episódios',
                      ),
                    if (item.rating > 0)
                      RatingStars(rating: item.rating, size: 14),
                    if (!item.episodic && item.rating == 0)
                      Text(statusLabel(item.kind, item.status)),
                    if (item.kind == MediaKind.game)
                      GameSourceLabels(entry: item),
                    if (item.playStation.isNotEmpty)
                      Text(
                        playStationSummary(item.playStation.values),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (item.steamMinutes != null)
                      Text(
                        'Steam: ${item.steamMinutes! ~/ 60}h ${item.steamMinutes! % 60}min',
                      ),
                    if (item.steamAchievements != null)
                      Text(
                        '${item.steamUnlocked ?? 0}/${item.steamAchievements} conquistas',
                      ),
                  ],
                ),
                onTap: () {
                  if (savingProgress) return;
                  if (revealedId == item.id) {
                    setState(() => revealedId = null);
                  } else {
                    if (item.kind == MediaKind.game) {
                      openGameTime(item.id);
                    } else {
                      edit(item);
                    }
                  }
                },
                onLongPress: savingProgress
                    ? null
                    : () => showWorkActions(item),
                trailing: PopupMenuButton<String>(
                  tooltip: 'Ações da obra',
                  enabled: !savingProgress,
                  onSelected: (value) {
                    switch (value) {
                      case 'edit':
                        edit(item);
                      case 'metadata':
                        refreshMetadata(item);
                      case 'episodes':
                        manageEpisodes(item);
                      case 'achievements':
                        showGameAchievements(item);
                      case 'favorite':
                        toggleFavorite(item);
                      case 'delete':
                        remove(item);
                      case 'share':
                        openShareCard(context, item);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text('Detalhes da obra'),
                    ),
                    if (item.source.isNotEmpty)
                      const PopupMenuItem(
                        value: 'metadata',
                        child: Text('Atualizar metadados'),
                      ),
                    if (hasGameAchievements(item))
                      const PopupMenuItem(
                        value: 'achievements',
                        child: Text('Conquistas e troféus'),
                      ),
                    if (item.episodic)
                      const PopupMenuItem(
                        value: 'episodes',
                        child: Text('Temporadas e episódios'),
                      ),
                    PopupMenuItem(
                      value: 'favorite',
                      child: Text(
                        item.favorite
                            ? 'Remover dos favoritos'
                            : 'Adicionar aos favoritos',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'share',
                      child: Text('Compartilhar card'),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Text('Excluir obra'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget sectionHeading(String label, int count) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 4),
    child: Text(
      '$label ($count)',
      style: Theme.of(context).textTheme.titleMedium,
    ),
  );

  List<Widget> diarySections(
    List<MediaEntry> entries,
    MediaKind? selectedKind,
  ) => [
    for (final status in [
      MediaStatus.completed,
      MediaStatus.paused,
      MediaStatus.dropped,
      if (favoriteTabs.contains(3)) ...[
        MediaStatus.active,
        MediaStatus.planned,
      ],
    ])
      if (entries.any((item) => item.status == status))
        diarySection(
          status.name,
          switch (status) {
            MediaStatus.completed => 'Finalizadas',
            MediaStatus.paused => 'Pausadas',
            MediaStatus.dropped => 'Abandonadas',
            MediaStatus.active => 'Em andamento',
            MediaStatus.planned => 'Lista',
          },
          switch (status) {
            MediaStatus.completed => Icons.check_circle_outline_rounded,
            MediaStatus.paused => Icons.pause_circle_outline_rounded,
            MediaStatus.dropped => Icons.remove_circle_outline_rounded,
            MediaStatus.active => Icons.play_circle_outline_rounded,
            MediaStatus.planned => Icons.favorite_border_rounded,
          },
          entries.where((item) => item.status == status).length,
          () => [
            for (final category in MediaKind.values)
              if (entries.any(
                (item) => item.status == status && item.kind == category,
              )) ...[
                if (selectedKind == null)
                  diaryCategory(
                    kinds[category.index],
                    entries
                        .where(
                          (item) =>
                              item.status == status && item.kind == category,
                        )
                        .length,
                  ),
                for (final item in entries.where(
                  (item) => item.status == status && item.kind == category,
                ))
                  compactDiaryEntry(item),
              ],
          ],
        ),
  ];

  Future<void> registerGameActivity(MediaEntry item) async {
    if (savingProgress) return;
    final choice = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: Duration(milliseconds: 220)),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ListTile(
                leading: const Icon(Icons.sports_esports_outlined),
                title: const Text('Registrar sessão'),
                subtitle: const Text('Continuar jogando'),
                onTap: () => Navigator.pop(context, false),
              ),
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('Zerei o jogo'),
                subtitle: const Text('Marcar como concluído'),
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    await advanceEntry(item, gameSession: !choice);
  }

  Future<void> advanceEntry(MediaEntry item, {bool gameSession = false}) async {
    if (savingProgress) return;
    final animate = item.episodic && !MediaQuery.disableAnimationsOf(context);
    int? minutes = item.episodic
        ? episodeRuntimes['${item.id}:${item.nextUnwatched}']
        : null;
    if (item.kind == MediaKind.game || item.kind == MediaKind.film) {
      final result = await showDurationDialog(
        context,
        item.kind == MediaKind.film ? item.runtimeMinutes : null,
      );
      if (!mounted || result == null) return;
      minutes = result == 0 ? null : result;
    }
    if (!mounted || savingProgress) return;
    final previous = MediaEntry.fromJson(item.toJson());
    final index = items.indexOf(item);
    if (index < 0) return;
    final next = MediaEntry.fromJson(item.toJson())
      ..recordActivity(DateTime.now(), gameSession: gameSession);
    if (!mounted || savingProgress || !items.contains(item)) return;
    if (minutes != null &&
        minutes > 0 &&
        next.history.length > previous.history.length) {
      final record = next.history.last;
      next.history[next.history.length - 1] = ActivityRecord(
        record.at,
        record.episode,
        record.label,
        minutes: minutes,
      );
    }
    setState(() => savingProgress = true);
    try {
      final updated = [...items]..[index] = next;
      if (!await writeLibrary(updated)) {
        throw StateError('Falha ao salvar');
      }
      if (!mounted) return;
      if (animate && next.progress > previous.progress) {
        setState(() {
          confirmingEpisodeId = item.id;
          revealedId = null;
        });
        await WidgetsBinding.instance.endOfFrame;
        await Future<void>.delayed(episodeConfirmationDuration);
        if (!mounted) return;
      }
      setState(() {
        items[index] = next;
        confirmingEpisodeId = null;
      });
      await calendar.schedule(items);
      if (!mounted) return;
      refreshCalendar(force: true);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 5),
            persist: false,
            content: Row(
              children: [
                Expanded(
                  child: Text(
                    gameSession
                        ? 'Sessão de jogo registrada!'
                        : item.episodic
                        ? 'Episódio assistido!'
                        : 'Progresso salvo!',
                  ),
                ),
                if (next.history.length > previous.history.length)
                  IconButton(
                    tooltip: 'Compartilhar atividade',
                    color: Theme.of(context).colorScheme.onInverseSurface,
                    icon: const Icon(Icons.share_outlined),
                    onPressed: () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                      openShareCard(context, next, record: next.history.last);
                    },
                  ),
              ],
            ),
            action: SnackBarAction(
              label: 'Desfazer',
              onPressed: () async {
                if (!mounted || savingProgress || !items.contains(next)) return;
                final position = items.indexOf(next);
                final restored = [...items]..[position] = previous;
                setState(() => savingProgress = true);
                try {
                  if (await writeLibrary(restored) && mounted) {
                    setState(() => items[position] = previous);
                    await calendar.schedule(items);
                    refreshCalendar(force: true);
                  }
                } finally {
                  if (mounted) setState(() => savingProgress = false);
                }
              },
            ),
          ),
        );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar o progresso.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          savingProgress = false;
          confirmingEpisodeId = null;
        });
      }
    }
  }

  Widget entryCard(MediaEntry item, {bool home = false}) => TapRegion(
    onTapOutside: (_) {
      if (revealedId == item.id) setState(() => revealedId = null);
    },
    child: GestureDetector(
      key: ValueKey(item.id),
      onHorizontalDragStart: (_) => cardDrag = 0,
      onHorizontalDragUpdate: (details) => cardDrag += details.delta.dx,
      onHorizontalDragCancel: () => cardDrag = 0,
      onHorizontalDragEnd: (details) {
        if (savingProgress) return;
        final velocity = details.primaryVelocity ?? 0;
        if (cardDrag < -48 || (cardDrag < -12 && velocity < -300)) {
          setState(() => revealedId = item.id);
        } else if (cardDrag > 32 || (cardDrag > 12 && velocity > 300)) {
          setState(() => revealedId = null);
        }
        cardDrag = 0;
      },
      child: Stack(
        clipBehavior: Clip.hardEdge,
        alignment: Alignment.centerRight,
        children: [
          if (revealedId == item.id)
            IconButton(
              tooltip: 'Excluir obra',
              onPressed: savingProgress ? null : () => remove(item),
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              icon: Icon(const UIconsRR().trash),
            ),
          AnimatedSlide(
            curve: Curves.easeOutCubic,
            offset: revealedId == item.id ? const Offset(-.20, 0) : Offset.zero,
            duration: Duration(
              milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 220,
            ),
            child: Card(
              margin: const EdgeInsets.only(top: 8),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: savingProgress
                    ? null
                    : () {
                        if (revealedId == item.id) {
                          setState(() => revealedId = null);
                        } else if (home &&
                            item.episodic &&
                            item.status == MediaStatus.active) {
                          openHomeEpisode(item);
                        } else if (item.kind == MediaKind.game) {
                          openGameTime(item.id);
                        } else {
                          edit(item);
                        }
                      },
                onLongPress: savingProgress
                    ? null
                    : () => showWorkActions(item),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 136),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        MediaPoster(
                          url: item.poster,
                          height: 100,
                          kind: item.kind,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              if (!home)
                                Text(
                                  statusLabel(item.kind, item.status),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              if (home &&
                                  item.episodic &&
                                  item.status == MediaStatus.active)
                                EpisodePreview(
                                  key: ValueKey(item.id),
                                  entry: item,
                                  prefs: widget.prefs,
                                  onOpenDetails: () => manageEpisodes(item),
                                  onWatched: (number, minutes, value) =>
                                      markOpenedEpisode(
                                        item.id,
                                        number,
                                        minutes,
                                        value,
                                      ),
                                  onFavorite: (number, value) =>
                                      saveEpisodeFavorite(
                                        item.id,
                                        number,
                                        value,
                                      ),
                                  onReaction:
                                      (number, rating, review, emotion) =>
                                          saveEpisodeReaction(
                                            item.id,
                                            number,
                                            rating,
                                            review,
                                            emotion,
                                          ),
                                  onRuntime: (number, minutes) {
                                    if (minutes > 0) {
                                      episodeRuntimes['${item.id}:$number'] =
                                          minutes;
                                    }
                                  },
                                ),
                              if (item.episodic && item.total > 0) ...[
                                const SizedBox(height: 3),
                                Row(
                                  children: [
                                    Expanded(
                                      child: TweenAnimationBuilder<double>(
                                        tween: Tween(
                                          end: (item.progress / item.total)
                                              .clamp(0.0, 1.0)
                                              .toDouble(),
                                        ),
                                        duration: Duration(
                                          milliseconds:
                                              MediaQuery.disableAnimationsOf(
                                                context,
                                              )
                                              ? 0
                                              : 230,
                                        ),
                                        builder: (context, value, _) =>
                                            LinearProgressIndicator(
                                              value: value,
                                              minHeight: 3,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '${item.progress}/${item.total}',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ],
                              if (item.episodic)
                                TextButton(
                                  style: TextButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(0, 34),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    alignment: Alignment.centerLeft,
                                  ),
                                  onPressed: savingProgress
                                      ? null
                                      : () => manageEpisodes(item),
                                  child: const Text(
                                    'Temporadas e episódios',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              if (item.kind == MediaKind.game)
                                GameSourceLabels(entry: item),
                              if (item.kind == MediaKind.game &&
                                  item.steamMinutes != null)
                                Text(
                                  'Steam: ${item.steamMinutes! ~/ 60}h ${item.steamMinutes! % 60}min',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              if (item.kind == MediaKind.game &&
                                  item.status == MediaStatus.planned)
                                GameEstimatePanel(
                                  key: ValueKey('igdb-${item.id}'),
                                  entry: item,
                                  compact: true,
                                ),
                              if (!item.episodic) ...[
                                if (item.releaseYear.isNotEmpty ||
                                    item.runtimeMinutes != null)
                                  Text(
                                    [
                                      if (item.releaseYear.isNotEmpty)
                                        item.releaseYear,
                                      if (item.runtimeMinutes != null)
                                        formatRuntime(item.runtimeMinutes!),
                                    ].join(' · '),
                                  ),
                                if (item.genres.isNotEmpty)
                                  Text(
                                    item.genres.take(3).join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (item.platforms.isNotEmpty)
                                  Text(
                                    item.platforms.take(3).join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (item.externalRating.isNotEmpty)
                                  Text(
                                    item.externalRating,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (item.kind == MediaKind.game &&
                                    item.playStation.isNotEmpty)
                                  Text(
                                    playStationSummary(item.playStation.values),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                if (item.kind == MediaKind.game &&
                                    (item.steamAppId != null ||
                                        item.playStation.isNotEmpty))
                                  TextButton.icon(
                                    onPressed: () => showGameAchievements(item),
                                    icon: const Icon(
                                      Icons.emoji_events_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Conquistas'),
                                  ),
                              ],
                              if (!home && item.rating > 0)
                                RatingStars(rating: item.rating, size: 14),
                              if (home &&
                                  item.episodic &&
                                  item.status == MediaStatus.active)
                                for (final release
                                    in calendar.releases
                                        .where(
                                          (release) =>
                                              release.entryId == item.id &&
                                              release.at.isAfter(
                                                DateTime.now(),
                                              ),
                                        )
                                        .take(1))
                                  Text(
                                    'Estreia: ${releaseCountdown(release.at, DateTime.now())}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelSmall,
                                  ),
                            ],
                          ),
                        ),
                        if (item.status != MediaStatus.completed)
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (item.kind == MediaKind.game)
                                IconButton(
                                  tooltip: 'Registrar atividade de jogo',
                                  color: cardActionColor(
                                    Theme.of(context).brightness,
                                  ),
                                  onPressed: savingProgress
                                      ? null
                                      : () => registerGameActivity(item),
                                  icon: const Icon(
                                    Icons.sports_esports_outlined,
                                  ),
                                )
                              else
                                IconButton(
                                  tooltip: 'Marcar progresso',
                                  color: cardActionColor(
                                    Theme.of(context).brightness,
                                  ),
                                  onPressed: savingProgress
                                      ? null
                                      : () => advanceEntry(item),
                                  icon: const Icon(Icons.check_circle_outline),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (confirmingEpisodeId == item.id)
            const Positioned.fill(
              top: 8,
              child: AbsorbPointer(child: EpisodeConfirmation()),
            ),
        ],
      ),
    ),
  );

  Future<bool> markOpenedEpisode(
    String id,
    int number,
    int? minutes,
    bool value,
  ) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final current = items[index];
    if (current.watchedEpisodes.contains(number) == value) return true;
    final next = MediaEntry.fromJson(current.toJson());
    next.setEpisodeWatched(
      number,
      value,
      at: DateTime.now(),
      minutes: minutes ?? episodeRuntimes['$id:$number'],
    );
    if (next.watchedEpisodes.contains(number) != value) return false;
    return persistOpenedEntry(index, next);
  }

  Future<bool> saveEpisodeFavorite(String id, int number, bool value) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final next = MediaEntry.fromJson(items[index].toJson());
    next.setEpisodeFavorite(number, value);
    if (next.favoriteEpisodes.contains(number) != value) return false;
    return persistOpenedEntry(index, next);
  }

  Future<bool> saveEpisodeReaction(
    String id,
    int number,
    double rating,
    String review,
    String emotion,
  ) async {
    if (savingProgress) return false;
    final index = items.indexWhere((item) => item.id == id);
    if (index < 0 || !items[index].watchedEpisodes.contains(number)) {
      return false;
    }
    final next = MediaEntry.fromJson(items[index].toJson());
    final key = 'episode:$number';
    if (rating == 0) {
      next.subRatings.remove(key);
    } else {
      next.subRatings[key] = rating;
    }
    if (review.isEmpty) {
      next.subReviews.remove(key);
    } else {
      next.subReviews[key] = review;
    }
    if (emotion.isEmpty) {
      next.subEmotions.remove(key);
    } else {
      next.subEmotions[key] = emotion;
    }
    return persistOpenedEntry(index, next);
  }

  Future<bool> persistOpenedEntry(int index, MediaEntry next) async {
    if (!mounted || savingProgress) return false;
    setState(() => savingProgress = true);
    try {
      final updated = [...items]..[index] = next;
      if (!await writeLibrary(updated)) {
        return false;
      }
      if (!mounted) return true;
      final previous = items[index];
      setState(() => items[index] = next);
      try {
        if (next.episodic &&
            (previous.status != next.status ||
                previous.progress != next.progress ||
                previous.nextUnwatched != next.nextUnwatched)) {
          await calendar.schedule(items);
          refreshCalendar();
        }
      } catch (_) {
        // The activity was saved even if notification scheduling fails.
      }
      return true;
    } finally {
      if (mounted) setState(() => savingProgress = false);
    }
  }

  Future<void> openHomeEpisode(MediaEntry item, {int? initialEpisode}) async {
    final client = ApiCacheClient(http.Client(), widget.prefs);
    Future<EpisodeInfo?> load() async {
      try {
        final key = item.kind == MediaKind.series
            ? await storage.read(key: 'tmdb') ?? ''
            : '';
        final info = await nextEpisode(
          Catalog(client),
          item,
          tmdb: key,
          episodeNumber: initialEpisode,
        );
        if (info?.minutes != null && info!.minutes! > 0) {
          episodeRuntimes['${item.id}:${initialEpisode ?? item.nextUnwatched}'] =
              info.minutes!;
        }
        return info;
      } catch (_) {
        return null;
      }
    }

    try {
      await openEpisodeDetails(
        context,
        item,
        load(),
        initialEpisode: initialEpisode,
        prefs: widget.prefs,
        loadEpisode: (number) async {
          try {
            final key = item.kind == MediaKind.series
                ? await storage.read(key: 'tmdb') ?? ''
                : '';
            return await nextEpisode(
              Catalog(client),
              item,
              tmdb: key,
              episodeNumber: number,
            );
          } catch (_) {
            return null;
          }
        },
        onOpenDetails: () => manageEpisodes(item),
        onWatched: (number, minutes, value) =>
            markOpenedEpisode(item.id, number, minutes, value),
        onFavorite: (number, value) =>
            saveEpisodeFavorite(item.id, number, value),
        onReaction: (number, rating, review, emotion) =>
            saveEpisodeReaction(item.id, number, rating, review, emotion),
      );
    } finally {
      client.close();
    }
  }

  Future<void> showGameAchievements(MediaEntry item) async {
    Future<List<({String name, bool unlocked, String description})>?>
    load() async {
      final client = http.Client();
      try {
        final key = await storage.read(key: 'steam_api_key') ?? '';
        final id = await storage.read(key: 'steam_id') ?? '';
        if (key.isEmpty || id.isEmpty || item.steamAppId == null) return null;
        return await SteamApi(
          client,
          key,
          id,
          cache: GameDetailsCache(widget.prefs),
        ).achievementDetails(item.steamAppId!);
      } finally {
        client.close();
      }
    }

    Future<
      List<({String name, String type, bool unlocked, String description})>
    >
    loadTrophies(PlayStationGame game) async {
      final client = http.Client();
      try {
        final token = await PsnSession.access(client);
        if (token == null) throw StateError('Conecte a conta PlayStation.');
        return await PlayStationApi(
          client,
          token,
          cache: GameDetailsCache(widget.prefs),
        ).trophyDetails(game);
      } finally {
        client.close();
      }
    }

    final trophies = {
      for (final game in item.playStation.values)
        if (game.id.startsWith('trophy:')) game.id: loadTrophies(game),
    };
    final pending = item.steamAppId == null ? null : load();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Conquistas · ${item.title}'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final game in item.playStation.values) ...[
                  Text(
                    game.platform,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (game.progress != null)
                    Text('Progresso: ${game.progress}%'),
                  if (game.bronze != null) Text('Bronze: ${game.bronze}'),
                  if (game.silver != null) Text('Prata: ${game.silver}'),
                  if (game.gold != null) Text('Ouro: ${game.gold}'),
                  if (game.platinum != null) Text('Platina: ${game.platinum}'),
                  if (trophies.containsKey(game.id))
                    FutureBuilder<
                      List<
                        ({
                          String name,
                          String type,
                          bool unlocked,
                          String description,
                        })
                      >
                    >(
                      future: trophies[game.id],
                      builder: (context, snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        final rows = snapshot.data;
                        if (rows == null) {
                          return const Text(
                            'Detalhes dos troféus indisponíveis.',
                          );
                        }
                        return AchievementRows(
                          rows: [
                            for (final row in rows)
                              (
                                name: row.name,
                                unlocked: row.unlocked,
                                detail:
                                    [
                                          switch (row.type) {
                                            'bronze' => 'Bronze',
                                            'silver' => 'Prata',
                                            'gold' => 'Ouro',
                                            'platinum' => 'Platina',
                                            _ => '',
                                          },
                                          row.description,
                                        ]
                                        .where((value) => value.isNotEmpty)
                                        .join(' · '),
                              ),
                          ],
                        );
                      },
                    ),
                ],
                if (pending != null)
                  FutureBuilder<
                    List<({String name, bool unlocked, String description})>?
                  >(
                    future: pending,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const LinearProgressIndicator();
                      }
                      final rows = snapshot.data;
                      if (rows == null) {
                        return Text(
                          'Steam: ${item.steamUnlocked ?? 0}/${item.steamAchievements ?? 0} · detalhes indisponíveis.',
                        );
                      }
                      return AchievementRows(
                        rows: [
                          for (final row in rows)
                            (
                              name: row.name,
                              unlocked: row.unlocked,
                              detail: row.description,
                            ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> openGameTime(String id) async {
    while (mounted) {
      final index = items.indexWhere((item) => item.id == id);
      if (index < 0) return;
      final item = items[index];
      if (!mounted) return;
      final action = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(item.title),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Tempo sincronizado (total da plataforma)'),
                  if (item.steamMinutes != null)
                    ListTile(
                      title: const Text('Steam · API'),
                      trailing: Text(durationLabel(item.steamMinutes!)),
                    ),
                  for (final game in item.playStation.values)
                    if (game.minutes != null)
                      ListTile(
                        title: Text('${game.platform} · API'),
                        trailing: Text(durationLabel(game.minutes!)),
                      ),
                  if (item.steamMinutes == null &&
                      !item.playStation.values.any(
                        (game) => game.minutes != null,
                      ))
                    const Text('Nenhum tempo sincronizado.'),
                  const Divider(),
                  Text(
                    'Registrado manualmente: ${durationLabel(item.manualGameMinutes)}',
                  ),
                  for (final (position, record) in item.history.indexed)
                    ListTile(
                      title: Text(record.label),
                      subtitle: Text(
                        '${MaterialLocalizations.of(context).formatCompactDate(record.at.toLocal())} · ${record.minutes == null ? 'Sem duração' : durationLabel(record.minutes!)}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Excluir registro manual',
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () => Navigator.pop(context, position),
                      ),
                    ),
                  const Text(
                    'Os tempos podem se sobrepor. As horas da API e as manuais são mantidas separadas.',
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(context, -1),
                    icon: const Icon(Icons.add),
                    label: const Text('Registrar sessão manual'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, -2),
                    child: const Text('Editar obra'),
                  ),
                  if (hasGameAchievements(item))
                    TextButton(
                      onPressed: () => Navigator.pop(context, -3),
                      child: const Text('Conquistas e troféus'),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fechar'),
            ),
          ],
        ),
      );
      if (!mounted || action == null) return;
      if (action == -2) {
        await edit(item);
        return;
      }
      if (action == -3) {
        await showGameAchievements(item);
        continue;
      }
      if (action == -1) {
        final minutes = await showDurationDialog(context, null);
        if (!mounted || minutes == null) continue;
        final currentIndex = items.indexWhere((entry) => entry.id == id);
        if (currentIndex < 0) return;
        final next = MediaEntry.fromJson(items[currentIndex].toJson());
        next.history.add(
          ActivityRecord(
            DateTime.now(),
            null,
            'Jogou',
            minutes: minutes > 0 ? minutes : null,
          ),
        );
        if (next.status == MediaStatus.planned) {
          next.status = MediaStatus.active;
        }
        await persistOpenedEntry(currentIndex, next);
        continue;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Excluir registro manual?'),
          content: const Text(
            'As horas sincronizadas e o progresso da obra serão mantidos.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) continue;
      final currentIndex = items.indexWhere((entry) => entry.id == id);
      if (currentIndex < 0 || action >= item.history.length) return;
      final target = item.history[action];
      final next = MediaEntry.fromJson(items[currentIndex].toJson());
      final position = next.history.indexWhere(
        (record) =>
            record.at == target.at &&
            record.label == target.label &&
            record.minutes == target.minutes,
      );
      if (position >= 0) {
        next.history.removeAt(position);
        await persistOpenedEntry(currentIndex, next);
      }
    }
  }

  Future<void> showWorkActions(MediaEntry item) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 230),
              reverseDuration: Duration(milliseconds: 180),
            ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ListTile(
                leading: Icon(
                  item.favorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                ),
                title: Text(
                  item.favorite
                      ? 'Remover dos favoritos'
                      : 'Adicionar aos favoritos',
                ),
                onTap: () => Navigator.pop(context, 'favorite'),
              ),
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('Editar obra'),
                onTap: () => Navigator.pop(context, 'edit'),
              ),
              if (hasGameAchievements(item))
                ListTile(
                  leading: const Icon(Icons.emoji_events_outlined),
                  title: const Text('Conquistas e troféus'),
                  onTap: () => Navigator.pop(context, 'achievements'),
                ),
              if (item.source.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.refresh),
                  title: const Text('Atualizar metadados'),
                  onTap: () => Navigator.pop(context, 'metadata'),
                ),
              ListTile(
                leading: const Icon(Icons.share_rounded),
                title: const Text('Compartilhar card'),
                onTap: () => Navigator.pop(context, 'share'),
              ),
              ListTile(
                leading: Icon(
                  const UIconsRR().trash,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  'Excluir obra',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'favorite':
        await toggleFavorite(item);
      case 'edit':
        await edit(item);
      case 'achievements':
        await showGameAchievements(item);
      case 'metadata':
        await refreshMetadata(item);
      case 'share':
        await openShareCard(context, item);
      case 'delete':
        await remove(item);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: widget.palette == MiauPalette.neutral
            ? const Color(0xFF405E60)
            : const Color(0xFFC0447B),
        centerTitle: true,
        toolbarHeight: 76,
        title: Image.asset(
          'assets/logo.png',
          width: 216,
          semanticLabel: 'Miauboxd',
        ),
      ),
      body: Stack(
        children: [
          PageView(
            controller: pages,
            onPageChanged: (value) => setState(() {
              tab = value;
              revealedId = null;
            }),
            children: List.generate(5, (index) => buildPage(context, index)),
          ),
          Offstage(
            child: AndroidServicesPanel(prefs: widget.prefs, active: true),
          ),
        ],
      ),
      floatingActionButton: tab != 1
          ? null
          : FloatingActionButton(
              onPressed: addOnline,
              tooltip: 'Nova obra',
              child: Icon(const UIconsRR().plus),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: selectTab,
        destinations: [
          NavigationDestination(
            icon: Icon(const UIconsRR().home),
            label: 'Início',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().search),
            label: 'Descobrir',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().heart),
            label: 'Lista',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().book_open_reader),
            label: 'Diário',
          ),
          NavigationDestination(
            icon: Icon(const UIconsRR().settings),
            label: 'Ajustes',
          ),
        ],
      ),
    );
  }
}

class MiauStatusSelector extends StatelessWidget {
  const MiauStatusSelector({
    super.key,
    required this.kind,
    required this.value,
    required this.onChanged,
  });

  final MediaKind kind;
  final MediaStatus value;
  final ValueChanged<MediaStatus> onChanged;

  IconData statusIcon(MediaStatus status) => switch (status) {
    MediaStatus.planned => Icons.favorite_border_rounded,
    MediaStatus.active => Icons.play_circle_outline_rounded,
    MediaStatus.completed => Icons.check_circle_outline_rounded,
    MediaStatus.paused => Icons.pause_circle_outline_rounded,
    MediaStatus.dropped => Icons.remove_circle_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () async {
          final selected = await showDialog<MediaStatus>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Status da obra'),
              content: SizedBox(
                width: 360,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final status in MediaStatus.values)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Material(
                            color: status == value
                                ? colors.primaryContainer
                                : colors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(20),
                            child: ListTile(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              leading: Icon(
                                statusIcon(status),
                                color: colors.primary,
                              ),
                              title: Text(
                                statusLabel(kind, status),
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              trailing: status == value
                                  ? Icon(
                                      Icons.check_rounded,
                                      color: colors.primary,
                                    )
                                  : null,
                              onTap: () => Navigator.pop(context, status),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancelar'),
                ),
              ],
            ),
          );
          if (selected != null && context.mounted) onChanged(selected);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              Icon(statusIcon(value), color: colors.onPrimaryContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Status da obra',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    Text(
                      statusLabel(kind, value),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.expand_more_rounded, color: colors.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

class EntryDialog extends StatefulWidget {
  const EntryDialog({super.key, required this.kind, this.entry});

  final MediaKind kind;
  final MediaEntry? entry;

  @override
  State<EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<EntryDialog> {
  late final title = TextEditingController(text: widget.entry?.title);
  late final synopsis = TextEditingController(text: widget.entry?.synopsis);
  late final total = TextEditingController(text: '${widget.entry?.total ?? 0}');
  late final progress = TextEditingController(
    text: '${widget.entry?.progress ?? 0}',
  );
  late final review = TextEditingController(text: widget.entry?.review);
  late MediaStatus status = widget.entry?.status ?? MediaStatus.planned;
  late double rating = widget.entry?.rating ?? 0;
  late bool favorite = widget.entry?.favorite ?? false;
  final form = GlobalKey<FormState>();
  bool get imported => widget.entry?.source.isNotEmpty ?? false;

  @override
  void dispose() {
    title.dispose();
    synopsis.dispose();
    total.dispose();
    progress.dispose();
    review.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
    constraints: const BoxConstraints(maxWidth: 560),
    title: Text(widget.entry == null ? 'Nova obra' : 'Detalhes da obra'),
    clipBehavior: Clip.antiAlias,
    contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
    actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
    content: SizedBox(
      width: 560,
      child: ClipRect(
        child: SingleChildScrollView(
          clipBehavior: Clip.hardEdge,
          padding: const EdgeInsets.only(bottom: 16),
          child: Form(
            key: form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.entry != null) ...[
                  Center(
                    child: MediaPoster(url: widget.entry!.poster, height: 180),
                  ),
                  Text(widget.entry!.externalRating),
                  if (widget.entry!.runtimeMinutes != null &&
                      widget.entry!.runtimeMinutes! > 0)
                    Text(
                      'Duração: ${formatRuntime(widget.entry!.runtimeMinutes!)}',
                    ),
                  if (widget.kind == MediaKind.game)
                    GameEstimatePanel(entry: widget.entry!),
                  Text(widget.entry!.source),
                  SelectableText(widget.entry!.sourceUrl),
                  if (widget.entry!.status != MediaStatus.planned)
                    OutlinedButton.icon(
                      onPressed: () => openShareCard(context, widget.entry!),
                      icon: const Icon(Icons.share_outlined),
                      label: const Text('Compartilhar card'),
                    ),
                ],
                if (imported) ...[
                  const SizedBox(height: 12),
                  Text(
                    widget.entry!.title,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Sinopse',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    widget.entry!.synopsis.isEmpty
                        ? 'Sinopse indisponível.'
                        : widget.entry!.synopsis,
                  ),
                ] else ...[
                  TextFormField(
                    controller: title,
                    decoration: const InputDecoration(labelText: 'Título'),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Informe um título'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: synopsis,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Sinopse'),
                  ),
                ],
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Favorito'),
                  secondary: Icon(
                    favorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                  ),
                  value: favorite,
                  onChanged: (value) => setState(() => favorite = value),
                ),
                MiauStatusSelector(
                  kind: widget.kind,
                  value: status,
                  onChanged: (value) => setState(() {
                    status = value;
                    final count = int.tryParse(total.text) ?? 0;
                    if (status == MediaStatus.completed && count > 0) {
                      progress.text = '$count';
                    }
                  }),
                ),
                if (widget.kind == MediaKind.series ||
                    widget.kind == MediaKind.anime) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: total,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Total de episódios',
                      helperText: '0 = desconhecido',
                    ),
                    validator: (value) => (int.tryParse(value ?? '') ?? -1) < 0
                        ? 'Total inválido'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: progress,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Episódios vistos',
                    ),
                    validator: (value) {
                      final count = int.tryParse(value ?? '') ?? -1;
                      final limit = int.tryParse(total.text) ?? 0;
                      return count < 0 || (limit > 0 && count > limit)
                          ? 'Progresso inválido'
                          : null;
                    },
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  'Minha avaliação: ${rating == 0 ? 'Sem nota' : rating}',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Center(
                  child: RatingStars(
                    rating: rating,
                    onChanged: (value) => setState(() => rating = value),
                  ),
                ),
                SliderTheme(
                  data: SliderTheme.of(
                    context,
                  ).copyWith(showValueIndicator: ShowValueIndicator.never),
                  child: Slider(
                    value: rating,
                    max: 5,
                    divisions: 10,
                    onChanged: (value) => setState(() => rating = value),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: review,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Resenha (opcional)',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          if (!form.currentState!.validate()) return;
          final count = int.tryParse(total.text) ?? 0;
          var watched = int.tryParse(progress.text) ?? 0;
          if (status == MediaStatus.completed && count > 0) {
            watched = count;
          }
          Navigator.pop(
            context,
            MediaEntry(
              id:
                  widget.entry?.id ??
                  DateTime.now().microsecondsSinceEpoch.toString(),
              title: title.text.trim(),
              kind: widget.kind,
              synopsis: synopsis.text,
              status: status,
              total: count,
              progress: watched,
              rating: rating,
              review: review.text,
              poster: widget.entry?.poster ?? '',
              externalRating: widget.entry?.externalRating ?? '',
              source: widget.entry?.source ?? '',
              sourceUrl: widget.entry?.sourceUrl ?? '',
              externalIds: widget.entry?.externalIds ?? const [],
              history: widget.entry?.history,
              favorite: favorite,
              favoriteEpisodes: widget.entry?.favoriteEpisodes,
              playtimeSnapshots: widget.entry?.playtimeSnapshots,
              steamAppId: widget.entry?.steamAppId,
              steamMinutes: widget.entry?.steamMinutes,
              steamUnlocked: widget.entry?.steamUnlocked,
              steamAchievements: widget.entry?.steamAchievements,
              steamLastPlayed: widget.entry?.steamLastPlayed,
              playStation: widget.entry?.playStation,
              subRatings: widget.entry?.subRatings,
              subReviews: widget.entry?.subReviews,
              subEmotions: widget.entry?.subEmotions,
              releaseYear: widget.entry?.releaseYear ?? '',
              runtimeMinutes: widget.entry?.runtimeMinutes,
              genres: widget.entry?.genres ?? const [],
              platforms: widget.entry?.platforms ?? const [],
              watchedEpisodes:
                  widget.entry != null &&
                      watched == widget.entry!.progress &&
                      (count == 0 ||
                          widget.entry!.watchedEpisodes.every(
                            (n) => n <= count,
                          )) &&
                      !(status == MediaStatus.completed && count > 0)
                  ? widget.entry!.watchedEpisodes
                  : null,
            ),
          );
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}

Future<int?> showDurationDialog(BuildContext context, int? initial) async {
  return showDialog<int>(
    context: context,
    builder: (_) => ActivityDurationDialog(initial: initial),
  );
}

class ActivityDurationDialog extends StatefulWidget {
  const ActivityDurationDialog({super.key, this.initial});
  final int? initial;

  @override
  State<ActivityDurationDialog> createState() => _ActivityDurationDialogState();
}

class _ActivityDurationDialogState extends State<ActivityDurationDialog> {
  late final controller = TextEditingController(
    text: widget.initial?.toString() ?? '',
  );
  final form = GlobalKey<FormState>();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Tempo da atividade'),
    content: Form(
      key: form,
      child: TextFormField(
        controller: controller,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Minutos (opcional)'),
        validator: (value) {
          if (value == null || value.trim().isEmpty) return null;
          final number = int.tryParse(value.trim());
          return number == null || number < 1 || number > 100000
              ? 'Informe uma duração válida.'
              : null;
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, 0),
        child: const Text('Sem duração'),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, int.tryParse(controller.text.trim()) ?? 0);
          }
        },
        child: const Text('Salvar'),
      ),
    ],
  );
}

class AppVersion extends StatefulWidget {
  const AppVersion({super.key});
  @override
  State<AppVersion> createState() => _AppVersionState();
}

class _AppVersionState extends State<AppVersion> {
  late final info = PackageInfo.fromPlatform();
  @override
  Widget build(BuildContext context) => FutureBuilder<PackageInfo>(
    future: info,
    builder: (context, snapshot) => Text(
      '${snapshot.hasData ? 'Versão ${snapshot.data!.version}' : 'Versão indisponível'}\nDesenvolvido por: Clara Cavalcante',
    ),
  );
}

class MiauSlideTransitions extends PageTransitionsBuilder {
  const MiauSlideTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 250);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final incoming = Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutCubic));
    final outgoing = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-1, 0),
    ).chain(CurveTween(curve: Curves.easeOutCubic));
    return SlideTransition(
      position: secondaryAnimation.drive(outgoing),
      child: SlideTransition(position: animation.drive(incoming), child: child),
    );
  }
}

class AchievementRows extends StatefulWidget {
  const AchievementRows({super.key, required this.rows});
  final List<({String name, bool unlocked, String detail})> rows;

  @override
  State<AchievementRows> createState() => _AchievementRowsState();
}

class _AchievementRowsState extends State<AchievementRows> {
  bool? unlocked;

  @override
  Widget build(BuildContext context) {
    final count = widget.rows.where((row) => row.unlocked).length;
    final visible = widget.rows.where(
      (row) => unlocked == null || row.unlocked == unlocked,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count/${widget.rows.length} desbloqueados',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (widget.rows.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: LinearProgressIndicator(
              value: count / widget.rows.length,
              borderRadius: BorderRadius.circular(8),
              semanticsLabel: 'Progresso de conquistas',
            ),
          ),
        Wrap(
          spacing: 4,
          children: [
            for (final option in [null, true, false])
              ChoiceChip(
                label: Text(
                  option == null
                      ? 'Todos'
                      : option
                      ? 'Obtidos'
                      : 'Bloqueados',
                ),
                selected: unlocked == option,
                onSelected: (_) => setState(() => unlocked = option),
              ),
          ],
        ),
        for (final row in visible)
          Card(
            elevation: 0,
            child: ListTile(
              leading: Icon(
                row.unlocked
                    ? Icons.check_circle_rounded
                    : Icons.lock_outline_rounded,
                color: row.unlocked
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              title: Text(row.name),
              subtitle: Text(
                [
                  if (row.detail.isNotEmpty) row.detail,
                  row.unlocked ? 'Obtido' : 'Bloqueado',
                ].join(' · '),
              ),
            ),
          ),
        if (visible.isEmpty) const Text('Nenhuma conquista neste filtro.'),
      ],
    );
  }
}

IconData mediaKindIcon(MediaKind kind) => switch (kind) {
  MediaKind.series => Icons.tv_rounded,
  MediaKind.film => Icons.movie_outlined,
  MediaKind.anime => Icons.auto_awesome_rounded,
  MediaKind.game => Icons.sports_esports_outlined,
};

String formatRuntime(int minutes) => minutes < 60
    ? '$minutes min'
    : minutes % 60 == 0
    ? '${minutes ~/ 60}h'
    : '${minutes ~/ 60}h ${minutes % 60}min';

bool hasGameAchievements(MediaEntry entry) =>
    entry.kind == MediaKind.game &&
    (entry.steamAppId != null || entry.playStation.isNotEmpty);

List<String> gameSourceLabels(MediaEntry entry) {
  if (entry.kind != MediaKind.game) return const [];
  return <String>{
    if (entry.steamAppId != null ||
        entry.steamMinutes != null ||
        entry.source.toLowerCase() == 'steam')
      'Steam',
    for (final game in entry.playStation.values)
      if (game.platform.trim().isNotEmpty)
        game.platform.trim()
      else
        'PlayStation',
    if (entry.playStation.isEmpty &&
        entry.source.toLowerCase().contains('playstation'))
      'PlayStation',
  }.toList();
}

class GameSourceLabels extends StatelessWidget {
  const GameSourceLabels({super.key, required this.entry});
  final MediaEntry entry;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        for (final label in gameSourceLabels(entry))
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colors.onSecondaryContainer,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

String lastSyncLabel(int? timestamp) {
  if (timestamp == null || timestamp <= 0) return 'Ainda não sincronizado';
  final date = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
  String pad(int value) => value.toString().padLeft(2, '0');
  return 'Última sincronização: ${pad(date.day)}/${pad(date.month)}/${date.year} ${pad(date.hour)}:${pad(date.minute)}';
}

enum GamePlatformFilter { all, steam, playstation, unlinked }

bool matchesGamePlatform(MediaEntry entry, GamePlatformFilter filter) {
  if (filter == GamePlatformFilter.all) return true;
  if (entry.kind != MediaKind.game) return false;
  final steam =
      entry.steamAppId != null ||
      entry.steamMinutes != null ||
      entry.source.toLowerCase() == 'steam';
  final ps =
      entry.playStation.isNotEmpty ||
      entry.source.toLowerCase().contains('playstation');
  return switch (filter) {
    GamePlatformFilter.all => true,
    GamePlatformFilter.steam => steam,
    GamePlatformFilter.playstation => ps,
    GamePlatformFilter.unlinked => !steam && !ps,
  };
}

Color cardActionColor(Brightness brightness) =>
    brightness == Brightness.dark ? Colors.white : Colors.black87;

class GamePlatformChips extends StatelessWidget {
  const GamePlatformChips({
    super.key,
    required this.selected,
    required this.onChanged,
  });
  final GamePlatformFilter selected;
  final ValueChanged<GamePlatformFilter> onChanged;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final value in GamePlatformFilter.values)
        ChoiceChip(
          visualDensity: VisualDensity.compact,
          label: Text(switch (value) {
            GamePlatformFilter.all => 'Todas as plataformas',
            GamePlatformFilter.steam => 'Steam',
            GamePlatformFilter.playstation => 'PlayStation',
            GamePlatformFilter.unlinked => 'Sem vínculo',
          }),
          selected: selected == value,
          onSelected: (_) => onChanged(value),
        ),
    ],
  );
}

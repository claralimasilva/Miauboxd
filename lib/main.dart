import 'dart:io';
import 'dart:math';
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'cloud_backup.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uicons_regular_rounded/uicons_regular_rounded.dart';
import 'package:url_launcher/url_launcher.dart';

import 'library.dart';
import 'miau_rewards.dart';
import 'miau_rewards_page.dart';
import 'game_completion.dart';
import 'home_widgets.dart';
import 'collections_page.dart';
import 'library_index.dart';
import 'library_query.dart';
import 'work_availability.dart';
import 'game_details_cache.dart';
import 'library_store.dart';
import 'library_repository.dart';
import 'library_mutations.dart';
import 'cache_store.dart';
import 'miau_dev.dart';
import 'performance_diagnostics.dart';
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
import 'onboarding.dart';

export 'library_index.dart' show GamePlatformFilter, matchesGamePlatform;

part 'library_screen.dart';
part 'library_persistence_actions.dart';
part 'library_work_actions.dart';
part 'library_activity_actions.dart';
part 'library_episode_actions.dart';
part 'library_cards.dart';
part 'library_pages.dart';
part 'library_settings_page.dart';
part 'library_browser.dart';
part 'library_diary.dart';
part 'library_sync.dart';
part 'library_game_actions.dart';
part 'entry_dialogs.dart';
part 'app_widgets.dart';
part 'game_widgets.dart';

Future<void> main() async {
  final startup = Stopwatch()..start();
  WidgetsFlutterBinding.ensureInitialized();
  PerformanceDiagnostics.attach();
  // Bound decoded image retention; disk-backed posters remain available.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 * 1024 * 1024;
  final prefs = await SharedPreferences.getInstance();
  try {
    final database = Stopwatch()..start();
    final store = await LibraryStore.open(prefs, preload: false);
    final entries = await store.read();
    PerformanceDiagnostics.databaseMs = database.elapsedMilliseconds;
    unawaited(CacheStore.initialize(prefs));
    runApp(
      MiauboxdApp(
        prefs: prefs,
        store: store,
        initialEntries: entries,
        enableOnboarding: true,
      ),
    );
    unawaited(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) {
        PerformanceDiagnostics.startupMs = startup.elapsedMilliseconds;
      }),
    );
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
    this.enableOnboarding = false,
  });
  final bool enableOnboarding;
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
  late bool showOnboarding =
      widget.enableOnboarding &&
      !(widget.prefs.getBool(onboardingKey) ?? false);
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
    locale: const Locale('pt', 'BR'),
    supportedLocales: const [Locale('pt', 'BR')],
    // ignore: deprecated_member_use
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    debugShowCheckedModeBanner: false,
    theme: widget.theme(Brightness.light, palette: palette),
    darkTheme: widget.theme(Brightness.dark, palette: palette),
    themeMode: mode,
    home: showOnboarding
        ? MiauOnboarding(
            prefs: widget.prefs,
            onFinished: () => setState(() => showOnboarding = false),
          )
        : LibraryScreen(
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

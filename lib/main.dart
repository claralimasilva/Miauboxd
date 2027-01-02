import 'dart:convert';
import 'dart:math';
import 'dart:async';
import 'dart:typed_data' show Uint8List;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'miau_action_feedback.dart';

import 'package:flutter/services.dart'
    show MissingPluginException, SystemUiOverlayStyle;
import 'package:flutter_localizations/flutter_localizations.dart';

import 'cloud_backup.dart';
import 'miau_oauth_browser.dart';
import 'web_share_navigation.dart';
import 'platform_support.dart';
import 'adaptive_library_sidebar.dart';
import 'work_details_presentation.dart';
import 'database_bootstrap.dart';
import 'web_startup_status.dart';
import 'integration_credential_backup.dart';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uicons_regular_rounded/uicons_regular_rounded.dart';
import 'package:url_launcher/url_launcher.dart';

import 'library.dart';
import 'local_review_media.dart';
import 'miauyomi_chapter_history.dart';
import 'miauyomi_chapter_history_panel.dart';
import 'book_credits_panel.dart';
import 'book_cover_recovery.dart';
import 'book_gallery_cover.dart';
import 'cover_image_cache.dart';
import 'cover_repair_notification.dart';
import 'kosync_settings_tile.dart';
import 'local_comic_actions.dart';
import 'local_comic_store.dart';
import 'local_epub.dart' show LocalBookFileMetadata;
import 'local_epub_reader.dart';
import 'gutenberg_catalog_widgets.dart';
import 'gutenberg_catalog.dart';
import 'personal_book_catalog.dart';
import 'miau_rewards.dart';
import 'miau_rewards_page.dart';
import 'game_completion.dart';
import 'home_widgets.dart';
import 'collections_page.dart';
import 'library_index.dart';
import 'library_query.dart';
import 'home_section_order.dart';
import 'work_availability.dart';
import 'discover_game_identity.dart';
import 'discover_preferences.dart' show discoverSubscriptionsKey;
import 'work_credits_panel.dart';
import 'work_similar_panel.dart';
import 'game_details_cache.dart';
import 'library_store.dart';
import 'library_repository.dart';
import 'library_mutations.dart';
import 'cache_store.dart';
import 'miau_dev.dart';
import 'dev_events.dart';
import 'app_failure.dart';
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
import 'work_reminders.dart';
import 'releases.dart';
import 'statistics_page.dart';
import 'patinhas_campaign.dart';
import 'miau_awards.dart';
import 'miau_award_service.dart';
import 'miau_awards_page.dart' show showAwardNominationNotice;
import 'profile_summary.dart';
import 'social_profile_view.dart';
import 'profile_faq_page.dart';
import 'social_profile_page.dart';
import 'miauyomi_handoff.dart';
import 'travel_media_receiver.dart';
import 'miauyomi_cover_repair.dart';
import 'manga_catalog.dart' show MangaCatalog;
import 'social_profile_link.dart';
import 'manga_handoff_dialog.dart';
import 'social_search_results.dart';
import 'artist_search_results.dart';
import 'artist_collection_plan.dart';
import 'artist_statistics_page.dart';
import 'artist_collection_picker.dart';
import 'collections.dart';
import 'artist_favorite_widgets.dart';
import 'search_intent_model.dart';
import 'social_connections.dart';
import 'social_profiles.dart';
import 'notification_opening_gate.dart';
import 'notification_defaults.dart';
import 'social_notifications_page.dart';
import 'social_notifications.dart';
import 'social_remote_library.dart' show SocialFeedCache;
import 'friends_work.dart';
import 'friends_work_auto_sync.dart';
import 'android_social_push.dart';
import 'social_library.dart';
import 'social_review_projection.dart';
import 'statistics.dart';
import 'share_card.dart';
import 'episode_preview.dart';
import 'api_cache.dart';
import 'book_catalog.dart';
import 'catalog_synopsis.dart';
import 'mal_catalog_api.dart' show withRestrictedSelectionAttribution;
import 'catalog.dart';
import 'episode_list.dart';
import 'episode_confirmation.dart';
import 'catalog_screen.dart';
import 'discover_comics.dart';
import 'discover_hidden.dart';
import 'discover_hidden_page.dart';
import 'web_push_tile.dart';
import 'web_push_devices.dart';
import 'rating_stars.dart';
import 'film_experience_dialog.dart';
import 'review_status_prompt.dart';
import 'social_review_widgets.dart';
import 'external_reviews_panel.dart';
import 'android_services_panel.dart';
import 'backup_panel.dart';
import 'cloud_backup_panel.dart';
import 'cloud_foreground_refresh.dart';
import 'miau_reconnect_notice.dart';
import 'shared_catalog.dart';
import 'onboarding.dart';
import 'experience_preferences.dart';
import 'empty_library.dart';
import 'bulk_delete_page.dart';

export 'library_index.dart' show GamePlatformFilter, matchesGamePlatform;

import 'game_prices.dart';
import 'price_alerts.dart';
import 'miau_spacing.dart';

part 'library_screen.dart';
part 'library_persistence_actions.dart';
part 'library_work_actions.dart';
part 'library_activity_actions.dart';
part 'library_episode_actions.dart';
part 'library_cards.dart';
part 'library_epub_actions.dart';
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
  DevEvents.attach();
  // Bound decoded image retention; disk-backed posters remain available.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 * 1024 * 1024;
  final prefs = await SharedPreferences.getInstance();
  var returningAccount = false;
  if (isWebRuntime) {
    final client = http.Client();
    try {
      final oauth = MiauCloud.configuredMiauOAuth(client);
      if (oauth != null) {
        returningAccount = MiauOAuthBrowser.capture(oauth.redirectUri);
      }
    } finally {
      client.close();
    }
  }
  final sharedDestination = captureWebShareLink();
  try {
    initializeDatabaseBackend();
    final database = Stopwatch()..start();
    final store = await LibraryStore.open(prefs, preload: false);
    final entries = await store.read();
    PerformanceDiagnostics.databaseMs = database.elapsedMilliseconds;
    unawaited(CacheStore.initialize(prefs));
    markWebStartupReady();
    runApp(
      MiauboxdApp(
        prefs: prefs,
        store: store,
        initialEntries: entries,
        enableOnboarding: true,
        returningAccount: returningAccount,
        sharedDestination: sharedDestination,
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

enum MiauPalette {
  original(
    'Original',
    0xFFC0447B,
    0xFFFFF3F7,
    0xFF191419,
    0xFF302630,
    0xFFC0447B,
  ),
  neutral('Neutro', 0xFF527A78, 0xFFF3F6F5, 0xFF151B1C, 0xFF253031, 0xFF405E60),
  lavender(
    'Lavanda',
    0xFF8163B4,
    0xFFF4EEFF,
    0xFF1B1623,
    0xFF30283D,
    0xFF7656A6,
  ),
  matcha('Matcha', 0xFF64834D, 0xFFF1F6E9, 0xFF171C14, 0xFF293323, 0xFF4F6D3C),
  peach('Pêssego', 0xFFBC795A, 0xFFFFF2E8, 0xFF221813, 0xFF3A2A22, 0xFF995B40),
  sky('Céu', 0xFF527FAF, 0xFFEEF6FF, 0xFF141D27, 0xFF253445, 0xFF406A96);

  const MiauPalette(
    this.label,
    this.seed,
    this.light,
    this.dark,
    this.darkCard,
    this.header,
  );
  final String label;
  final int seed, light, dark, darkCard, header;
}

class MiauboxdApp extends StatefulWidget {
  const MiauboxdApp({
    super.key,
    required this.prefs,
    this.store,
    this.initialEntries,
    this.enableOnboarding = false,
    this.returningAccount = false,
    this.sharedDestination,
  });
  final bool enableOnboarding;
  final bool returningAccount;
  final Uri? sharedDestination;
  final LibraryStore? store;
  final List<MediaEntry>? initialEntries;

  final SharedPreferences prefs;

  @override
  State<MiauboxdApp> createState() => _MiauboxdAppState();

  ThemeData theme(
    Brightness brightness, {
    MiauPalette palette = MiauPalette.original,
    bool highContrast = false,
  }) {
    final colors = ColorScheme.fromSeed(
      seedColor: Color(palette.seed),
      brightness: brightness,
      contrastLevel: highContrast ? 1.0 : 0.0,
    );
    final base = ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: brightness == Brightness.light
          ? Color(palette.light)
          : Color(palette.dark),
      useMaterial3: true,
      fontFamily: 'Nunito',
      cardTheme: CardThemeData(
        color: brightness == Brightness.light
            ? Colors.white
            : Color(palette.darkCard),
        surfaceTintColor: Colors.transparent,
        shadowColor: Color(palette.seed).withValues(alpha: .12),
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: highContrast
              ? BorderSide(color: colors.outline)
              : BorderSide.none,
        ),
      ),
      // Keep the foreground paired with its actual surface in every palette.
      // Do not globally override IconButton foreground: filled buttons need
      // their own onPrimary/onSecondaryContainer foreground.
      iconTheme: IconThemeData(size: 22, color: colors.onSurface),
      primaryIconTheme: IconThemeData(size: 22, color: colors.onPrimary),
      appBarTheme: AppBarTheme(
        foregroundColor: colors.onSurface,
        iconTheme: IconThemeData(color: colors.onSurface, size: 24),
        actionsIconTheme: IconThemeData(color: colors.onSurface, size: 24),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: brightness == Brightness.dark
            ? colors.onSurface
            : colors.onSurfaceVariant,
      ),
      popupMenuTheme: PopupMenuThemeData(iconColor: colors.onSurface),
      expansionTileTheme: ExpansionTileThemeData(
        iconColor: colors.onSurface,
        collapsedIconColor: colors.onSurfaceVariant,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colors.primaryContainer,
        foregroundColor: colors.onPrimaryContainer,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        showDragHandle: true,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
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
        indicatorColor: colors.secondaryContainer,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? colors.onSecondaryContainer
                : colors.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStatePropertyAll(
          text.labelMedium?.copyWith(
            fontFamily: 'Nunito',
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      textTheme: text.copyWith(
        displayLarge: text.displayLarge?.copyWith(fontFamily: 'Quicksand'),
        displayMedium: text.displayMedium?.copyWith(fontFamily: 'Quicksand'),
        displaySmall: text.displaySmall?.copyWith(fontFamily: 'Quicksand'),
        headlineLarge: text.headlineLarge?.copyWith(fontFamily: 'Quicksand'),
        headlineMedium: text.headlineMedium?.copyWith(fontFamily: 'Quicksand'),
        headlineSmall: text.headlineSmall?.copyWith(fontFamily: 'Quicksand'),
        titleLarge: text.titleLarge?.copyWith(fontFamily: 'Quicksand'),
        titleMedium: text.titleMedium?.copyWith(fontFamily: 'Quicksand'),
        titleSmall: text.titleSmall?.copyWith(fontFamily: 'Quicksand'),
      ),
    );
  }
}

class _MiauboxdAppState extends State<MiauboxdApp> {
  final _reconnectNoticeSession = MiauReconnectNoticeSession();
  late List<MediaEntry>? currentEntries = widget.initialEntries;
  late bool returningAccount = widget.returningAccount;
  late Uri? sharedDestination = widget.sharedDestination;
  Future<bool> restoreWelcome(List<MediaEntry> next) async {
    if (!await LibraryRepository(
      widget.prefs,
      store: widget.store,
    ).save(next, assignIncarnations: false, replaceLocalMedia: true)) {
      return false;
    }
    if (mounted) setState(() => currentEntries = List.of(next));
    return true;
  }

  void accountReset() {
    if (mounted) {
      setState(() {
        currentEntries = [];
        showOnboarding = true;
        returningAccount = false;
        sharedDestination = null;
        clearWebShareLink();
      });
    }
  }

  late bool showOnboarding =
      widget.enableOnboarding &&
      widget.sharedDestination == null &&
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
    highContrastTheme: widget.theme(
      Brightness.light,
      palette: palette,
      highContrast: true,
    ),
    highContrastDarkTheme: widget.theme(
      Brightness.dark,
      palette: palette,
      highContrast: true,
    ),
    themeMode: mode,
    // Reserve the real Android system navigation inset at the navigator level.
    // SafeArea consumes the inset so nested pages do not add it a second time.
    builder: (context, child) => ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(top: false, child: child ?? const SizedBox.shrink()),
    ),
    home: showOnboarding
        ? MiauOnboarding(
            prefs: widget.prefs,
            entries: currentEntries ?? const [],
            restore: restoreWelcome,
            suggestFollows: true,
            onFinished: () => setState(() {
              showOnboarding = false;
              returningAccount = false;
            }),
          )
        : LibraryScreen(
            prefs: widget.prefs,
            store: widget.store,
            initialEntries: currentEntries,
            reconnectNoticeSession: _reconnectNoticeSession,
            onAccountReset: accountReset,
            initialTab: returningAccount ? 4 : 0,
            sharedDestination: sharedDestination,
            onSharedDestinationConsumed: () {
              sharedDestination = null;
              clearWebShareLink();
            },
            themeMode: mode,
            onThemeChanged: changeTheme,
            palette: palette,
            onPaletteChanged: changePalette,
          ),
  );
}

const kinds = ['Séries', 'Filmes', 'Animes', 'Jogos', 'Livros'];
String statusLabel(MediaKind kind, MediaStatus status) {
  if (kind == MediaKind.book) {
    return switch (status) {
      MediaStatus.planned => 'Quero ler',
      MediaStatus.active => 'Lendo',
      MediaStatus.completed => 'Lido',
      MediaStatus.paused => 'Pausado',
      MediaStatus.dropped => 'Abandonei',
      MediaStatus.notGame => 'Quero ler',
    };
  }
  final game = kind == MediaKind.game;
  return switch (status) {
    MediaStatus.planned => game ? 'Quero jogar' : 'Quero assistir',
    MediaStatus.active => game ? 'Jogando' : 'Assistindo',
    MediaStatus.completed => game ? 'Concluído' : 'Assistido',
    MediaStatus.paused => 'Pausado',
    MediaStatus.dropped => 'Abandonado',
    MediaStatus.notGame => 'Não é um jogo',
  };
}

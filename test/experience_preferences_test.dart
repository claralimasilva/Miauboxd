// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/experience_preferences.dart';
import 'package:miauboxd/empty_library.dart';
import 'package:miauboxd/library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'all palettes have distinct backgrounds and retain light/dark modes',
    () async {
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      });
      final app = MiauboxdApp(prefs: await SharedPreferences.getInstance());
      expect(MiauPalette.values.length, 6);
      final light = <Color>{};
      for (final palette in MiauPalette.values) {
        final day = app.theme(Brightness.light, palette: palette);
        final night = app.theme(Brightness.dark, palette: palette);
        expect(day.brightness, Brightness.light);
        expect(night.brightness, Brightness.dark);
        expect(
          day.scaffoldBackgroundColor,
          isNot(night.scaffoldBackgroundColor),
        );
        light.add(day.scaffoldBackgroundColor);
      }
      expect(light.length, 6);
    },
  );

  test(
    'spoiler protection is optional and only affects unwatched episodes',
    () async {
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(hideEpisodeSpoilers(prefs, false), isFalse);
      await prefs.setBool(spoilerProtectionKey, true);
      expect(hideEpisodeSpoilers(prefs, false), isTrue);
      expect(hideEpisodeSpoilers(prefs, true), isFalse);
    },
  );

  test('each media category selects its own illustration', () {
    expect(emptyLibraryArtwork(MediaKind.series), 'assets/empty_series.png');
    expect(emptyLibraryArtwork(MediaKind.film), 'assets/empty_films.png');
    expect(emptyLibraryArtwork(MediaKind.anime), 'assets/empty_anime.png');
    expect(emptyLibraryArtwork(MediaKind.game), 'assets/empty_games.png');
    expect(emptyLibraryArtwork(null), isNull);
    expect(emptyLibraryArtwork(MediaKind.game, favorites: true), isNull);
  });

  testWidgets('empty state remains readable at large text scale', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: SingleChildScrollView(
              child: MiauEmptyLibrary(kind: MediaKind.game, tab: 2),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Sua lista está vazia.'), findsOneWidget);
    expect(
      find.text('Encontre jogos em Descobrir e adicione à sua lista.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  test(
    'episode undo restores exact history and rejects newer changes',
    () async {
      var entry = MediaEntry(
        id: 'a',
        title: 'Series',
        kind: MediaKind.series,
        total: 3,
      );
      final undo = EpisodeUndoSession(() => entry, (previous) async {
        entry = previous;
        return true;
      });
      await undo.record(() async {
        entry.setEpisodeWatched(1, true, at: DateTime.utc(2026));
        return true;
      });
      expect(undo.available, isTrue);
      expect(entry.history, hasLength(1));
      expect(await undo.undo(), isNotNull);
      expect(entry.history, isEmpty);
      expect(entry.watchedEpisodes, isEmpty);
      await undo.record(() async {
        entry.setEpisodeWatched(1, true);
        return true;
      });
      entry.favorite = true;
      expect(await undo.undo(), isNull);
      expect(entry.favorite, isTrue);
      expect(entry.watchedEpisodes, {1});
    },
  );

  test(
    'haptic preference suppresses the platform call when disabled',
    () async {
      SharedPreferences.setMockInitialValues({
        'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
        'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      });
      final prefs = await SharedPreferences.getInstance();
      var calls = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls++;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await miauHaptic(prefs);
      expect(calls, 1);
      await prefs.setBool(hapticFeedbackKey, false);
      await miauHaptic(prefs);
      expect(calls, 1);
    },
  );

  testWidgets('interactive stars have 48 pixel targets and allow half stars', (
    tester,
  ) async {
    var selected = 0.0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: RatingStars(
              rating: 0,
              onChanged: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    final targets = find.descendant(
      of: find.byType(RatingStars),
      matching: find.byType(GestureDetector),
    );
    expect(targets, findsNWidgets(5));
    final box = tester.getRect(targets.first);
    expect(box.width, greaterThanOrEqualTo(48));
    expect(box.height, greaterThanOrEqualTo(48));
    await tester.tapAt(box.topLeft + const Offset(8, 24));
    expect(selected, .5);
  });

  testWidgets('library cover opens a matching Hero on a page route', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MiauboxdApp(
        prefs: prefs,
        initialEntries: [
          MediaEntry(
            id: 'hero-film',
            title: 'Filme Hero',
            kind: MediaKind.film,
            status: MediaStatus.active,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final cover = find.byWidgetPredicate(
      (widget) => widget is Hero && widget.tag == 'library-cover:0:hero-film',
    );
    expect(cover, findsOneWidget);
    await tester.tap(cover);
    await tester.pumpAndSettle();
    expect(find.byType(EntryDialog), findsOneWidget);
    expect(cover, findsOneWidget);
    final context = tester.element(find.byType(EntryDialog));
    expect(ModalRoute.of(context), isA<PageRoute<MediaEntry>>());
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.byType(EntryDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

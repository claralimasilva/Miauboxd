// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/personal_profile.dart';
import 'package:miauboxd/profile_summary.dart';

void main() {
  test('profile aggregates unique works, history and positive ratings', () {
    final date = DateTime.utc(2026, 12, 1);
    final episode = ActivityRecord(date, 1, 'Assistido', minutes: 45);
    final entries = [
      MediaEntry(
        id: 's',
        title: 'Título privado',
        kind: MediaKind.series,
        status: MediaStatus.completed,
        favorite: true,
        rating: 4,
        history: [episode, episode],
      ),
      MediaEntry(
        id: 'f',
        title: 'Filme',
        kind: MediaKind.film,
        status: MediaStatus.completed,
        rating: 5,
        history: [ActivityRecord(date, null, 'Assistido', minutes: 90)],
      ),
      MediaEntry(
        id: 'g',
        title: 'Jogo',
        kind: MediaKind.game,
        status: MediaStatus.active,
        steamMinutes: 500,
        history: [ActivityRecord(date, null, 'Jogado', minutes: 60)],
      ),
      MediaEntry(id: 'a', title: 'Anime', kind: MediaKind.anime),
    ];
    final profile = ProfileSummary([...entries, entries.first]);
    expect(profile.total, 4);
    expect(profile.completed[MediaKind.series], 1);
    expect(profile.completed[MediaKind.film], 1);
    expect(profile.completed[MediaKind.game], 0);
    expect(profile.active, 1);
    expect(profile.favorites, 1);
    expect(profile.episodes, 1);
    expect(profile.watchedMinutes, 135);
    expect(profile.manualGameMinutes, 60);
    expect(profile.averageRating, 4.5);
    expect(ProfileSummary([]).averageRating, isNull);
  });

  testWidgets(
    'profile saves a local display name and omits hidden fields from card',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        MaterialApp(
          home: PersonalProfilePage(
            prefs: prefs,
            entries: [
              MediaEntry(
                id: 'a',
                title: 'Título privado',
                kind: MediaKind.film,
                rating: 5,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Editar nome'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Clara');
      await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
      await tester.pumpAndSettle();
      expect(prefs.getString(profileNameKey), 'Clara');
      final artwork = find.byType(ProfileArtwork);
      expect(
        find.descendant(of: artwork, matching: find.text('Clara')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: artwork, matching: find.text('Título privado')),
        findsNothing,
      );
      final nameToggle = find.widgetWithText(SwitchListTile, 'Incluir nome');
      await tester.ensureVisible(nameToggle);
      await tester.tap(nameToggle);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: artwork, matching: find.text('Clara')),
        findsNothing,
      );
      expect(
        find.descendant(of: artwork, matching: find.text('Minha biblioteca')),
        findsOneWidget,
      );
      final ratingToggle = find.widgetWithText(
        SwitchListTile,
        'Incluir nota média',
      );
      await tester.ensureVisible(ratingToggle);
      await tester.tap(ratingToggle);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: artwork,
          matching: find.textContaining('Nota média:'),
        ),
        findsNothing,
      );
      await tester.ensureVisible(find.text('Stories'));
      await tester.tap(find.text('Stories'));
      await tester.pumpAndSettle();
      expect(tester.widget<ProfileArtwork>(artwork).story, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('card renders at narrow widths and large system text scale', (
    tester,
  ) async {
    final summary = ProfileSummary([]);
    for (final story in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Center(
                child: SizedBox(
                  width: 250,
                  child: FittedBox(
                    child: ProfileArtwork(
                      summary: summary,
                      name: 'Nome de exibição muito comprido',
                      story: story,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0 obras na biblioteca'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    'artwork adapts to light and dark palettes without extra assets',
    (tester) async {
      for (final seed in [
        Colors.pink,
        Colors.purple,
        Colors.teal,
        Colors.green,
        Colors.orange,
        Colors.blue,
      ]) {
        for (final brightness in Brightness.values) {
          for (final story in [false, true]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: ThemeData(
                  colorScheme: ColorScheme.fromSeed(
                    seedColor: seed,
                    brightness: brightness,
                  ),
                ),
                home: Scaffold(
                  body: Center(
                    child: FittedBox(
                      child: ProfileArtwork(
                        summary: ProfileSummary([]),
                        story: story,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final artwork = find.byType(ProfileArtwork);
            final images = find.descendant(
              of: artwork,
              matching: find.byType(Image),
            );
            expect(images, findsOneWidget);
            expect(
              ((tester.widget<Image>(images).image as ResizeImage).imageProvider
                      as AssetImage)
                  .assetName,
              'assets/logo.png',
            );
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );
}

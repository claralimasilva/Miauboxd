// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:miauboxd/main.dart';
import 'package:miauboxd/episode_list.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/rating_stars.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('theme preference is applied and persisted', (tester) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
      'theme_mode': 'dark',
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Perfil'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajustes'));
    await tester.pumpAndSettle();
    final appearance = find.widgetWithText(ExpansionTile, 'Aparência');
    expect(find.widgetWithText(ChoiceChip, 'Claro'), findsNothing);
    await tester.ensureVisible(appearance);
    await tester.pumpAndSettle();
    await tester.tap(appearance);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Claro'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Claro'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );
    expect(prefs.getString('theme_mode'), 'light');
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Automático'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Automático'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
    expect(prefs.getString('theme_mode'), 'system');
  });

  test('typography uses bundled families in both themes', () async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final app = MiauboxdApp(prefs: await SharedPreferences.getInstance());
    for (final brightness in Brightness.values) {
      final theme = app.theme(brightness);
      expect(theme.textTheme.headlineSmall?.fontFamily, 'Quicksand');
      expect(theme.textTheme.bodyMedium?.fontFamily, 'Nunito');
      expect(theme.textTheme.titleSmall?.fontFamily, 'Quicksand');
    }
  });

  testWidgets('imported title and synopsis are fixed', (tester) async {
    final entry = MediaEntry(
      id: 'tmdb:movie:808',
      title: 'Shrek',
      kind: MediaKind.film,
      synopsis: 'Sinopse original',
      source: 'TMDB',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EntryDialog(kind: MediaKind.film, entry: entry),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Shrek'), findsOneWidget);
    expect(find.text('Sinopse original'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Título'), findsNothing);
    expect(find.widgetWithText(TextField, 'Sinopse'), findsNothing);
    expect(find.byType(MiauStatusSelector), findsOneWidget);
    expect(find.byType(RatingStars), findsNothing);
    expect(find.widgetWithText(TextField, 'Resenha (opcional)'), findsNothing);
    final evaluation = find.text('Minha avaliação');
    await tester.ensureVisible(evaluation);
    await tester.tap(evaluation);
    await tester.pumpAndSettle();
    expect(find.byType(RatingStars), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'Resenha (opcional)'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancelar').last);
    await tester.pumpAndSettle();
  });

  testWidgets('legacy episode review remains private and is not a composer', (
    tester,
  ) async {
    ({double rating, String review, String emotion, bool privateReview})?
    result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result =
                    await showDialog<
                      ({
                        double rating,
                        String review,
                        String emotion,
                        bool privateReview,
                      })
                    >(
                      context: context,
                      builder: (_) => const EpisodeRatingDialog(
                        title: 'Avaliar episódio',
                        rating: 4,
                        review: 'Minha nota privada',
                        allowEmotion: true,
                        privateReview: true,
                      ),
                    );
              },
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    final previous = find.text('Resenha anterior');
    await tester.ensureVisible(previous);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    expect(find.text('Minha nota privada'), findsOneWidget);
    final privacy = find.byTooltip('Visibilidade: privada');
    await tester.ensureVisible(privacy);
    await tester.tap(privacy);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pública'));
    await tester.pumpAndSettle();
    expect(find.text('Compartilhar avaliação anterior?'), findsOneWidget);
    await tester.tap(find.text('Manter privada'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(result?.review, 'Minha nota privada');
    expect(result?.privateReview, isTrue);
    expect(result?.rating, 4);
  });

  testWidgets('entry dialog uses available width and centers stars', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        theme: MiauboxdApp(prefs: prefs).theme(Brightness.light),
        home: Scaffold(
          body: EntryDialog(
            kind: MediaKind.series,
            entry: MediaEntry(
              id: 'custom',
              title: 'Série',
              kind: MediaKind.series,
              status: MediaStatus.active,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(tester.getSize(dialog).width, greaterThanOrEqualTo(320));
    final evaluation = find.text('Minha avaliação');
    await tester.ensureVisible(evaluation);
    await tester.tap(evaluation);
    await tester.pumpAndSettle();
    final stars = find.byType(RatingStars);
    expect(
      tester.getCenter(stars).dx,
      closeTo(tester.getCenter(dialog.last).dx, 1),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancelar').last);
    await tester.pumpAndSettle();
  });
  testWidgets('opens library and changes tabs', (tester) async {
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    Finder destination(String label) =>
        find.widgetWithText(NavigationDestination, label);
    int selected() =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    Future<void> finishNavigation() async {
      // Start the animation on a frame before advancing the virtual clock.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    expect(selected(), 0);
    expect(find.byTooltip('Nova obra'), findsNothing);
    expect(find.byTooltip('Escolher categoria'), findsOneWidget);
    await tester.tap(destination('Lista'));
    await finishNavigation();
    expect(selected(), 2);
    expect(find.byTooltip('Nova obra'), findsNothing);
    expect(find.byTooltip('Escolher categoria'), findsOneWidget);
    await tester.tap(destination('Diário'));
    await finishNavigation();
    expect(selected(), 3);
    expect(find.byTooltip('Nova obra'), findsNothing);
    await tester.tap(destination('Lista'));
    await finishNavigation();
    expect(selected(), 2);
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await finishNavigation();
    expect(selected(), 3);
    await tester.drag(find.byType(PageView), const Offset(500, 0));
    await finishNavigation();
    expect(selected(), 2);
  });

  test('status labels distinguish games from audiovisual media', () {
    expect(statusLabel(MediaKind.game, MediaStatus.planned), 'Quero jogar');
    expect(statusLabel(MediaKind.game, MediaStatus.active), 'Jogando');
    for (final kind in [MediaKind.film, MediaKind.series, MediaKind.anime]) {
      expect(statusLabel(kind, MediaStatus.planned), 'Quero assistir');
      expect(statusLabel(kind, MediaStatus.active), 'Assistindo');
    }
  });

  testWidgets('shows installed version in settings', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Miauboxd',
      packageName: 'com.clara.miauboxd',
      version: '1.2.3',
      buildNumber: '42',
      buildSignature: '',
      installerStore: '',
    );
    SharedPreferences.setMockInitialValues({
      'patinhas_campaign_seen_v1_${DateTime.now().year}': true,
      'patinhas_campaign_seen_v1_${DateTime.now().year - 1}': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MiauboxdApp(prefs: prefs));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Perfil'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajustes'));
    await tester.pumpAndSettle();
    final about = find.widgetWithText(ExpansionTile, 'Sobre o Miauboxd');
    await tester.scrollUntilVisible(
      about,
      150,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('settings-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(about);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Versão 1.2.3'),
      150,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('settings-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Versão 1.2.3'), findsOneWidget);
  });

  testWidgets('rounded status selector changes status without a dropdown', (
    tester,
  ) async {
    var selected = MediaStatus.active;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => MiauStatusSelector(
              kind: MediaKind.game,
              value: selected,
              onChanged: (value) => setState(() => selected = value),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Jogando'));
    await tester.pumpAndSettle();
    expect(find.text('Quero jogar'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.tap(find.text('Concluído'));
    await tester.pumpAndSettle();
    expect(selected, MediaStatus.completed);
    expect(find.text('Concluído'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

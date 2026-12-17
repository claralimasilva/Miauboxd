// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/share_card.dart';
import 'package:miauboxd/emotions.dart';

void main() {
  testWidgets('historical card displays Assisti and the recorded episode', (
    tester,
  ) async {
    final entry = MediaEntry(
      id: 'series',
      title: 'Series',
      kind: MediaKind.series,
      status: MediaStatus.active,
      progress: 12,
    );
    final record = ActivityRecord(
      DateTime.utc(2026, 12, 12),
      3,
      'Episódio 3 assistido',
    );
    expect(shareActivityLabel(entry, record), 'Assisti');
    expect(shareActivityLabel(entry, null), '12 episódios assistidos');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: ShareCardArtwork(entry: entry, record: record),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Assisti'), findsOneWidget);
    expect(find.text('Episódio 3'), findsOneWidget);
    expect(find.text('Episódio 12'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('game cards distinguish playing and completed', () {
    final entry = MediaEntry(
      id: 'game',
      title: 'Game',
      kind: MediaKind.game,
      status: MediaStatus.active,
    );
    expect(shareActivityLabel(entry, null), 'Jogando');
    entry.status = MediaStatus.completed;
    expect(shareActivityLabel(entry, null), 'Jogo concluído');
  });

  testWidgets('both export formats support missing poster and long text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final entry = MediaEntry(
      id: 'film',
      title: List.filled(30, 'Título longo').join(' '),
      kind: MediaKind.film,
      rating: 3.5,
      review: List.filled(50, 'Resenha privada').join(' '),
      status: MediaStatus.completed,
    );
    for (final story in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ShareCardArtwork(
                entry: entry,
                story: story,
                showReview: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(ShareCardArtwork)),
        Size(360, story ? 640 : 360),
      );
      expect(find.text(entry.review), findsNothing);
      expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets('episode emotion can be hidden on the shared card', (
    tester,
  ) async {
    final entry = MediaEntry(
      id: 'mal:1',
      title: 'Anime',
      kind: MediaKind.anime,
    );
    entry.subEmotions['episode:2'] = 'happy';
    final record = ActivityRecord(
      DateTime.utc(2026),
      2,
      'Episódio 2 assistido',
    );
    for (final visible in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ShareCardArtwork(
                entry: entry,
                record: record,
                showEmotion: visible,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(EmotionCat), visible ? findsOneWidget : findsNothing);
    }
  });

  test(
    'activity date uses explicit record or latest matching episode, never share time',
    () {
      final old = ActivityRecord(
        DateTime(2026, 12, 1),
        1,
        'Episódio 1 assistido',
      );
      final newer = ActivityRecord(
        DateTime(2026, 12, 11),
        1,
        'Episódio 1 reassistido',
      );
      final other = ActivityRecord(
        DateTime(2026, 12, 15),
        2,
        'Episódio 2 assistido',
      );
      final series = MediaEntry(
        id: 'series',
        title: 'Série',
        kind: MediaKind.series,
        history: [other, newer, old],
      );
      expect(shareActivityDate(series, old), DateTime(2026, 12, 1));
      expect(
        shareActivityDate(series, null, episodeNumber: 1),
        DateTime(2026, 12, 11),
      );
      expect(shareActivityDate(series, null, episodeNumber: 3), isNull);
      expect(shareActivityDate(series, null), DateTime(2026, 12, 15));
      final game = MediaEntry(id: 'game', title: 'Jogo', kind: MediaKind.game);
      expect(shareActivityDate(game, null), isNull);
      expect(shareDateLabel(DateTime(2026, 1, 2)), '02/01/2026');
    },
  );

  testWidgets('activity date is optional in both image formats', (
    tester,
  ) async {
    final entry = MediaEntry(
      id: 'game',
      title: 'Jogo',
      kind: MediaKind.game,
      history: [ActivityRecord(DateTime(2026, 12, 10), null, 'Jogou')],
    );
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final story in [false, true]) {
      for (final visible in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: ShareCardArtwork(
                  entry: entry,
                  story: story,
                  showActivityDate: visible,
                  activityDate: DateTime(2026, 12, 7),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('07/12/2026'),
          visible ? findsOneWidget : findsNothing,
        );
        expect(find.text('10/12/2026'), findsNothing);
        expect(
          tester.getSize(find.byType(ShareCardArtwork)),
          Size(360, story ? 640 : 360),
        );
        expect(tester.takeException(), isNull);
      }
    }
    expect(entry.history.single.at, DateTime(2026, 12, 10));
  });

  testWidgets(
    'share editor toggles recorded date and offers manual date picker',
    (tester) async {
      final item = MediaEntry(
        id: 'game',
        title: 'Game',
        kind: MediaKind.game,
        history: [ActivityRecord(DateTime(2026, 12, 10), null, 'Jogou')],
      );
      await tester.pumpWidget(MaterialApp(home: ShareCardPage(entry: item)));
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Incluir data da atividade',
      );
      await tester.ensureVisible(toggle);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.ensureVisible(find.text('Incluir data da atividade'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Incluir data da atividade').hitTestable());
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      expect(
        tester
            .widget<ShareCardArtwork>(find.byType(ShareCardArtwork))
            .showActivityDate,
        isFalse,
      );
      await tester.ensureVisible(find.text('Incluir data da atividade'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Incluir data da atividade').hitTestable());
      await tester.pumpAndSettle();
      final picker = find.text('Alterar data do card');
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.text('Data em que jogou'), findsOneWidget);
      expect(find.byType(DatePickerDialog), findsOneWidget);
    },
  );

  test('share title includes release year only when known', () {
    for (final kind in MediaKind.values) {
      final entry = MediaEntry(
        id: 'example',
        title: 'Obra',
        kind: kind,
        releaseYear: '2020',
      );
      expect(shareWorkTitle(entry), 'Obra (2020)');
    }
    expect(
      shareWorkTitle(
        MediaEntry(id: 'unknown', title: 'Obra', kind: MediaKind.film),
      ),
      'Obra',
    );
    expect(
      shareWorkTitle(
        MediaEntry(
          id: 'duplicate',
          title: 'Obra (2020)',
          kind: MediaKind.film,
          releaseYear: '2020',
        ),
      ),
      'Obra (2020)',
    );
  });

  testWidgets('release year appears alongside title in both share formats', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final entry = MediaEntry(
      id: 'game',
      title: 'Hades',
      kind: MediaKind.game,
      releaseYear: '2020',
    );
    for (final story in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ShareCardArtwork(
                entry: entry,
                story: story,
                record: ActivityRecord(DateTime(2026, 12, 17), null, 'Jogou'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hades (2020)'), findsOneWidget);
      expect(find.text('17/12/2026'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}

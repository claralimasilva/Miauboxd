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
}

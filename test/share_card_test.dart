// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/share_card.dart';

void main() {
  test('historical activity label uses the specific episode', () {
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
    expect(shareActivityLabel(entry, record), 'Episódio 3 assistido');
    expect(shareActivityLabel(entry, null), '12 episódios assistidos');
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
}

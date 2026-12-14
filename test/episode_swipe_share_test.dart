// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/episode_preview.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/share_card.dart';

void main() {
  testWidgets('episode popup swipes across watched and unwatched episodes', (
    tester,
  ) async {
    final entry = MediaEntry(
      id: 'manual:series',
      title: 'Series',
      kind: MediaKind.series,
      total: 3,
      progress: 1,
    );
    Future<EpisodeInfo?> load(int number) async =>
        EpisodeInfo('Episódio $number', 'Título $number', 'Sinopse $number');
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodeDetailsCard(
            entry: entry,
            number: 2,
            future: load(2),
            loadEpisode: load,
            onWatched: (_, _, value) async {
              changes.add(value);
              return true;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final share = find.byTooltip('Compartilhar episódio assistido');
    expect(share, findsNothing);
    await tester.drag(find.text('Sinopse 2'), const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(find.text('Título 1'), findsOneWidget);
    expect(share, findsOneWidget);
    await tester.drag(find.text('Sinopse 1'), const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(find.text('Título 2'), findsOneWidget);
    expect(share, findsNothing);
    await tester.tap(find.byTooltip('Próximo episódio'));
    await tester.pumpAndSettle();
    expect(find.text('Título 3'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find
                .ancestor(
                  of: find.byTooltip('Próximo episódio'),
                  matching: find.byType(IconButton),
                )
                .first,
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('Marcar assistido'));
    await tester.pumpAndSettle();
    expect(share, findsOneWidget);
    await tester.tap(find.byTooltip('Desmarcar assistido'));
    await tester.pumpAndSettle();
    expect(share, findsNothing);
    expect(find.byTooltip('Marcar assistido'), findsOneWidget);
    expect(changes, [true, false]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('undated watched episode has a share card without fake date', (
    tester,
  ) async {
    final entry = MediaEntry(
      id: 'manual:series',
      title: 'Series',
      kind: MediaKind.series,
      total: 3,
      progress: 1,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ShareCardArtwork(entry: entry, episodeNumber: 1)),
      ),
    );
    expect(find.text('Assisti'), findsOneWidget);
    expect(find.text('Episódio 1'), findsOneWidget);
    expect(entry.history, isEmpty);
    expect(tester.takeException(), isNull);
  });
  test('episode favorites survive serialization independently of work', () {
    final entry = MediaEntry(
      id: 'manual:series',
      title: 'Series',
      kind: MediaKind.series,
      total: 3,
    );
    entry.setEpisodeFavorite(2, true);
    expect(entry.favorite, isFalse);
    expect(entry.watchedEpisodes, isEmpty);
    final restored = MediaEntry.fromJson(entry.toJson());
    expect(restored.favoriteEpisodes, {2});
    restored.startRewatch();
    expect(restored.favoriteEpisodes, {2});
    restored.setEpisodeFavorite(2, false);
    expect(restored.favoriteEpisodes, isEmpty);
    final legacy = entry.toJson()..remove('favoriteEpisodes');
    expect(MediaEntry.fromJson(legacy).favoriteEpisodes, isEmpty);
  });
}

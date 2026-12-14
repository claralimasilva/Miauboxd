// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/episode_list.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/library_backup.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('unmarking a season preserves other episodes and personal feedback', () {
    final date = DateTime.utc(2026, 12, 13);
    final entry = MediaEntry(
      id: 'manual:series',
      title: 'Series',
      kind: MediaKind.series,
      total: 6,
    );
    entry.setEpisodeWatched(1, true, at: date);
    entry.markEpisodes([2, 3, 4, 5, 6]);
    entry.subRatings['episode:1'] = 4.5;
    entry.subReviews['episode:1'] = 'Review';
    entry.subEmotions['episode:1'] = 'love';
    expect(entry.status, MediaStatus.completed);
    entry.unmarkEpisodes([1, 2, 3, 3]);
    expect(entry.watchedEpisodes, {4, 5, 6});
    expect(entry.progress, 3);
    expect(entry.status, MediaStatus.active);
    expect(entry.nextUnwatched, 1);
    expect(entry.history.single.at, date);
    final restored = LibraryBackup.decode(LibraryBackup.encode([entry])).single;
    expect(restored.watchedEpisodes, {4, 5, 6});
    expect(restored.subRatings['episode:1'], 4.5);
    expect(restored.subReviews['episode:1'], 'Review');
    expect(restored.subEmotions['episode:1'], 'love');
    restored.unmarkEpisodes([1, 2, 3]);
    expect(restored.progress, 3);
  });

  testWidgets('season action supports cancellation and saving partial anime', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final entry = MediaEntry(
      id: 'manual:anime',
      title: 'Anime',
      kind: MediaKind.anime,
      total: 3,
      progress: 2,
      status: MediaStatus.active,
    );
    MediaEntry? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<MediaEntry>(
                  MaterialPageRoute(
                    builder: (_) => EpisodeListPage(entry: entry, prefs: prefs),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Episódios'));
    await tester.pumpAndSettle();
    final action = find.text('Desmarcar temporada inteira');
    expect(find.text('Marcar temporada inteira'), findsOneWidget);
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2/3 assistidos · 1 restantes'), findsOneWidget);
    await tester.tap(action);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desmarcar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('0/3 assistidos · 3 restantes'), findsOneWidget);
    expect(action, findsNothing);
    await tester.tap(find.text('Salvar'));
    await tester.pumpAndSettle();
    expect(result?.watchedEpisodes, isEmpty);
    expect(entry.watchedEpisodes, {1, 2});
    expect(tester.takeException(), isNull);
  });
}

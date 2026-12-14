import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/diary_insights.dart';
import 'package:miauboxd/library.dart';

void main() {
  test('calendar deduplicates activities and measures streaks and genres', () {
    final film = MediaEntry(
      id: 'f',
      title: 'Film',
      kind: MediaKind.film,
      genres: ['Drama'],
    );
    film.recordActivity(DateTime(2026, 12, 1, 12));
    film.recordActivity(DateTime(2026, 12, 2, 12));
    film.recordActivity(DateTime(2026, 12, 3, 12));
    film.history.add(film.history.last);
    final insights = DiaryInsights([film]);
    expect(film.status, MediaStatus.completed);
    expect(insights.days.length, 3);
    expect(insights.currentStreak(DateTime(2026, 12, 4)), 3);
    expect(insights.longestStreak(now: DateTime(2026, 12, 4)), 3);
    expect(insights.busiestDay(2026), 1);
    expect(insights.genres(2026, month: 12), {'Drama': 3});
    expect(film.history[1].label, 'Filme reassistido');
  });

  test('rewatching an episode keeps original history', () {
    final series = MediaEntry(
      id: 's',
      title: 'Series',
      kind: MediaKind.series,
      total: 1,
    );
    series.recordActivity(DateTime(2026, 12, 1));
    series.startRewatch();
    series.recordActivity(DateTime(2026, 12, 2));
    expect(series.history.length, 2);
    expect(series.history.last.label, 'Episódio 1 reassistido');
    expect(series.progress, 1);
  });
}

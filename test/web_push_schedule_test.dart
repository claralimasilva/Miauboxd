import 'package:flutter_test/flutter_test.dart';
import 'package:miauboxd/library.dart';
import 'package:miauboxd/releases.dart';
import 'package:miauboxd/web_push_schedule.dart';

void main() {
  test(
    'web reminders use configured weekdays and preserve a stable event key',
    () {
      final now = DateTime(2026, 12, 16, 10);
      final entry = MediaEntry(
        id: 'tmdb:movie:42',
        title: 'Filme',
        kind: MediaKind.film,
        reminder: WorkReminder(hour: 18, minute: 30, weekdays: {now.weekday}),
      );
      final events = webReminderEvents([entry], now, enabled: true);
      expect(events, hasLength(2));
      expect(
        DateTime.parse(events.first['due_at']!).toLocal(),
        DateTime(2026, 12, 16, 18, 30),
      );
      expect(events.first['event_key'], hasLength(64));
      expect(Uri.parse(events.first['destination']!).queryParameters, {
        'w': 'tmdb:movie:42',
        'k': 'film',
        't': 'Obra',
      });
      expect(
        webReminderEvents(
          [entry],
          now.add(const Duration(minutes: 1)),
          enabled: true,
        ),
        events,
      );
      expect(webReminderEvents([entry], now, enabled: false), isEmpty);
      entry.status = MediaStatus.completed;
      expect(webReminderEvents([entry], now, enabled: true), isEmpty);
    },
  );
  test('web episode schedule respects muted, inactive and expired entries', () {
    final now = DateTime(2026, 12, 16);
    final entry = MediaEntry(
      id: 'tmdb:tv:42',
      title: 'Série',
      kind: MediaKind.series,
    )..status = MediaStatus.active;
    final release = EpisodeRelease(
      entryId: entry.id,
      title: entry.title,
      episode: 'T1 · E2',
      at: now.add(const Duration(days: 2)),
      exactTime: true,
    );
    final rows = webEpisodeEvents(
      [entry],
      [release, release],
      now,
      enabled: true,
      muted: {},
    );
    expect(rows, hasLength(1));
    expect(
      webEpisodeEvents(
        [entry],
        [release],
        now,
        enabled: true,
        muted: {entry.id},
      ),
      isEmpty,
    );
    expect(
      webEpisodeEvents(
        [entry],
        [release],
        now.add(const Duration(days: 3)),
        enabled: true,
        muted: {},
      ),
      isEmpty,
    );
  });
}
